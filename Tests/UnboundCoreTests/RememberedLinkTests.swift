import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func rememberedLinksSortByIntentionalReadingIndependentOfChecksAndPins() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let a = try await store.saveTestManual(.original, response: dates.response("public"), permit: grant).item
    let creation = dates.now
    dates.advance(10)
    let b = try await store.saveTestManual(.inserted, response: dates.response("public"), permit: grant).item
    dates.advance(10)
    _ = try await store.pin(a.id, enabled: true, permit: grant)
    try await store.setUpdates(.manualOnly, for: a.id, permit: grant)
    let server = try await LocalPublisher.start([.manual(.inserted)])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    _ = try await client.check(a.id, permit: grant)
    let listed = try await store.linkedItems(permit: grant)
    #expect(listed.map(\.id) == [b.id, a.id])
    let previous = try #require(listed.last)
    #expect(previous.pinRequested && previous.lastRead == creation)
    #expect(previous.revision == a.revision && previous.host == "manuals.example.com")
    #expect(previous.updates == .manualOnly && previous.hasUpdate && previous.lastChecked == dates.now)
    #expect(previous.title == "A Field Guide to Tides")
    #expect(previous.position == nil)
    try await reader.openSaved(a.id, from: store)
    try await store.save(reader.captureProgress(.restoreWindow))
    #expect(try await store.linkedItems(permit: grant).first?.id == b.id)
    let old = try reader.captureProgress(.focusedNavigation)
    _ = try await reader.showPage(2)
    dates.advance(10)
    try await store.save(reader.captureProgress(.focusedNavigation))
    let readingTime = dates.now
    dates.advance(10)
    try await store.save(old)
    try await store.save(reader.captureProgress(.focusedPreferences))
    try await reader.showPage(3)
    try await store.save(reader.captureProgress(.restoreWindow))
    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let recent = try await cold.linkedItems(permit: grant)
    #expect(recent.map(\.id) == [a.id, b.id])
    #expect(recent.first?.lastRead == readingTime)
    #expect(recent.first?.position?.page == 3 && recent.first?.revision == a.revision)
    let choice = try #require(try await reader.revisionChoices(in: store).first)
    dates.advance(10)
    _ = try await reader.activate(choice, in: store, resolution: .beginning)
    let accepted = try #require(try await cold.linkedItems(permit: grant).first)
    #expect(accepted.lastRead == dates.now && accepted.revision == choice.id && !accepted.hasUpdate)
    #expect(accepted.position?.page == 1)
}

@Test(.libraryFixture) @MainActor
func rememberedLinkMetadataSurvivesMissingBytesAndDoesNotAdvertiseOfflineAccess() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let a = try await store.saveTestManual(.original, response: dates.response("no-cache"), permit: grant)
        .item
    let body = try #require(space.files.first { $0.pathExtension == "body" })
    try FileManager.default.removeItem(at: body)
    let listed = try #require(try await store.linkedItems(permit: grant).first)
    #expect(listed.id == a.id && listed.title == nil && !listed.hasUpdate)
    let checked = try await store.item(a.id, permit: grant)
    #expect(checked.reuse == .connectionRequired && !checked.canPin && checked.byteCount == 0)
}

@Test(.libraryFixture) @MainActor
func rememberedLinkWithdrawsCoordinatesAtTheRevalidationDeadline() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let saved = try await store.saveTestManual(
        .original, response: dates.response("must-revalidate, max-age=60"), permit: grant)
    try await reader.openSaved(saved.item.id, from: store)
    try await reader.showPage(1, at: SourcePosition(page: 1, offset: 334))
    try await store.save(reader.captureProgress(.focusedNavigation))
    let row = try #require(try await store.linkedItems(permit: grant).first)
    #expect(row.position?.page == 2 && row.position?.section == nil && row.title == nil)
    dates.advance(60)
    #expect(row.position == nil)
    #expect(try await store.linkedItems(permit: grant).first?.position == nil)
}

@Test(.libraryFixture) @MainActor
func rememberedLinkNamesDisappearWithTheirPrivateGrant() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let reader = WindowSession(scope: .protected, authenticator: StorageOwner())
    let other = WindowSession(scope: .ordinary)
    defer {
        reader.close()
        other.close()
    }
    try await reader.unlock()
    let grant = try reader.permit()
    let marker = UUID()
    let saved = try await store.saveTestManual(
        .original, response: dates.response("private"), permit: grant, sentinel: marker
    ).item
    let entry = try #require(try await store.linkedItems(permit: grant).first)
    let recognized = entry.title == marker.uuidString
    #expect(recognized && entry.id == saved.id && entry.host != nil)
    try await reader.openSaved(saved.id, from: store)
    try await reader.showPage(1)
    try await store.save(reader.captureProgress(.focusedNavigation))
    let moved = try #require(try await store.linkedItems(permit: grant).first)
    #expect(moved.position?.page == 2)
    #expect(try !MarkerCheck(marker).detectsFiles(in: space.root))
    reader.lock()
    #expect(entry.title == nil && entry.host == nil)
    #expect(moved.position == nil)
    await #expect(throws: ReadingError.stale) { try await store.linkedItems(permit: grant) }
    await #expect(throws: ReadingError.restricted) { try await store.linkedItems(permit: other.permit()) }
    try await reader.unlock()
    #expect(entry.title == nil && entry.host == nil)
    #expect(try await store.linkedItems(permit: reader.permit()).first?.title != nil)
}
