import CryptoKit
import Foundation
import UnboundCore
import UnboundFixtures

@MainActor
final class ScriptedAuth: SessionAuthenticating {
    private let fixtureKey = SymmetricKey(size: .bits256)
    var cancelNext = false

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
    let prompt: ScriptedAuth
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
                trace.append(["wait": event.rawValue, "state": state.rawValue])
                // There are no scheduled events before the deadline between completed commands.
                if state != event {
                    elapsed += limit
                    return "timeout"
                }
            } else if let operation = step.command {
                var failure: String?
                do {
                    try await apply(operation)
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

    private mutating func apply(_ operation: Operation) async throws {
        switch operation {
        case .linkManual, .check304, .checkUpdate, .checkOutage, .cancelCheck, .saveProgress, .pin, .later,
            .viewUpdate, .rollback, .reopenLink:
            try await links.apply(operation)
        case .recoverWithdrawal, .recoverPurge:
            try await ColdRestart.run(operation, profile: profile, session: session)
        case .recoverLocal:
            try await ColdRestart.run(operation, profile: profile, session: session)
            offline = false
        case .recoverCommit, .recoverStage, .recoverRename:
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
        case .visitChapter:
            let contents = try await session.contents()
            guard let chapter = contents.chapters.first(where: { $0.title == "A second observation" })
            else { throw ReadingError.invalidPosition }
            let next = try await session.visit(chapter)
            guard next.page.blocks.first(where: { $0.text == chapter.title })?.id == next.anchor
            else { throw ReadingError.invalidPosition }
        case .findPassage:
            let phrase = "Compare the two readings before you leave."
            guard let match = try await session.find(phrase), match.utf16Count == phrase.utf16.count
            else { throw ReadingError.invalidPosition }
            try await session.visit(match)
        case .findAbsent:
            guard try await session.find("Ferry timetable on the moon") == nil else {
                throw ReadingError.invalidPosition
            }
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
            prompt.cancelNext = operation == .cancelUnlock
            try await session.unlock()
        }
    }
}
