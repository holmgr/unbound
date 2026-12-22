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
                    failure = (error as? ReadingError)?.rawValue ?? "restartFailed"
                }
                var entry: [String: Any] = ["command": operation.rawValue, "state": state.rawValue]
                entry["error"] = failure
                if offline && state == .ready { entry["offlineReady"] = true }
                trace.append(entry)
                if step.expect?.error?.rawValue != failure { return "assertion" }
                if let expected = step.expect,
                    !expected.matches(try? session.perform(.inspect), offline: offline && state == .ready)
                {
                    return "assertion"
                }
            }
        }
        return nil
    }

    private mutating func apply(_ operation: Operation) async throws {
        switch operation {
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
        case .selectPassage:
            let page: ReadingSnapshot
            do {
                page = try await session.showPage(1)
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
