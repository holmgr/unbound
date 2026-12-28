import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func rememberedFileRestoresTheExactPassageWithoutKeepingAPDF() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = source.root.appending(component: "Gauge № 2.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: file)
    let files = LocalFiles()
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let reader = WindowSession(scope: .ordinary)
    let first = try await reader.openFile(file, using: files)
    #expect(space.files.isEmpty)
    let desired = SourcePosition(page: 1, offset: 334)
    try await reader.showPage(1, at: desired)
    try reader.perform(.mode(.original))
    var style = ReaderStyle()
    style.pointSize = 25
    style.palette = .paper
    try reader.perform(.style(style))
    let id = try await reader.rememberLocal(in: store, using: files)
    #expect(first.document == id)
    reader.close()
    let cold = LibraryStore(root: space.root, scope: .ordinary)
    let next = WindowSession(scope: .ordinary)
    let items = try await cold.localItems(permit: next.permit())
    #expect(items.map(\.id) == [id])
    #expect(items.first?.name == file.lastPathComponent)
    #expect(items.first?.position?.page == 2 && items.first?.revision == first.revision)
    #expect(items.first?.position?.section == "A second observation")
    #expect(try await cold.documentIDs(permit: next.permit()).isEmpty)
    let restored = try await next.reopenLocal(id, from: cold, using: LocalFiles())
    #expect(restored.origin == .local && restored.revision == first.revision)
    #expect(restored.anchor == desired && restored.mode == .original)
    #expect(restored.style == style)
    #expect(try next.originalBytes(for: restored.revision) == bytes)
    #expect(try await cold.recover(permit: next.permit()) == RecoveryReport())
    for item in space.files {
        #expect(item.pathExtension != "body" && item.pathExtension != "partial")
        let data = try Data(contentsOf: item)
        #expect(data.range(of: bytes) == nil)
    }
    #expect(try Data(contentsOf: file) == bytes)
    let updated = ReferenceManual.pdf(.inserted)
    let handle = try FileHandle(forWritingTo: file)
    try handle.truncate(atOffset: 0)
    try handle.write(contentsOf: updated)
    try handle.close()
    await #expect(throws: LocalFailure.changed) { try await next.reopenLocal(id, from: cold, using: files) }
    // An atomic replacement changes the file identity and invalidates the grant
    // before Unbound can inspect the bytes. Do not retry with the old path.
    try replaceFile(file, contents: updated)
    await #expect(throws: LocalFailure.staleGrant) {
        try await next.reopenLocal(id, from: cold, using: files)
    }
    #expect(try next.perform(.read).anchor == desired)
    #expect(try next.originalBytes(for: restored.revision) == bytes)
}

@Test(.libraryFixture) @MainActor
func rememberedFileRemainsProtectedAndCannotBeOpenedWithAnUnrelatedGrant() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let marker = UUID()
    let file = source.root.appending(component: marker.uuidString + ".pdf")
    try ReferenceManual.pdf(.original, sentinel: marker).write(to: file)
    let files = LocalFiles()
    let store = LibraryStore(root: space.root, scope: .protected)
    let ordinary = LibraryStore(root: space.root, scope: .ordinary)
    let identity = StorageOwner()
    let reader = WindowSession(scope: .protected, authenticator: identity)
    let peer = WindowSession(scope: .protected, authenticator: identity)
    let plain = WindowSession(scope: .ordinary)
    try await reader.unlock()
    try await peer.unlock()
    let opened = try await reader.openFile(file, using: files)
    await #expect(throws: ReadingError.restricted) {
        try await reader.rememberLocal(in: ordinary, using: files)
    }
    #expect(space.files.isEmpty)
    let grant = try reader.permit()
    let id = try await reader.rememberLocal(in: store, using: files)
    let listed = try #require(try await store.localItems(permit: grant).first)
    #expect(listed.position?.page == 1)
    reader.lock()
    #expect(listed.position == nil && listed.name.isEmpty)
    await #expect(throws: ReadingError.stale) { try await store.localItems(permit: grant) }
    await #expect(throws: ReadingError.locked) { try await reader.reopenLocal(id, from: store, using: files) }
    await #expect(throws: ReadingError.restricted) {
        try await plain.reopenLocal(id, from: store, using: files)
    }
    #expect(try await ordinary.localItems(permit: plain.permit()).isEmpty)
    let again = try await peer.reopenLocal(id, from: store, using: LocalFiles())
    let same = again.revision == opened.revision
    #expect(same)
    peer.lock()
    let hidden = try !MarkerCheck(marker).detectsFiles(in: space.root)
    #expect(hidden)
}

@Test(.libraryFixture) @MainActor
func rememberedFileAuthenticatesLocalRecordsBeforeCleaningUpOrphans() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let reader = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await reader.unlock()
    let grant = try reader.permit()
    let files = await store.files
    try CatalogDatabase.transaction(files, .write, permit: grant) {
        try $0.put(Data("invalid".utf8), id: UUID(), kind: .local)
    }
    let orphan = files.path(UUID(), staged: false)
    try Data([1]).write(to: orphan)
    await #expect(throws: StorageFailure.corrupt) { try await store.recover(permit: grant) }
    #expect(FileManager.default.fileExists(atPath: orphan.path))
    await #expect(throws: StorageFailure.corrupt) { try await store.localItems(permit: grant) }
}
