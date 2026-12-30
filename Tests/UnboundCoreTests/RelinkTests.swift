import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func relinkReplacesOnlyTheReadGrantAndRestoresAWindowAfterRestart() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let initial = source.root.appending(component: "Guide.pdf")
    let next = source.root.appending(component: "New name.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: initial)
    let files = LocalFiles()
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let first = WindowSession(scope: .ordinary)
    let reading = try await first.openFile(initial, using: files)
    let focused = SourcePosition(page: 1, offset: 334)
    try await first.showPage(1, at: focused)
    let document = try await first.rememberLocal(in: store, using: files)
    let grant = try first.permit()
    let saved = try await store.localFile(document, permit: grant)
    let pending = try saved.opening(try await files.read(initial, permit: grant), in: store, restoring: nil)
    try await first.showPage(2)
    try await store.save(first.captureProgress(.restoreWindow))
    try FileManager.default.removeItem(at: initial)
    try bytes.write(to: next)
    let restored = try await first.relinkLocal(document, to: next, in: store, using: files, restoring: true)
    #expect(restored.document == document && restored.revision == reading.revision)
    #expect(restored.anchor.page == 2)
    let current = try await store.localFile(document, permit: grant)
    #expect(current.name == next.lastPathComponent && current.pathKey != saved.pathKey)
    #expect(current.bookmark != saved.bookmark && current.access != saved.access)
    #expect(current.revisions == saved.revisions)
    await #expect(throws: ReadingError.stale) { try await first.open(pending) }
    first.close()
    let fresh = WindowSession(scope: .ordinary)
    let cold = LibraryStore(root: space.root, scope: .ordinary)
    let resumed = try await fresh.reopenLocal(document, from: cold, using: LocalFiles())
    #expect(resumed.anchor == focused && resumed.revision == reading.revision)
    #expect(try Data(contentsOf: next) == bytes)
    #expect(!FileManager.default.fileExists(atPath: initial.path))
}

@Test(.libraryFixture) @MainActor
func relinkRefusesDifferentBytesAndAnotherRecordsPathWithoutSwitching() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let store = LibraryStore(root: source.root.appending(component: "store"), scope: .ordinary)
    let original = source.root.appending(component: "First.pdf")
    let other = source.root.appending(component: "Second.pdf")
    let changed = source.root.appending(component: "Different.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: original)
    try bytes.write(to: other)
    try ReferenceManual.pdf(.inserted).write(to: changed)
    let files = LocalFiles()
    let reader = WindowSession(scope: .ordinary)
    try await reader.openFile(original, using: files)
    let id = try await reader.rememberLocal(in: store, using: files)
    let current = try await reader.openFile(other, using: files)
    try await reader.rememberLocal(in: store, using: files)
    let access = try await store.localFile(id, permit: reader.permit()).access
    await #expect(throws: LocalFailure.changed) {
        _ = try await reader.relinkLocal(id, to: changed, in: store, using: files)
    }
    await #expect(throws: StorageFailure.conflict) {
        _ = try await reader.relinkLocal(id, to: other, in: store, using: files)
    }
    #expect(try reader.perform(.inspect).document == current.document)
    #expect(try await store.localFile(id, permit: reader.permit()).access == access)
    #expect(try await store.localItems(permit: reader.permit()).count == 2)
}

@Test(.libraryFixture) @MainActor
func relinkRequiresSameScopeAndALiveWindow() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = source.root.appending(component: "Synthetic.pdf")
    let marker = UUID()
    let chosen = source.root.appending(component: marker.uuidString + ".pdf")
    let bytes = ReferenceManual.pdf(.original, sentinel: marker)
    try bytes.write(to: file)
    try bytes.write(to: chosen)
    let files = LocalFiles()
    let reader = WindowSession(scope: .protected, authenticator: StorageOwner())
    let store = LibraryStore(root: space.root, scope: .protected)
    try await reader.unlock()
    try await reader.openFile(file, using: files)
    let id = try await reader.rememberLocal(in: store, using: files)
    let ordinary = WindowSession(scope: .ordinary)
    await #expect(throws: ReadingError.restricted) {
        _ = try await ordinary.relinkLocal(id, to: chosen, in: store, using: files)
    }
    try await reader.relinkLocal(id, to: chosen, in: store, using: files)
    reader.lock()
    await #expect(throws: ReadingError.locked) {
        _ = try await reader.relinkLocal(id, to: file, in: store, using: files)
    }
    let hidden = try !MarkerCheck(marker).detectsFiles(in: space.root)
    #expect(hidden)
}

@Test(.libraryFixture) @MainActor
func supersededRememberedInstallationRollsBackTheGrantAndWindowPosition() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let file = source.root.appending(component: "Gauge.pdf")
    let replacement = source.root.appending(component: "Relinked.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    try FileManager.default.copyItem(at: file, to: replacement)
    let root = source.root.appending(component: "store")
    let store = LibraryStore(root: root, scope: .ordinary)
    let files = LocalFiles()
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let grant = try owner.permit()
    let original = try await owner.openFile(file, using: files)
    let document = try await owner.rememberLocal(in: store, using: files)
    let saved = try await store.localFile(document, permit: grant)
    let row = try #require(try await store.localItems(permit: grant).first)
    let snapshot = try await files.read(replacement, permit: grant)
    var request = try saved.opening(snapshot, in: store, restoring: owner.id)
    request.remembered?.renewedBookmark = try await files.makeBookmark(for: snapshot.source, permit: grant)
    let attempt = FileResumeAttempt()
    try await owner.showPage(2)
    let edit = try owner.captureProgress(.restoreWindow)
    try #require(edit.record.passage.position != original.anchor)
    attempt.invalidate()
    await #expect(throws: FileResumeAttempt.Superseded.self) {
        try await store.resumeFile(request, edit: edit, attempt: attempt)
    }
    let cold = LibraryStore(root: root, scope: .ordinary)
    let persisted = try await cold.localFile(document, permit: grant)
    #expect(persisted.access == saved.access && persisted.bookmark == saved.bookmark)
    #expect(persisted.pathKey == saved.pathKey && persisted.name == saved.name)
    #expect(persisted.history.windows[owner.id]?.passage.position == original.anchor)
    #expect(row.lifetime.isCurrent)
}
