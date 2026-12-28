import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func rememberedReplacementChangesOnlyTheConsentingReaderAndFutureOpens() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = source.root.appending(component: "Gauge.pdf")
    let original = ReferenceManual.pdf(.original)
    try original.write(to: file)
    let files = LocalFiles()
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let a = WindowSession(scope: .ordinary)
    let b = WindowSession(scope: .ordinary)
    let first = try await a.openFile(file, using: files)
    try await a.showPage(1, at: SourcePosition(page: 1, offset: 334))
    let document = try await a.rememberLocal(in: store, using: files)
    try await b.reopenLocal(document, from: store, using: files)
    let initial = try await store.localFile(document, permit: a.permit())
    let next = ReferenceManual.pdf(.inserted)
    try replaceFile(file, contents: next)
    let offer = try #require(try await a.replacement(using: files))
    let stale = try #require(try await b.replacement(using: files))
    #expect(try await store.localFile(document, permit: a.permit()).current == first.revision)
    #expect(try await a.acceptReplacement(offer, using: files) == .displayed(offer.id))
    let current = try await store.localFile(document, permit: a.permit())
    #expect(current.current == offer.id && current.revisions.count == 2)
    #expect(current.access != initial.access)
    #expect(current.revisions[first.revision] == initial.revisions[first.revision])
    #expect(current.history.windows[a.id]?.revision == offer.id)
    #expect(current.history.windows[b.id]?.revision == first.revision)
    #expect(try b.originalBytes(for: first.revision) == original)
    await #expect(throws: ReadingError.stale) { _ = try await b.acceptReplacement(stale, using: files) }
    #expect(try b.perform(.read).revision == first.revision)
    try await b.showPage(3)
    try await store.save(b.captureProgress(.focusedNavigation))
    let later = try #require(try await b.replacement(using: files))
    #expect(later.id == offer.id)
    let cold = LibraryStore(root: space.root, scope: .ordinary)
    let fresh = WindowSession(scope: .ordinary)
    let listed = try #require(try await cold.localItems(permit: fresh.permit()).first)
    #expect(listed.revision == offer.id && listed.position?.page == 3)
    let resumed = try await fresh.reopenLocal(document, from: cold, using: LocalFiles())
    #expect(resumed.document == document && resumed.revision == offer.id)
    #expect(resumed.anchor == SourcePosition(page: 2, offset: 334))
    #expect(try fresh.originalBytes(for: resumed.revision) == next)
    #expect(
        try await b.acceptReplacement(later, using: files, resolution: .beginning) == .displayed(offer.id))
    #expect(try b.perform(.read).anchor.page == 0)
    #expect(try a.perform(.read).anchor == SourcePosition(page: 2, offset: 334))
    #expect(try await store.localFile(document, permit: a.permit()).revisions.count == 2)
    #expect(try Data(contentsOf: file) == next)
    #expect(space.files.allSatisfy { !["body", "partial"].contains($0.pathExtension) })
}

@Test(.libraryFixture) @MainActor
func rememberedReplacementRequiresMappingAndRejectsAnUnwritableLibrary() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let root = source.root.appending(component: "store")
    let aside = source.root.appending(component: "aside")
    let file = source.root.appending(component: "Guide.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: file)
    let store = LibraryStore(root: root, scope: .ordinary)
    let files = LocalFiles()
    let reader = WindowSession(scope: .ordinary)
    let start = try await reader.openFile(file, using: files)
    try await reader.showPage(1, at: SourcePosition(page: 1, offset: 334))
    let id = try await reader.rememberLocal(in: store, using: files)
    try replaceFile(file, contents: ReferenceManual.pdf(.duplicated))
    let offer = try #require(try await reader.replacement(using: files))
    let answer = try await reader.acceptReplacement(offer, using: files)
    guard case .needsChoice(.ambiguous(let matches)) = answer, let target = matches.last else {
        Issue.record("An ambiguous passage was accepted silently")
        return
    }
    #expect(try await store.localFile(id, permit: reader.permit()).current == start.revision)
    try FileManager.default.moveItem(at: root, to: aside)
    try Data([0]).write(to: root)
    await #expect(throws: StorageFailure.unavailable) {
        _ = try await reader.acceptReplacement(offer, using: files, resolution: .match(target))
    }
    #expect(try reader.perform(.read).revision == start.revision)
    try FileManager.default.removeItem(at: root)
    try FileManager.default.moveItem(at: aside, to: root)
    try await reader.acceptReplacement(offer, using: files, resolution: .match(target))
    let resumed = WindowSession(scope: .ordinary)
    let cold = try await resumed.reopenLocal(id, from: store, using: files)
    #expect(cold.anchor == target && cold.revision == offer.id)
}

@Test(.libraryFixture) @MainActor
func rememberedReplacementProtectsTheNewBookmarkAndRejectsLateAcceptance() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let marker = UUID()
    let file = source.root.appending(component: marker.uuidString + ".pdf")
    try ReferenceManual.pdf(.original, sentinel: marker).write(to: file)
    let files = LocalFiles()
    let store = LibraryStore(root: space.root, scope: .protected)
    let reader = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await reader.unlock()
    try await reader.openFile(file, using: files)
    let document = try await reader.rememberLocal(in: store, using: files)
    try replaceFile(file, contents: ReferenceManual.pdf(.inserted, sentinel: marker))
    let stale = try #require(try await reader.replacement(using: files))
    try await reader.acceptReplacement(stale, using: files, resolution: .beginning)
    reader.lock()
    await #expect(throws: ReadingError.locked) { _ = try await reader.acceptReplacement(stale, using: files) }
    try await reader.unlock()
    let resumed = try await reader.reopenLocal(document, from: store, using: files)
    let recognized = resumed.revision == stale.id
    #expect(recognized)
    reader.lock()
    let hidden = try !MarkerCheck(marker).detectsFiles(in: space.root)
    #expect(hidden)
}

@Test(.libraryFixture, arguments: [StorageCheckpoint.willCommitActivation, .committedActivation])
@MainActor
func rememberedReplacementHonorsCancellationAtTheTransactionBoundary(_ stop: StorageCheckpoint) async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = source.root.appending(component: "Guide.pdf")
    let original = ReferenceManual.pdf(.original)
    try original.write(to: file)
    let dates = TestDates()
    let store = LibraryStore(
        root: space.root, scope: .ordinary, now: { dates.now },
        checkpoint: { phase in
            if phase == stop { withUnsafeCurrentTask { $0?.cancel() } }
        })
    let files = LocalFiles()
    let reader = WindowSession(scope: .ordinary)
    let start = try await reader.openFile(file, using: files)
    try await reader.showPage(1, at: SourcePosition(page: 1, offset: 334))
    let id = try await reader.rememberLocal(in: store, using: files)
    let access = try await store.localFile(id, permit: reader.permit()).access
    let changed = ReferenceManual.pdf(.inserted)
    try replaceFile(file, contents: changed)
    let offer = try #require(try await reader.replacement(using: files))
    let work = Task { @MainActor in
        let result = try await reader.acceptReplacement(offer, using: files)
        #expect(Task.isCancelled)
        return result
    }
    let early = stop == .willCommitActivation
    if early {
        await #expect(throws: CancellationError.self) { _ = try await work.value }
    } else {
        #expect(try await work.value == .displayed(offer.id))
    }
    let expected = early ? start.revision : offer.id
    let page = early ? 1 : 2
    let fresh = LibraryStore(root: space.root, scope: .ordinary)
    let saved = try await fresh.localFile(id, permit: reader.permit())
    #expect((saved.access == access) == early)
    #expect(saved.current == expected && saved.history.windows[reader.id]?.revision == expected)
    #expect(saved.history.focused[expected]?.passage.position.page == page)
    #expect(try reader.perform(.read).revision == expected)
    #expect(try reader.originalBytes(for: expected) == (early ? original : changed))
    #expect(try Data(contentsOf: file) == changed)
}
