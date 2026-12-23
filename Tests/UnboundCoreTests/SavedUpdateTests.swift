import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: ["no-cache", "max-age=5, must-revalidate"]) @MainActor
func savedUpdateReviewAfterRestartNeverNeedsToDisplayTheExpiredPDF(policy: String) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let server = try await LocalPublisher.start([
        .manual(.original, policy: policy, etag: "\"a\""),
        .manual(.inserted, policy: "no-cache", etag: "\"b\""),
        .init(304),
    ])
    defer { server.stop() }
    let setup = WindowSession(scope: .ordinary)
    let opened = try await setup.openLink(
        PublisherURL("https://manuals.example.com/current"),
        using: LinkedLibrary(store: store, route: server.route)
    ).reading
    let id = opened.document
    try await setup.showPage(1, at: SourcePosition(page: 1, offset: 334))
    try await store.save(setup.captureProgress(.focusedNavigation))
    setup.close()
    dates.advance(500)
    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let client = LinkedLibrary(store: cold, route: server.route)
    let reader = WindowSession(scope: .ordinary, id: setup.id)
    defer { reader.close() }
    await #expect(throws: ReadingError.restricted) {
        try await reader.openSaved(id, from: cold, restoring: true)
    }
    await #expect(throws: ReadingError.stale) {
        try await reader.openValidated(id, using: client, restoring: true)
    }
    #expect(throws: ReadingError.empty) { try reader.perform(.read) }
    let status = try await cold.item(id, permit: reader.permit())
    #expect(status.revision == opened.revision && status.publisher != opened.revision)
    let pending = try #require(try await reader.reviewSavedUpdate(id, in: cold, restoring: true))
    #expect(pending.id == status.publisher && pending.document == id && !pending.isDeferred)
    #expect(pending.savedPage == 1 && !pending.hasTextContext && !pending.hasPreviousPosition)
    #expect(pending.reuse == .connectionRequired && pending.verifiedAt == dates.now)
    #expect(server.requests.count == 2)
    try await reader.later(pending)
    await #expect(throws: ReadingError.stale) { try await reader.later(pending) }
    #expect(throws: ReadingError.empty) { try reader.perform(.copy) }
    reader.close()
    let restored = WindowSession(scope: .ordinary, id: reader.id)
    defer { restored.close() }
    await #expect(throws: ReadingError.stale) {
        try await restored.openValidated(id, using: client, restoring: true)
    }
    let review = try #require(try await restored.reviewSavedUpdate(id, in: cold, restoring: true))
    #expect(review.id == pending.id && review.isDeferred && review.savedPage == 1)
    #expect(throws: ReadingError.empty) { try restored.perform(.inspect) }
    #expect(try await cold.item(id, permit: restored.permit()).revision == opened.revision)
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"b\""])
}

@Test(.libraryFixture) @MainActor
func savedUpdateReviewIsBoundToOneOpenGrantAndReadingOrder() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let owner = StorageOwner()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let one = WindowSession(scope: .protected, authenticator: owner)
    let two = WindowSession(scope: .protected, authenticator: owner)
    defer {
        one.close()
        two.close()
    }
    try await one.unlock()
    try await two.unlock()
    let permit = try one.permit()
    let item = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    let id = item.id
    #expect(try await one.reviewSavedUpdate(id, in: store) == nil)
    try await two.openSaved(id, from: store)
    try await two.showPage(1)
    try await store.save(two.captureProgress(.focusedNavigation))
    _ = try await store.refreshManual(id, .inserted, response: dates.response("public"), permit: permit)
    let first = try #require(try await one.reviewSavedUpdate(id, in: store))
    #expect(first.savedPage == 1 && first.hasTextContext)
    await #expect(throws: ReadingError.stale) { try await two.later(first) }
    try two.perform(.mode(.original))
    try await store.save(two.captureProgress(.focusedPreferences))
    await #expect(throws: ReadingError.stale) { try await one.later(first) }
    let second = try #require(try await one.reviewSavedUpdate(id, in: store))
    try await two.showPage(2)
    try await store.save(two.captureProgress(.focusedNavigation))
    await #expect(throws: ReadingError.stale) { try await one.later(second) }
    let abandoned = try #require(try await one.reviewSavedUpdate(id, in: store))
    #expect(abandoned.savedPage == 2 && !abandoned.isDeferred)
    one.cancelOpen()
    await #expect(throws: ReadingError.stale) { try await one.later(abandoned) }
    let revoked = try #require(try await one.reviewSavedUpdate(id, in: store))
    one.lock()
    try await one.unlock()
    await #expect(throws: ReadingError.stale) { try await one.later(revoked) }
    let current = try #require(try await one.reviewSavedUpdate(id, in: store))
    _ = try await store.refreshManual(id, .deleted, response: dates.response("public"), permit: one.permit())
    await #expect(throws: ReadingError.stale) { try await one.later(current) }
    let replacement = try #require(try await one.reviewSavedUpdate(id, in: store))
    #expect(replacement.id != current.id && !replacement.isDeferred)
    #expect(try two.perform(.read).revision == item.revision)
}
