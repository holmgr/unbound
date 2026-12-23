import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func focusedNavigationWinsEvenWhenOlderWindowsSaveAndCloseLast() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let one = WindowSession(scope: .ordinary)
    let two = WindowSession(scope: .ordinary)
    let id = try await store.saveTestManual(
        .original, response: dates.response("public"), permit: one.permit()
    ).item.id
    try await one.openSaved(id, from: store)
    try await two.openSaved(id, from: store)
    try await one.showPage(2)
    let late = try one.captureProgress(.focusedNavigation)
    let desired = SourcePosition(page: 1, offset: 334)
    try await two.showPage(1, at: desired)
    var style = ReaderStyle()
    style.pointSize = 25
    style.palette = .sepia
    try two.perform(.style(style))
    try two.perform(.mode(.original))
    try await store.save(two.captureProgress(.focusedNavigation))
    two.close()
    try await one.showPage(3)
    let background = try one.captureProgress(.restoreWindow)
    try await store.save(background)
    try await store.save(late)
    one.close()
    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let fresh = WindowSession(scope: .ordinary)
    let reading = try await fresh.openSaved(id, from: cold)
    #expect(reading.anchor == desired)
    #expect(reading.style == style)
    #expect(reading.mode == .original)
    let restored = WindowSession(scope: .ordinary, id: one.id)
    let separate = try await restored.openSaved(id, from: cold, restoring: true)
    #expect(separate.page.index == 3)
    #expect(separate.mode == .reader)
    #expect(separate.style == ReaderStyle())
    #expect(try await cold.recover(permit: fresh.permit()).interrupted == 0)
    fresh.close()
    restored.close()
}

@Test(.libraryFixture) @MainActor
func interruptedProtectedProgressLeavesOnlyTheLastCommittedAnchorAndAnEncryptedNotice() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let identity = StorageOwner()
    let reader = WindowSession(scope: .protected, authenticator: identity)
    try await reader.unlock()
    let marker = UUID()
    let id = try await store.saveTestManual(
        .original, response: dates.response("private"), permit: reader.permit(), sentinel: marker
    ).item.id
    try await reader.openSaved(id, from: store)
    let desired = SourcePosition(page: 1, offset: 334)
    try await reader.showPage(1, at: desired)
    try await store.save(reader.captureProgress(.focusedNavigation))
    try await reader.showPage(3)
    let interrupted = try reader.captureProgress(.focusedNavigation)
    try await store.markPending(interrupted)
    reader.lock()
    await #expect(throws: ReadingError.stale) { try await store.save(interrupted) }
    #expect(throws: ReadingError.locked) { try reader.captureProgress(.restoreWindow) }
    try await reader.unlock()
    #expect(try await store.recover(permit: reader.permit()).interrupted == 1)
    #expect(try await reader.openSaved(id, from: store, restoring: true).anchor == desired)
    let hidden = try !MarkerCheck(marker).detectsFiles(in: space.root)
    #expect(hidden)
    reader.close()
}

@Test(.libraryFixture) @MainActor
func revalidationStoresCoordinatesWithoutReproducingTheManualInMetadata() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    let permit = try reader.permit()
    let id = try await store.saveTestManual(
        .original, response: dates.response("max-age=90,must-revalidate"), permit: permit
    ).item.id
    try await reader.openSaved(id, from: store)
    let position = SourcePosition(page: 1, offset: 334)
    try await reader.showPage(1, at: position)
    try await store.save(reader.captureProgress(.focusedNavigation))
    let files = ManagedFiles(root: space.root, scope: .ordinary)
    let payload = try CatalogDatabase.transaction(files, .read, permit: permit) { try $0.read(id) }
    let bytes = try #require(payload)
    #expect(bytes.range(of: Data("Compare".utf8)) == nil)
    #expect(bytes.range(of: Data("second observation".utf8)) == nil)
    #expect(try await reader.openSaved(id, from: store).anchor == position)
    reader.close()
}
