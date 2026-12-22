import CryptoKit
import Foundation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore

@MainActor private final class ManualWindowClock: WindowClock {
    private let time = OSAllocatedUnfairLock(initialState: ContinuousClock.now)
    nonisolated var now: ContinuousClock.Instant { time.withLock { $0 } }
    private var alarms: [UUID: (ContinuousClock.Instant, AsyncStream<Void>.Continuation)] = [:]
    var count: Int { alarms.count }

    func sleep(until deadline: ContinuousClock.Instant) async throws {
        if now >= deadline { return }
        let id = UUID()
        let signal = AsyncStream<Void>.makeStream()
        alarms[id] = (deadline, signal.continuation)
        defer { alarms[id] = nil }
        for await _ in signal.stream { return }
        throw CancellationError()
    }

    func advance(_ seconds: Int, deliver: Bool = true) {
        time.withLock { $0 += .seconds(seconds) }
        if deliver { for (target, signal) in alarms.values where target <= now { signal.yield() } }
    }
}

@MainActor private final class Visibility { var value = false }

@MainActor private final class OwnerAttempts: SessionAuthenticating {
    var fail = false
    var cancelled = false
    var attempts = 0
    var cancellations = 0
    var delayed = false
    var pending: CheckedContinuation<Void, Never>?

    func authenticate() async throws -> SymmetricKey {
        attempts += 1
        if delayed { await withCheckedContinuation { pending = $0 } }
        if fail { throw ReadingError.authenticationFailed }
        if cancelled { throw CancellationError() }
        return SymmetricKey(size: .bits256)
    }

    func cancel() { cancellations += 1 }
    func finish() {
        pending?.resume()
        pending = nil
    }
}

@MainActor private func awaitState(_ ready: () -> Bool) async throws {
    let end = ContinuousClock.now.advanced(by: .seconds(2))
    while !ready() {
        try #require(ContinuousClock.now < end)
        try await Task.sleep(for: .milliseconds(5))
    }
}

@MainActor private final class LockOrder: ReadingSurface {
    var steps: [String] = []
    weak var owner: WindowSession?
    func cover() {
        if (try? owner?.permit()) == nil { steps.append("covered") }
    }
    func clearReading() { steps.append("erased") }
}

@Test @MainActor
func privateLifecycleBindsOneControllerAndCoversBeforeCleaningEverySurface() async throws {
    let time = ManualWindowClock()
    let owner = WindowSession(scope: .protected, authenticator: OwnerAttempts())
    let order = LockOrder()
    order.owner = owner
    let invalid = WindowProtection(
        session: WindowSession(scope: .ordinary), clock: time, visible: { true }, cover: {})
    #expect(invalid == nil)
    let policyCandidate = WindowProtection(session: owner, clock: time, visible: { true }, cover: order.cover)
    let policy = try #require(policyCandidate)
    let second = WindowProtection(session: owner, clock: time, visible: { true }, cover: {})
    #expect(second == nil)
    #expect(policy.state == .locked())
    await policy.unlock()?.value
    #expect(policy.state == .unlocked && !owner.isLocked)
    let grant = try owner.permit()
    let opened = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try owner.bind(order, to: opened.revision)
    owner.lock()
    #expect(policy.state == .locked() && order.steps == ["covered", "erased"])
    #expect(throws: ReadingError.stale) { try grant.check() }
    #expect(throws: ReadingError.locked) { _ = try owner.perform(.read) }
    policy.lock()
    #expect(order.steps == ["covered", "erased"])
    await policy.unlock()?.value
    owner.close()
    #expect(policy.state == .locked() && order.steps == ["covered", "erased", "covered"])
    #expect(policy.unlock() == nil)
}

@Test @MainActor
func privateLifecycleKeepsFiveMinuteIdleDeadlinesIndependentAndCannotReviveAnExpiredWindow() async throws {
    let time = ManualWindowClock()
    let a = WindowSession(scope: .protected, authenticator: OwnerAttempts())
    let b = WindowSession(scope: .protected, authenticator: OwnerAttempts())
    let firstCandidate = WindowProtection(session: a, clock: time, visible: { true }, cover: {})
    let first = try #require(firstCandidate)
    let secondCandidate = WindowProtection(session: b, clock: time, visible: { true }, cover: {})
    let second = try #require(secondCandidate)
    await first.unlock()?.value
    await second.unlock()?.value
    try await awaitState { time.count == 2 }
    time.advance(299)
    #expect(first.state == .unlocked && second.state == .unlocked)
    first.recordActivity()
    time.advance(1)
    try await awaitState { time.count == 1 && second.state == .locked() }
    #expect(first.state == .unlocked && b.isLocked)
    time.advance(299, deliver: false)
    first.recordActivity()
    #expect(a.isLocked && first.state == .locked())
    try await awaitState { time.count == 0 }
}

@Test @MainActor
func privateLifecycleRejectsHiddenDelayedDuplicateAndCancelledUnlocks() async throws {
    let time = ManualWindowClock()
    let challenge = OwnerAttempts()
    let owner = WindowSession(scope: .protected, authenticator: challenge)
    let visible = Visibility()
    let policyCandidate = WindowProtection(session: owner, clock: time, visible: { visible.value }, cover: {})
    let policy = try #require(policyCandidate)
    #expect(policy.unlock() == nil && challenge.attempts == 0)
    visible.value = true
    challenge.fail = true
    await policy.unlock()?.value
    #expect(policy.state == .locked(.unavailable) && owner.isLocked)
    challenge.fail = false
    challenge.cancelled = true
    await policy.unlock()?.value
    #expect(policy.state == .locked(.cancelled) && owner.isLocked)
    challenge.cancelled = false
    challenge.delayed = true
    let paused = try #require(policy.unlock())
    try await awaitState { challenge.pending != nil }
    #expect(policy.unlock() == nil && policy.state == .authenticating)
    visible.value = false
    challenge.finish()
    await paused.value
    #expect(policy.state == .locked() && owner.isLocked)
    visible.value = true
    let old = try #require(policy.unlock())
    try await awaitState { challenge.pending != nil }
    policy.cancel()
    #expect(policy.state == .locked(.cancelled) && owner.isLocked)
    #expect(challenge.cancellations == 1)
    challenge.delayed = false
    await policy.unlock()?.value
    let new = try owner.permit()
    challenge.finish()
    await old.value
    #expect(policy.state == .unlocked && (try? owner.permit()) === new)
    policy.lock()
    try await awaitState { time.count == 0 }
}

private actor FirstUsePrompt: OwnerChallenge {
    var key: SymmetricKey?
    func confirmOwner() async throws {}
    func readKey() throws -> SymmetricKey? { key }
    func addKey() throws { key = SymmetricKey(size: .bits256) }
    func invalidate() {}
}

@Test @MainActor
func privateLifecycleRequiresAnExplicitSetupDecisionAndDiscardsItOnInterruption() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let firstPrompt = FirstUsePrompt()
    let owner = WindowSession(
        scope: .protected,
        authenticator: DeviceAuthenticator(store: store, visible: { true }, make: { firstPrompt }))
    let policyCandidate = WindowProtection(
        session: owner, clock: ManualWindowClock(), visible: { true }, cover: {})
    let policy = try #require(policyCandidate)
    #expect(policy.approveSetup() == nil)
    policy.showSetup()
    #expect(policy.state == .setup && policy.unlock() == nil)
    policy.lock()
    #expect(policy.approveSetup() == nil)
    #expect(await firstPrompt.key == nil)
    policy.showSetup()
    await policy.approveSetup()?.value
    #expect(policy.state == .unlocked && !owner.isLocked)
    let created = await firstPrompt.key != nil
    #expect(created)
    owner.close()
}

@Test @MainActor
func privateLifecycleExpiresWorkerAndCommandAccessEvenWhenTimerDeliveryStalls() async throws {
    let time = ManualWindowClock()
    let owner = WindowSession(scope: .protected, authenticator: OwnerAttempts())
    let candidate = WindowProtection(session: owner, clock: time, visible: { true }, cover: {})
    let policy = try #require(candidate)
    await #expect(throws: ReadingError.restricted) { try await owner.unlock() }
    await policy.unlock()?.value
    let grant = try owner.permit()
    time.advance(100)
    policy.recordActivity()
    time.advance(299, deliver: false)
    try grant.check()
    try grant.require(.protected)
    time.advance(1, deliver: false)
    #expect(throws: ReadingError.stale) { try grant.check() }
    #expect(throws: ReadingError.stale) { try grant.require(.protected) }
    #expect(throws: ReadingError.stale) { _ = try grant.cancelOnRevoke {} }
    #expect(throws: ReadingError.locked) { _ = try owner.permit() }
    #expect(owner.isLocked && policy.state == .locked())
}

@Test @MainActor
func privateLifecycleRevokesWhenItsWindowControllerDisappears() async throws {
    let time = ManualWindowClock()
    let owner = WindowSession(scope: .protected, authenticator: OwnerAttempts())
    var policy = WindowProtection(session: owner, clock: time, visible: { true }, cover: {})
    await policy?.unlock()?.value
    let grant = try owner.permit()
    try await awaitState { time.count == 1 }
    policy = nil
    #expect(owner.isLocked)
    #expect(throws: ReadingError.stale) { try grant.check() }
    try await awaitState { time.count == 0 }
    await #expect(throws: ReadingError.restricted) { try await owner.unlock() }
}
