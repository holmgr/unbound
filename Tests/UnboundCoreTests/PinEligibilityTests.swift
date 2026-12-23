import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func pinEligibilityRequiresTheSameDisplayedDefaultAndDeadlineAtCommit() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let a = try await store.saveTestManual(
        .original, response: dates.response("public"), permit: grant
    ).item
    try await reader.openSaved(a.id, from: store)
    let change = try await store.prepareRefresh(a.id, permit: grant)
    _ = try await store.validateFixture(
        change, dates: dates, headers: ["Cache-Control": "must-revalidate, max-age=60"])
    await #expect(throws: ReadingError.stale) {
        try await store.pin(a.id, enabled: true, permit: grant, expecting: a)
    }
    let expires = try await reader.linkedItem(in: store)
    #expect(!expires.isPinned && expires.reuse == .offlineUntil(dates.now.addingTimeInterval(60)))
    let pinned = try await store.pin(a.id, enabled: true, permit: grant, expecting: expires)
    #expect(pinned.isPinned && pinned.pinRequested)
    dates.advance(60)
    let expired = try await reader.linkedItem(in: store)
    #expect(!expired.isPinned && expired.pinRequested)
    let off = try await store.pin(a.id, enabled: false, permit: grant, expecting: expired)
    #expect(!off.pinRequested && !off.isPinned)
    _ = try await store.refreshManual(
        a.id, .inserted, response: dates.response("public", etag: "\"b\""), permit: grant)
    let b = try #require(try await reader.revisionChoices(in: store).first)
    #expect(try await reader.activate(b, in: store, resolution: .beginning) == .displayed(b.id))
    await #expect(throws: ReadingError.stale) {
        try await store.pin(a.id, enabled: true, permit: grant, expecting: a)
    }
    let newDefault = try await store.item(a.id, permit: grant)
    #expect(!newDefault.pinRequested && newDefault.revision == b.id)
    let other = try await store.saveTestManual(
        .duplicated, response: dates.response("public"), permit: grant
    ).item
    await #expect(throws: ReadingError.stale) {
        try await store.pin(a.id, enabled: true, permit: grant, expecting: other)
    }
    #expect(try await !store.item(a.id, permit: grant).pinRequested)
}
