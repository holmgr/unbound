import Foundation
import UnboundCore
import os

/// Advance the grant during a synchronous presentation read, before alarm delivery.
final class ReviewReadClock: WindowClock {
    private let time = OSAllocatedUnfairLock(initialState: ContinuousClock.now)
    private let reads = OSAllocatedUnfairLock(initialState: (count: 0, deadline: 0))

    var count: Int { reads.withLock { $0.count } }

    func expire(on sample: Int) {
        time.withLock { $0 += .seconds(299) }
        reads.withLock { $0.deadline = $0.count + sample }
    }

    var source: WindowTimeSource {
        // Storage workers can consult the same grant independently.
        if Thread.isMainThread {
            let due = reads.withLock {
                $0.count += 1
                return $0.count == $0.deadline
            }
            if due { time.withLock { $0 += .seconds(1) } }
        }
        return .synchronized(time)
    }

    func sleep(until deadline: ContinuousClock.Instant) async throws {
        try await ContinuousClock().sleep(until: deadline)
    }
}
