import CryptoKit
import Foundation
import UnboundCore
import UnboundFixtures

@MainActor
final class ScriptedAuth: SessionAuthenticating {
    private let fixtureKey = SymmetricKey(size: .bits256)
    var cancelNext = false
    var visible = true

    func authenticate() async throws -> SymmetricKey {
        defer { cancelNext = false }
        if cancelNext { throw CancellationError() }
        return fixtureKey
    }

    func cancel() {}
}

@MainActor
struct ScenarioRun {
    let session: WindowSession
    let display: ReadingPresentation
    let prompt: ScriptedAuth
    let clock: FixtureWindowClock
    let protection: WindowProtection?
    let profile: URL
    let links: LinkedScenario
    var offline = false
    var trace: [[String: Any]] = []
    var elapsed = 0

    var state: State {
        if session.isClosed { return .closed }
        if session.isLocked { return .locked }
        return (try? session.perform(.inspect)) == nil ? .empty : .ready
    }

    mutating func execute(_ scenario: Scenario) async -> String? {
        for step in scenario.steps {
            if let event = step.wait, let limit = step.timeoutMS {
                if state != event { advance(limit) }
                trace.append(["wait": event.rawValue, "state": state.rawValue])
                if state != event { return "timeout" }
            } else if let operation = step.command {
                var failure: String?
                do {
                    try await apply(operation, milliseconds: step.milliseconds)
                } catch {
                    switch error {
                    case let code as ReadingError: failure = code.rawValue
                    case let code as LinkFailure: failure = code.rawValue
                    case let code as TransportFailure: failure = code.rawValue
                    case let code as StorageFailure: failure = code.rawValue
                    case is CancellationError: failure = ReadingError.cancelled.rawValue
                    case is PDFReadError: failure = ReadingError.invalidPDF.rawValue
                    default:
                        failure =
                            ColdRestart.operations.contains(operation)
                            ? "restartFailed" : "fixtureFailed"
                    }
                }
                var entry: [String: Any] = ["command": operation.rawValue, "state": state.rawValue]
                entry["error"] = failure
                entry["milliseconds"] = step.milliseconds
                let link: LinkState?
                do { link = try await links.observe() } catch {
                    trace.append(entry)
                    return "observationFailed"
                }
                if let link {
                    entry["edition"] = link.edition.rawValue
                    entry["update"] = link.update.rawValue
                    entry["check"] = link.check.rawValue
                    entry["pinned"] = link.pinned
                    entry["automaticUpdates"] = link.automaticUpdates
                    entry["checkDue"] = link.checkDue
                    entry["downloads"] = link.downloads
                    entry["atLimit"] = link.atLimit
                }
                let ready = link?.offline ?? (offline && state == .ready)
                if ready { entry["offlineReady"] = true }
                trace.append(entry)
                if step.expect?.error?.rawValue != failure { return "assertion" }
                if let expected = step.expect,
                    !expected.matches(try? session.perform(.inspect), offline: ready, link: link)
                {
                    return "assertion"
                }
            }
        }
        return nil
    }

    private mutating func advance(_ milliseconds: Int) {
        elapsed += milliseconds
        links.advance(milliseconds)
        clock.advance(.milliseconds(milliseconds))
        // Check the deadline synchronously, including when a timer wake is still queued.
        _ = try? session.permit()
    }

    private mutating func apply(_ operation: Operation, milliseconds: Int?) async throws {
        switch operation {
        case .advance:
            guard let milliseconds else { throw InputError.invalidInput }
            advance(milliseconds)
        case .activity:
            _ = try session.permit()
            protection?.recordActivity()
        case .deactivate:
            prompt.visible = false
            protection?.lock()
        case .activate:
            prompt.visible = true
        case .linkManual, .check304, .checkUpdate, .checkOutage, .cancelCheck, .saveProgress, .pin, .later,
            .viewUpdate, .rollback, .reopenLink, .checkOnline, .openOnline, .manualUpdates, .automaticUpdates,
            .runSchedule, .limitToUsage, .standardLimit, .checkOverLimit:
            try await links.apply(operation)
        case .recoverCheck, .recoverJournal, .recoverWithdrawal, .recoverPurge, .recoverLease,
            .recoverLibrarySetup, .importInterrupted, .importCommitted, .importOffline,
            .recoverImportedCommit, .recoverImportedReceipt, .recoverPrivateRename,
            .recoverPrivateKeyDeletion, .recoverPrivateCleanup:
            try await ColdRestart.run(operation, profile: profile, session: session)
        case .recoverLocal, .recoverPassage:
            try await ColdRestart.run(operation, profile: profile, session: session)
            offline = false
        case .recoverCommit, .recoverStage, .recoverRename, .recoverOfflineVersion:
            try await ColdRestart.run(operation, profile: profile, session: session)
            offline = true
        case .openManual, .openInvalid:
            let ticket = try session.beginOpen()
            let data = operation == .openManual ? ReferenceManual.pdf(.original) : Data()
            do {
                try await session.open(OpenPDF(data: data), ticket: ticket)
                offline = false
            } catch let error as ReadingError {
                throw error
            } catch {
                throw ReadingError.invalidPDF
            }
        case .prepareReader:
            let owner = session
            let start = try owner.perform(.read)
            var seen: Range<Int>?
            try await owner.progressiveReading(for: start.revision) { frame in
                let flow = try owner.read(frame)
                guard frame.pages.contains(start.anchor.page),
                    seen != nil || frame.pages.count == 1, frame.pages.count <= 7,
                    seen.map({ frame.pages.clamped(to: $0) == $0 }) ?? true,
                    flow.offset(for: start.anchor) != nil,
                    try owner.perform(.inspect).anchor == start.anchor
                else { throw ReadingError.invalidPosition }
                seen = frame.pages
            }
            let target = max(0, start.anchor.page - 3)..<min(start.summary.pageCount, start.anchor.page + 4)
            guard seen == target else { throw ReadingError.invalidPosition }
        case .back, .forward:
            try await display.presentCurrent()
            try await display.navigate(operation == .back ? .back : .forward)
        case .visitChapter:
            let contents = try await session.contents()
            guard let chapter = contents.chapters.first(where: { $0.title == "A second observation" })
            else { throw ReadingError.invalidPosition }
            try await display.presentCurrent()
            try await display.visit(chapter)
            let next = try session.perform(.read)
            guard next.page.blocks.first(where: { $0.text == chapter.title })?.id == next.anchor
            else { throw ReadingError.invalidPosition }
        case .findPassage:
            let phrase = "Compare the two readings before you leave."
            guard let match = try await session.find(phrase), match.utf16Count == phrase.utf16.count
            else { throw ReadingError.invalidPosition }
            try await display.presentCurrent()
            try await display.visit(match)
        case .findAbsent:
            let display = ReadingPresentation(session: session)
            try await display.presentCurrent()
            let anchor = try session.perform(.inspect).anchor
            let finder = WindowFind(display: display)
            try finder.begin()
            try finder.edit("Ferry timetable on the moon")
            try await finder.search().value
            guard finder.state == .noMatches, try session.perform(.inspect).anchor == anchor
            else { throw ReadingError.invalidPosition }
        case .selectPassage:
            let page: ReadingSnapshot
            do {
                let inserted = try await links.observe()?.edition == .inserted
                page = try await session.showPage(inserted ? 2 : 1)
            } catch let error as ReadingError {
                throw error
            } catch {
                throw ReadingError.invalidPDF
            }
            guard
                let paragraph = page.page.blocks.first(where: {
                    $0.text.hasPrefix("Compare the two readings")
                })
            else { throw ReadingError.invalidPosition }
            try session.perform(.move(revision: page.revision, to: paragraph.id))
        case .dark: try session.perform(.appearance(.dark))
        case .larger:
            var style = try session.perform(.inspect).style
            style.pointSize += 2
            try session.perform(.style(style))
        case .original: try session.perform(.mode(.original))
        case .reader: try session.perform(.mode(.reader))
        case .read: try session.perform(.read)
        case .copy: try session.perform(.copy)
        case .inspect: try session.perform(.inspect)
        case .close: session.close()
        case .lock: session.lock()
        case .unlock, .cancelUnlock:
            guard !session.isClosed else { throw ReadingError.closed }
            guard let protection, session.isLocked else { return }
            prompt.cancelNext = operation == .cancelUnlock
            guard let work = protection.unlock() else { throw ReadingError.cancelled }
            await work.value
            switch protection.state {
            case .unlocked: return
            case .locked(.cancelled): throw ReadingError.cancelled
            default: throw ReadingError.authenticationFailed
            }
        }
    }
}
