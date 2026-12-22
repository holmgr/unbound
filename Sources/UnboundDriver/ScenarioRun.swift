import UnboundCore

@MainActor
struct ScenarioRun {
    let session: WindowSession
    var trace: [[String: Any]] = []
    var elapsed = 0

    var state: State {
        if session.isClosed { return .closed }
        return session.isLocked ? .locked : .empty
    }

    mutating func execute(_ scenario: Scenario) -> String? {
        for step in scenario.steps {
            if let event = step.wait, let limit = step.timeoutMS {
                trace.append(["wait": event.rawValue, "state": state.rawValue])
                // There are no scheduled events before the deadline in this synchronous slice.
                if state != event {
                    elapsed += limit
                    return "timeout"
                }
            } else if let operation = step.command {
                var failure: String?
                do {
                    try apply(operation)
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

    private func apply(_ operation: Operation) throws(ReadingError) {
        switch operation {
        case .read: try session.perform(.read)
        case .copy: try session.perform(.copy)
        case .inspect: try session.perform(.inspect)
        case .close: session.close()
        }
    }
}
