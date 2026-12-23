import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func windowLinkStatusDescribesTheDisplayedRevisionThroughAcceptanceExpiryAndFailure() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let first = WindowSession(scope: .ordinary)
    let second = WindowSession(scope: .ordinary)
    defer {
        first.close()
        second.close()
    }
    let grant = try first.permit()
    let a = try await store.saveTestManual(
        .original, response: dates.response("must-revalidate, max-age=60"), permit: grant
    ).item
    try await first.openSaved(a.id, from: store)
    try await second.openSaved(a.id, from: store)
    _ = try await store.pin(a.id, enabled: true, permit: grant)
    let deadline = dates.now.addingTimeInterval(60)
    let status = try await second.linkedItem(in: store)
    #expect(status.reuse == .offlineUntil(deadline))
    #expect(status.freshUntil == deadline && status.isPinned)
    dates.advance(35)
    _ = try await store.refreshManual(
        a.id, .inserted, response: dates.response("max-age=300", etag: "\"b\""), permit: grant)
    let b = try #require(try await first.revisionChoices(in: store).first)
    let accepted = try await first.activate(b, in: store)
    #expect(accepted == .displayed(b.id))
    let newest = try await first.linkedItem(in: store)
    #expect(newest.defaultRevision == b.id && newest.revision == b.id && newest.isPinned)
    #expect(newest.freshUntil == dates.now.addingTimeInterval(300))
    let older = try await second.linkedItem(in: store)
    #expect(older.defaultRevision == b.id && older.revision == a.revision)
    #expect(older.publisher == b.id && older.publisherVerifiedAt == dates.now)
    #expect(older.verifiedAt == a.verifiedAt && older.byteCount == a.byteCount)
    #expect(older.reuse == .offlineUntil(deadline) && !older.isPinned)
    dates.advance(25)
    let failed = try await store.prepareRefresh(a.id, permit: grant)
    try await store.failed(failed, problem: .offline)
    let expired = try await second.linkedItem(in: store)
    #expect(!expired.isFresh && expired.freshUntil == nil && expired.reuse == .connectionRequired)
    #expect(expired.lastFailure == .offline && expired.lastAttempt == dates.now)
    #expect(expired.publisherVerifiedAt == newest.verifiedAt && expired.verifiedAt == a.verifiedAt)
    #expect(try second.perform(.inspect).revision == a.revision)
    #expect(try await first.linkedItem(in: store).isPinned)
}

@Test(.libraryFixture) @MainActor
func windowLinkStatusRequiresTheActiveLibraryAndAnAuthorizedLink() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let session = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { session.close() }
    try await session.unlock()
    try await session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    await #expect(throws: ReadingError.restricted) { try await session.linkedItem(in: store) }
    let stored = try await store.saveTestManual(
        .original, response: TestDates().response("public"), permit: session.permit())
    try await session.openSaved(stored.item.id, from: store)
    let ordinary = LibraryStore(root: space.root, scope: .ordinary)
    await #expect(throws: ReadingError.restricted) { try await session.linkedItem(in: ordinary) }
    let result = try await session.linkedItem(in: store)
    #expect(result.id == stored.item.id && result.host == "manuals.example.com")
    session.lock()
    await #expect(throws: ReadingError.locked) { try await session.linkedItem(in: store) }
}
