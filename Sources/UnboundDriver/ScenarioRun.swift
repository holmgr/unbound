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
                    failure = error.rawValue
                }
                var entry = ["command": operation.rawValue, "state": state.rawValue]
                entry["error"] = failure
                trace.append(entry)
                if step.expect?.error != failure { return "assertion" }
            }
        }
        return nil
    }

    private func apply(_ operation: Operation) async throws(ReadingError) {
        switch operation {
        case .openManual, .openInvalid:
            let ticket = try session.beginOpen()
            let data = operation == .openManual ? ReferenceManual.pdf(.original) : Data()
            do {
                try await session.open(OpenPDF(data: data), ticket: ticket)
            } catch let error as ReadingError {
                throw error
            } catch {
                throw .invalidPDF
            }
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
