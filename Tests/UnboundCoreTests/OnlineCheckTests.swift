import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func onlineChangeOffersAFreshRequestWithoutStagingTheBodyOrDisablingAnOlderPermittedCopy() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    let permit = try reader.permit()
    let item = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    _ = try await store.pin(item.id, enabled: true, permit: permit)
    let files = Set(space.files)
    dates.advance(500)
    let attempt = try await store.prepareRefresh(item.id, permit: permit)
    let marker = UUID()
    let response = Representation(
        effective: try PublisherURL("https://cdn.example.com/" + marker.uuidString),
        headers: ["Cache-Control": "no-store", "ETag": "\"" + marker.uuidString + "\""], requested: dates.now,
        received: dates.now)
    await #expect(throws: ReadingError.restricted) {
        try await store.startResponse(attempt, response: response)
    }
    let outcome = try await store.finishOnlineCheck(
        attempt, response: response, bytes: ReferenceManual.pdf(.inserted, sentinel: marker))
    #expect(outcome == .onlineOnly)
    #expect(Set(space.files) == files)
    let hidden = try !MarkerCheck(marker).detectsFiles(in: space.root)
    #expect(hidden)
    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let status = try await cold.item(item.id, permit: permit)
    #expect(status.hasOnlineUpdate && status.isPinned)
    let listing = try #require(try await cold.linkedItems(permit: permit).first)
    #expect(listing.hasOnlineUpdate && !listing.hasUpdate)
    #expect(status.publisherVerifiedAt == dates.now)
    #expect(status.verifiedAt == item.verifiedAt)
    #expect(try await reader.openSaved(item.id, from: cold).revision == item.revision)
    #expect(
        try await cold.prepareRefresh(item.id, permit: permit).conditions(for: attempt.response.effective)
            .isEmpty)
    _ = try await cold.refreshManual(item.id, .inserted, response: dates.response("public"), permit: permit)
    #expect(try await !cold.item(item.id, permit: permit).hasOnlineUpdate)
    reader.close()
}

@Test(.libraryFixture) @MainActor
func invalidOnlineBodyDoesNotTouchStorageAndAnIdenticalNoStoreRevokesReuse() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    let permit = try reader.permit()
    let item = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    try await reader.openSaved(item.id, from: store)
    dates.advance(5)
    let attempt = try await store.prepareRefresh(item.id, permit: permit)
    let response = try dates.response("no-store")
    await #expect(throws: PDFReadError.invalid) {
        try await store.finishOnlineCheck(attempt, response: response, bytes: Data("HTML".utf8))
    }
    #expect(try await store.item(item.id, permit: permit).verifiedAt == item.verifiedAt)
    _ = try await store.finishOnlineCheck(attempt, response: response, bytes: ReferenceManual.pdf(.original))
    let status = try await store.item(item.id, permit: permit)
    #expect(status.byteCount == 0 && !status.hasOnlineUpdate && status.reuse == .onlineOnly)
    let listing = try #require(try await store.linkedItems(permit: permit).first)
    #expect(!listing.hasOnlineUpdate && !listing.hasUpdate)
    #expect(try reader.perform(.read).revision == item.revision)
    await #expect(throws: ReadingError.restricted) { try await reader.openSaved(item.id, from: store) }
    reader.close()
}
