import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@Test(.readerFixture, arguments: [false, true]) @MainActor
func retryDoesNotAppearWhenIdleExpiryInterruptsTheAvailabilityRead(setting: Bool) async throws {
    let fixture = try await SavedReader(
        [.init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted))],
        scope: .protected, policy: "public")
    defer { fixture.close() }
    _ = try await fixture.save(check: true)
    let reader = try await fixture.cold()
    defer { reader.close() }
    let clock = ReviewReadClock()
    reader.session.lock()
    let binding = WindowProtection(session: reader.session, clock: clock, visible: { true }, cover: {})
    let protection = try #require(binding)
    await protection.unlock()?.value
    let grant = try reader.session.permit()
    await reader.restoreWindow(fixture.window)?.value
    await reader.link.inspect()?.value
    let item = try #require(reader.link.item)
    let offer = try #require(reader.versions.update)
    let pending = setting ? reader.link.change(.pin(true), for: item) : reader.versions.later(offer)
    let work = try #require(pending)
    let before = clock.count
    let offered = reader.needsLinkRetry
    let samples = clock.count - before
    try #require(samples > 0 && !offered && reader.hasPendingWrites)
    clock.expire(on: samples)
    let retry = reader.needsLinkRetry
    let expired = (try? grant.check()) == nil
    try #require(expired && !reader.session.isLocked && reader.hasPendingWrites)
    #expect(!retry)
    protection.lock()
    await work.value
}

@Test(.readerFixture) @MainActor
func preparingRecoveryButtonsCannotLockTheReaderDuringPresentation() async throws {
    let fixture = try await SavedReader([.init(404)], scope: .protected)
    defer { fixture.close() }
    _ = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    let clock = ReviewReadClock()
    reader.session.lock()
    let binding = WindowProtection(session: reader.session, clock: clock, visible: { true }, cover: {})
    let protection = try #require(binding)
    await protection.unlock()?.value
    let grant = try reader.session.permit()
    try await #require(reader.restoreWindow(fixture.window)).value
    try await #require(reader.recoveryActions.retry()).value
    try #require(reader.problem == .publisher(.missing))
    let before = clock.count
    let actions = reader.recoveryActions
    let samples = clock.count - before
    try #require(samples > 0 && actions.current === reader)
    let requests = fixture.server.requests.count
    clock.expire(on: samples)
    let expired = reader.recoveryActions
    try #require((try? grant.check()) == nil)
    #expect(!reader.session.isLocked && protection.state == .unlocked)
    #expect(expired.current == nil && actions.retry() == nil)
    #expect(fixture.server.requests.count == requests)
    protection.lock()
    await protection.unlock()?.value
    #expect(expired.retry() == nil && actions.retry() == nil)
    #expect(fixture.server.requests.count == requests)
}
