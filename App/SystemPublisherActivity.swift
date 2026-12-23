import Foundation
import UnboundCore

@MainActor final class SystemPublisherActivity: PublisherActivity {
    private let identifier: String
    private var scheduler: NSBackgroundActivityScheduler?
    private var generation = UUID()
    private var isExecuting = false

    init(identifier: String) {
        self.identifier = identifier
    }

    /// The system answers only while its own job is running and raises an
    /// Objective-C exception otherwise. Launch, wake and unlock passes proceed.
    var shouldDefer: Bool { isExecuting && scheduler?.shouldDefer == true }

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
        let id = generation
        activity.schedule { [weak self] completion in
            Task(priority: .background) {
                completion(await self?.execute(job, for: id) ?? .finished)
            }
        }
    }

    private func execute(
        _ job: @MainActor @Sendable () async -> LinkedLibrary.ScheduledPass, for id: UUID
    ) async -> NSBackgroundActivityScheduler.Result {
        guard id == generation else { return .finished }
        isExecuting = true
        defer { if id == generation { isExecuting = false } }
        return await Self.outcome(job)
    }

    func invalidate() {
        scheduler?.invalidate()
        scheduler = nil
        generation = UUID()
        isExecuting = false
    }
}
