import Foundation
import Testing
import os

@testable import UnboundCore

@Test @MainActor
func revocationCancelsOnlyOutstandingWorkOutsideTheAuthorizationLock() async throws {
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await owner.unlock()
    let permit = try owner.permit()
    let calls = OSAllocatedUnfairLock(initialState: [String]())
    let finished = try permit.cancelOnRevoke { calls.withLock { $0.append("finished") } }
    permit.finished(finished)
    _ = try permit.cancelOnRevoke {
        let valid = (try? permit.check()) != nil
        calls.withLock { $0.append(valid ? "early" : "cancelled") }
    }
    owner.lock()
    owner.lock()
    #expect(calls.withLock { $0 } == ["cancelled"])
    #expect(throws: ReadingError.stale) { try permit.cancelOnRevoke {} }
    try await owner.unlock()
    let next = try owner.permit()
    _ = try next.cancelOnRevoke { calls.withLock { $0.append("closed") } }
    owner.close()
    #expect(calls.withLock { $0 } == ["cancelled", "closed"])
}

@Test func racingRegistrationIsEitherDeniedOrCancelledOnce() async {
    await withTaskGroup(of: Void.self) { group in
        for _ in 0..<100 {
            group.addTask {
                let permit = SessionPermit()
                let calls = OSAllocatedUnfairLock(initialState: 0)
                async let revoke: Void = permit.revoke()
                let started = try? permit.cancelOnRevoke { calls.withLock { $0 += 1 } }
                await revoke
                #expect(calls.withLock { $0 } == (started == nil ? 0 : 1))
            }
        }
    }
}
