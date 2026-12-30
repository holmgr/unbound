import Testing
import UnboundFixtures

/// Check only at a boundary where the test requires a GET. Keep each
/// category on its own line so the filtered source location identifies it.
struct PublisherRequests {
    private let server: LocalPublisher
    private let start = ContinuousClock.now
    private var reported = false

    init(_ server: LocalPublisher) { self.server = server }

    mutating func expectAtLeast(_ count: Int, in snapshot: LocalPublisher.Activity? = nil) {
        let activity = snapshot ?? server.activity
        guard !reported, activity.received < count else { return }
        reported = true
        let elapsed = start.duration(to: .now).components
        let ms = min(999_999, elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000)
        if activity.rejected > 0 {
            Issue.record("Publisher refused a connection by \(ms) ms")
        } else if activity.admitted > activity.received {
            Issue.record("Connection admitted without a GET by \(ms) ms")
        } else if activity.created > activity.admitted {
            recordMissingAdmission(activity, by: ms)
        } else if activity.routed > activity.created {
            Issue.record("Route requested without connection creation by \(ms) ms")
        } else {
            Issue.record("No further publisher route requested by \(ms) ms")
        }
    }

    // The first path update shows that a client started. Admission is
    // recorded separately. Both counts describe the listener as a whole.
    private func recordMissingAdmission(_ activity: LocalPublisher.Activity, by ms: Int64) {
        if activity.initialPaths <= activity.admitted {
            Issue.record("Client created without another path update or admission by \(ms) ms")
        } else if activity.unsatisfiedPaths > 0 {
            Issue.record("Missing admission with an unsatisfied initial client path by \(ms) ms")
        } else {
            switch activity.clientEvidence {
            case .waitingAddressInUse:
                Issue.record("Missing admission with an address-in-use wait observed by \(ms) ms")
            case .failedAddressInUse:
                Issue.record("Missing admission with an address-in-use failure observed by \(ms) ms")
            case .waitingOther:
                Issue.record("Missing admission with a client waiting for another reason by \(ms) ms")
            case .failedOther:
                Issue.record("Missing admission with a client failure for another reason by \(ms) ms")
            case .ready:
                Issue.record("More ready clients than admissions by \(ms) ms")
            case .cancelled:
                Issue.record("Missing admission with a client cancellation observed by \(ms) ms")
            case .preparing:
                Issue.record("Missing admission with a client still preparing by \(ms) ms")
            case nil:
                Issue.record("Client paths exceed admissions without another observed state by \(ms) ms")
            }
        }
    }

    mutating func expectQueuedView(
        _ required: Int, initialCount: Int, beforeView: LocalPublisher.Activity
    ) {
        // A queued GET can arrive before the test resumes from a failed background check.
        // Classify both the first missing GET and its transport stage at the same boundary.
        let throughBackground = min(required, initialCount + 1)
        let activity = beforeView.received < throughBackground ? beforeView : server.activity
        guard !reported, activity.received < required else { return }
        expectAtLeast(required, in: activity)
        switch activity.received {
        case 0: Issue.record("Missing initial open GET")
        case ..<initialCount: Issue.record("Missing update preparation GET")
        case initialCount: Issue.record("Missing background check GET")
        default: Issue.record("Missing queued view validation GET")
        }
    }
}

extension LocalPublisher.Activity {
    // Overlapping clients cannot be paired with admissions. Report one observation,
    // preferring specific errors and counting ready only when it exceeds admissions.
    var clientEvidence: FixtureRoute.ClientState? {
        let priority: [FixtureRoute.ClientState] = [
            .waitingAddressInUse, .failedAddressInUse, .waitingOther, .failedOther,
            .ready, .cancelled, .preparing,
        ]
        return priority.first { clients[$0, default: 0] > ($0 == .ready ? admitted : 0) }
    }
}
