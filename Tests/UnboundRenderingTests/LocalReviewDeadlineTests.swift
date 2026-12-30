import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@MainActor private final class LocalReviewOwner: SessionAuthenticating {
    private let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@Test(.readerFixture) @MainActor
func localReviewCannotReviveAnUnboundMonitorWarningAfterUnlock() async throws {
    let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString + ".pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let session = WindowSession(scope: .protected, authenticator: LocalReviewOwner())
    defer { session.close() }
    let clock = ReviewReadClock()
    let controller = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
    let protection = try #require(controller)
    await protection.unlock()?.value
    let files = LocalFiles()
    try await session.openFile(file, using: files)
    let changes = LocalReview(session: session, files: files)

    // Let attach read the local revision, then expire before the surface can bind to it.
    let start = clock.count
    _ = try session.perform(.read)
    clock.expire(on: clock.count - start + 1)
    await changes.attach()
    try #require(session.isLocked && !changes.isMonitoring)
    await protection.unlock()?.value
    try session.permit().check()
    #expect(changes.notice == .none && !changes.showsNotice)
    try await session.openFile(file, using: files)
    await changes.attach()
    #expect(changes.isMonitoring && changes.notice == .none)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func localReviewWithholdsPassageAndRecheckBeforeTheIdleAlarm(active: Bool) async throws {
    let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString + ".pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let session = WindowSession(scope: .protected, authenticator: LocalReviewOwner())
    let clock = FixtureWindowClock()
    let controller = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
    let protection = try #require(controller)
    await protection.unlock()?.value
    let grant = try session.permit()
    let reader = ReaderWindow(session: session)
    let ordinary = ReaderWindow(session: WindowSession(scope: .ordinary))
    defer {
        reader.close()
        ordinary.close()
    }
    for window in [reader, ordinary] {
        await window.openFile(file).value
        try await window.display.go(to: 1)
    }
    try ReferenceManual.pdf(.duplicated).write(to: file)
    for window in [reader, ordinary] {
        await window.changes.check()?.value
        await window.acceptChange()?.value
        guard case .choose(.ambiguous) = window.changes.notice else {
            Issue.record("Expected a passage decision")
            return
        }
    }

    clock.advance(.seconds(299), deliver: false)
    let changes = reader.changes
    let question = changes.notice
    let recheck = try #require(changes.check())
    try #require(changes.isChecking && changes.isMonitoring && changes.showsNotice && changes.hasOffer)
    if active { protection.recordActivity() }
    // Sample on this actor turn, before the queued check or the alarm can clear the review.
    clock.advance(.seconds(1), deliver: false)
    let authorized = (try? grant.check()) != nil
    let expected = active ? question : LocalReview.Notice.none
    let matches = changes.notice == expected
    let offered = changes.offer != nil
    #expect(authorized == active)
    #expect(matches)
    #expect(changes.showsNotice == active)
    #expect(changes.hasOffer == active)
    #expect(offered == active)
    #expect(changes.isChecking == active)
    #expect(changes.isMonitoring == active)
    #expect(changes.checkOnReturn() == nil)
    #expect(protection.state == .unlocked && !session.isLocked)
    #expect(ordinary.changes.isMonitoring && ordinary.changes.hasOffer && ordinary.changes.showsNotice)

    if active {
        protection.lock()
    } else {
        // An explicit check still enforces the deadline and cancels the queued work.
        #expect(changes.check() == nil)
        #expect(protection.state == .locked())
    }
    await recheck.value
    await protection.unlock()?.value
    try session.permit().check()
    #expect(changes.notice == .none && !changes.hasOffer && !changes.isChecking && !changes.isMonitoring)
    #expect(reader.acceptChange() == nil)
    await reader.openFile(file).value
    #expect(changes.isMonitoring && changes.notice == .none)
}
