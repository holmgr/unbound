import Foundation
import UnboundCore

@MainActor final class SystemPublisherActivity: PublisherActivity {
    private let identifier: String
    private var scheduler: NSBackgroundActivityScheduler?

    init(identifier: String) {
        self.identifier = identifier
    }

    var shouldDefer: Bool { scheduler?.shouldDefer ?? false }

    func makeScheduler() -> NSBackgroundActivityScheduler {
        let activity = NSBackgroundActivityScheduler(identifier: identifier + ".checkPublishers")
        // The catalog enforces a day between regular checks. An hourly
        // opportunity avoids missing a full day if a wake comes early.
        activity.repeats = true
        activity.interval = 3600
        activity.tolerance = 900
        activity.qualityOfService = .background
        return activity
    }

    static func outcome(_ job: @MainActor @Sendable () async -> LinkedLibrary.ScheduledPass) async
        -> NSBackgroundActivityScheduler.Result
    {
        await job() == .deferred ? .deferred : .finished
    }

    func schedule(_ job: @escaping @MainActor @Sendable () async -> LinkedLibrary.ScheduledPass) {
        invalidate()
        let activity = makeScheduler()
        scheduler = activity
        activity.schedule { completion in
            Task(priority: .background) {
                completion(await SystemPublisherActivity.outcome(job))
            }
        }
    }

    func invalidate() {
        scheduler?.invalidate()
        scheduler = nil
    }
}
