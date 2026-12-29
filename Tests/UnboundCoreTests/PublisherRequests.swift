import Testing
import UnboundFixtures

/// Check only at a boundary where the test requires a GET. Keep each
/// category on its own line so the filtered source location identifies it.
struct PublisherRequests {
    private let server: LocalPublisher
    private let start = ContinuousClock.now
    private var reported = false

    init(_ server: LocalPublisher) { self.server = server }

    mutating func expectAtLeast(_ count: Int) {
        let activity = server.activity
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
            Issue.record("Client path observed without admission by \(ms) ms")
        }
    }
}
