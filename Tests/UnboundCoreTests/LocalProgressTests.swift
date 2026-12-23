import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func localProgressOrdersTwoWindowsAndKeepsPassiveRestorationSeparate() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let file = source.root.appending(component: "Gauge.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: file)
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let files = LocalFiles()
    let first = WindowSession(scope: .ordinary)
    let second = WindowSession(scope: .ordinary)
    try await first.openFile(file, using: files)
    let id = try await first.rememberLocal(in: store, using: files)
    try await second.reopenLocal(id, from: store, using: files)
    try await first.showPage(2)
    let late = try first.captureProgress(.focusedNavigation)
    let exact = SourcePosition(page: 1, offset: 334)
    try await second.showPage(1, at: exact)
    try second.perform(.mode(.original))
    try await store.save(second.captureProgress(.focusedNavigation))
    second.close()
    try await first.showPage(3)
    try await store.save(first.captureProgress(.restoreWindow))
    try await store.save(late)
    first.close()

    let cold = LibraryStore(root: space.root, scope: .ordinary)
    let fresh = WindowSession(scope: .ordinary)
    let restoring = WindowSession(scope: .ordinary, id: first.id)
    let resumed = try await fresh.reopenLocal(id, from: cold, using: files)
    #expect(resumed.anchor == exact && resumed.mode == .original)
    let other = try await restoring.reopenLocal(id, from: cold, using: files, restoring: true)
    #expect(other.anchor.page == 3 && other.mode == .reader)
    #expect(try await cold.recover(permit: fresh.permit()).interrupted == 0)
    #expect(try Data(contentsOf: file) == bytes)
}

@Test(.libraryFixture) @MainActor
func localProgressRejectsLateProtectedWritesAndExposesInterruptedSavesOnlyAfterUnlock() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let marker = UUID()
    let file = source.root.appending(component: marker.uuidString + ".pdf")
    try ReferenceManual.pdf(.original, sentinel: marker).write(to: file)
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let files = LocalFiles()
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await owner.unlock()
    try await owner.openFile(file, using: files)
    let id = try await owner.rememberLocal(in: store, using: files)
    try await owner.showPage(1)
    try await store.save(owner.captureProgress(.focusedNavigation))
    try await owner.showPage(3)
    let pending = try owner.captureProgress(.focusedNavigation)
    try await store.markPending(pending)
    let grant = try owner.permit()
    owner.lock()
    await #expect(throws: ReadingError.stale) { try await store.save(pending) }
    await #expect(throws: ReadingError.stale) { try await store.recover(permit: grant) }
    try await owner.unlock()
    #expect(try await store.recover(permit: owner.permit()).interrupted == 1)
    let reopened = try await owner.reopenLocal(id, from: store, using: LocalFiles(), restoring: true)
    let committed = reopened.anchor.page
    #expect(committed == 1)
    owner.lock()
    let hidden = try !MarkerCheck(marker).detectsFiles(in: space.root)
    #expect(hidden)
}
