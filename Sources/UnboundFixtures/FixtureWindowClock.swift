import Foundation
import UnboundCore
import os

@MainActor package final class FixtureWindowClock: WindowClock {
    package init() {}
    private let time = OSAllocatedUnfairLock(initialState: ContinuousClock.now)
    package nonisolated var now: ContinuousClock.Instant { time.withLock { $0 } }
    private var alarms: [UUID: (ContinuousClock.Instant, AsyncStream<Void>.Continuation)] = [:]
    package var count: Int { alarms.count }

    package func sleep(until deadline: ContinuousClock.Instant) async throws {
        if now >= deadline { return }
        let id = UUID()
        let signal = AsyncStream<Void>.makeStream()
        alarms[id] = (deadline, signal.continuation)
        defer { alarms[id] = nil }
        for await _ in signal.stream { return }
        throw CancellationError()
    }

    package func advance(_ interval: Duration, deliver: Bool = true) {
        time.withLock { $0 += interval }
        if deliver { for (target, signal) in alarms.values where target <= now { signal.yield() } }
    }
}
