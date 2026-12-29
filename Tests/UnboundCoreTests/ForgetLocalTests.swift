import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func forgetLocalRemovesOnlyMatchingStateAndDeclinesLateProgressAfterRestart() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let marker = UUID()
    let file = source.root.appending(component: marker.uuidString + ".pdf")
    let other = source.root.appending(component: "Other.pdf")
    let bytes = ReferenceManual.pdf(.original, sentinel: marker)
    try bytes.write(to: file)
    try ReferenceManual.pdf(.deleted).write(to: other)
    let files = LocalFiles()
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let open = WindowSession(scope: .ordinary)
    let peer = WindowSession(scope: .ordinary)
    let unrelated = WindowSession(scope: .ordinary)
    let grant = try open.permit()
    try await open.openFile(file, using: files)
    let document = try await open.rememberLocal(in: store, using: files)
    try await peer.reopenLocal(document, from: store, using: files)
    try await unrelated.openFile(other, using: files)
    let kept = try await unrelated.rememberLocal(in: store, using: files)
    let late = try peer.captureProgress(.restoreWindow)
    try await store.markPending(late)
    try await store.markPending(unrelated.captureProgress(.restoreWindow))
    #expect(try await store.recover(permit: grant).interrupted == 2)
    #expect(try MarkerCheck(marker).detectsFiles(in: space.root))
    let question = try await open.reviewLocalRemoval(document, in: store)
    await #expect(throws: ReadingError.stale) { try await peer.confirmRemoval(question) }
    try await open.confirmRemoval(question)
    let cold = LibraryStore(root: space.root, scope: .ordinary)
    #expect(try await cold.localItems(permit: grant).map(\.id) == [kept])
    #expect(try await open.destination(in: cold) == nil)
    #expect(try await peer.destination(in: cold) == nil)
    #expect(try await unrelated.destination(in: cold) == .local(kept))
    await #expect(throws: StorageFailure.notFound) { try await cold.save(late) }
    #expect(try await cold.recover(permit: grant).interrupted == 1)
    #expect(try !MarkerCheck(marker).detectsFiles(in: space.root))
    #expect(try Data(contentsOf: file) == bytes)
    await #expect(throws: StorageFailure.notFound) {
        _ = try await open.reviewLocalRemoval(document, in: cold)
    }
}

@Test(.libraryFixture) @MainActor
func forgetLocalRejectsRevocationAndTheOtherLibraryWithoutDisclosingAName() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let marker = UUID()
    let file = source.root.appending(component: marker.uuidString + ".pdf")
    try ReferenceManual.pdf(.original, sentinel: marker).write(to: file)
    let files = LocalFiles()
    let store = LibraryStore(root: space.root, scope: .protected)
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    let ordinary = WindowSession(scope: .ordinary)
    try await owner.unlock()
    try await owner.openFile(file, using: files)
    let document = try await owner.rememberLocal(in: store, using: files)
    let review = try await owner.reviewLocalRemoval(document, in: store)
    await #expect(throws: ReadingError.restricted) {
        _ = try await ordinary.reviewLocalRemoval(document, in: store)
    }
    owner.lock()
    #expect(review.name == nil)
    try await owner.unlock()
    await #expect(throws: ReadingError.stale) { try await owner.confirmRemoval(review) }
    let current = try owner.permit()
    let intact = try await store.localItems(permit: current).count == 1
    #expect(intact)
    try await owner.confirmRemoval(owner.reviewLocalRemoval(document, in: store))
    let empty = try await store.localItems(permit: current).isEmpty
    #expect(empty)
    owner.lock()
    let hidden = try !MarkerCheck(marker).detectsFiles(in: space.root)
    #expect(hidden)
}

@Test(.libraryFixture) @MainActor
func forgetLocalRequiresNewReviewWhenALockedWindowLeavesAnInterruption() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root.appending(component: "Library"), scope: .protected)
    let file = space.root.appending(component: "Tables.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let credentials = StorageOwner()
    let owner = WindowSession(scope: .protected, authenticator: credentials)
    let peer = WindowSession(scope: .protected, authenticator: credentials)
    try await owner.unlock()
    try await peer.unlock()
    defer {
        owner.close()
        peer.close()
    }
    let files = LocalFiles()
    try await owner.openFile(file, using: files)
    let document = try await owner.rememberLocal(in: store, using: files)
    try await peer.reopenLocal(document, from: store, using: files)
    let progress = WindowProgress(session: peer)
    try progress.begin(in: store)
    let question = try await owner.reviewLocalRemoval(document, in: store)
    try await peer.showPage(2)
    progress.note(.focusedNavigation)
    peer.lock()
    #expect(store.hasPendingWarnings)
    await #expect(throws: ReadingError.stale) { try await owner.confirmRemoval(question) }
    #expect(try await store.localItems(permit: owner.permit()).count == 1)
    #expect(try await store.recover(permit: owner.permit()).interrupted == 1)
    let reviewed = try await owner.reviewLocalRemoval(document, in: store)
    let unrelated = try store.identity.warning(for: UUID(), permit: owner.permit())
    store.changes.warnings.enqueue(unrelated, in: store)
    try await owner.confirmRemoval(reviewed)
    #expect(try await store.localItems(permit: owner.permit()).isEmpty)
    #expect(try await store.recover(permit: owner.permit()).interrupted == 1)
}

@Test(.libraryFixture) @MainActor
func forgetLocalRollsBackWhenADestinationOrRecoveryRecordIsCorrupt() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let file = source.root.appending(component: "Tables.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let owner = WindowSession(scope: .ordinary)
    let files = LocalFiles()
    try await owner.openFile(file, using: files)
    let document = try await owner.rememberLocal(in: store, using: files)
    let grant = try owner.permit()
    for kind in [CatalogKind.window, .recovery] {
        let removal = try await owner.reviewLocalRemoval(document, in: store)
        let id = UUID()
        let managed = ManagedFiles(root: space.root, scope: .ordinary)
        try CatalogDatabase.transaction(managed, .write, permit: grant) {
            try $0.put(Data([1]), id: id, kind: kind)
        }
        await #expect(throws: StorageFailure.corrupt) { try await owner.confirmRemoval(removal) }
        #expect(try await owner.destination(in: store) == .local(document))
        #expect(try await store.localItems(permit: grant).count == 1)
        try CatalogDatabase.transaction(managed, .write, permit: grant) { try $0.remove(id, kind: kind) }
    }
}
