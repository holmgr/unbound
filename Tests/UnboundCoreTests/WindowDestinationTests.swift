import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func windowDestinationOrdersUnsynchronizedCommitsAcrossDifferentDocuments() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let one = source.root.appending(component: "One.pdf")
    let two = source.root.appending(component: "Two.pdf")
    try ReferenceManual.pdf(.original).write(to: one)
    try ReferenceManual.pdf(.inserted).write(to: two)
    let a = WindowSession(scope: .ordinary)
    let b = WindowSession(scope: .ordinary)
    let files = LocalFiles()
    #expect(try await a.destination(in: store) == nil)
    try await a.openFile(one, using: files)
    #expect(try await a.destination(in: store) == nil)
    let first = try await a.rememberLocal(in: store, using: files)
    #expect(try await a.destination(in: store) == .local(first))
    try await a.showPage(2)
    let delayed = try a.captureProgress(.focusedNavigation)
    try await a.openFile(two, using: files)
    let second = try await a.rememberLocal(in: store, using: files)
    try await b.reopenLocal(first, from: store, using: files)
    try await b.showPage(1)
    try await store.save(b.captureProgress(.restoreWindow))
    try await store.save(delayed)
    #expect(try await a.destination(in: store) == .local(second))
    #expect(try await b.destination(in: store) == .local(first))
    a.close()
    b.close()
    let cold = LibraryStore(root: space.root, scope: .ordinary)
    let resumedA = WindowSession(scope: .ordinary, id: a.id)
    let resumedB = WindowSession(scope: .ordinary, id: b.id)
    #expect(try await resumedA.destination(in: cold) == .local(second))
    #expect(try await resumedB.destination(in: cold) == .local(first))
    let unrelated = WindowSession(scope: .ordinary)
    #expect(try await unrelated.destination(in: cold) == nil)
    let saved = try await resumedB.reopenLocal(first, from: cold, using: files, restoring: true)
    #expect(saved.anchor.page == 1)
    let preferred = try await unrelated.reopenLocal(first, from: cold, using: files)
    #expect(preferred.anchor.page == 2)
}

@Test(.libraryFixture) @MainActor
func windowDestinationRequiresItsProtectedSessionAndSurvivesOnlyCommittedEdits() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let identity = StorageOwner()
    let reader = WindowSession(scope: .protected, authenticator: identity)
    try await reader.unlock()
    let marker = UUID()
    let link = try await store.saveTestManual(
        .original, response: dates.response("max-age=300"), permit: reader.permit(), sentinel: marker
    ).item
    try await reader.openSaved(link.id, from: store)
    try await reader.showPage(2)
    try await store.markPending(reader.captureProgress(.restoreWindow))
    let empty = try await reader.destination(in: store) == nil
    #expect(empty)
    try await store.save(reader.captureProgress(.restoreWindow))
    reader.lock()
    await #expect(throws: ReadingError.locked) { _ = try await reader.destination(in: store) }
    let plain = WindowSession(scope: .ordinary, id: reader.id)
    await #expect(throws: ReadingError.restricted) { _ = try await plain.destination(in: store) }
    let other = WindowSession(scope: .protected, authenticator: identity)
    try await other.unlock()
    let isolated = try await other.destination(in: store) == nil
    #expect(isolated)
    let resumed = WindowSession(scope: .protected, id: reader.id, authenticator: identity)
    try await resumed.unlock()
    let restored = try await resumed.destination(in: store) == .linked(link.id)
    #expect(restored)
    resumed.close()
    await #expect(throws: ReadingError.closed) { _ = try await resumed.destination(in: store) }
    let hidden = try !MarkerCheck(marker).detectsFiles(in: space.root)
    #expect(hidden)
}

@Test(.libraryFixture) @MainActor
func windowDestinationRejectsDamagedRecordsBeforeOrphanCleanup() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let session = WindowSession(scope: .ordinary)
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let files = await store.files
    let grant = try session.permit()
    try CatalogDatabase.transaction(files, .write, permit: grant) {
        try $0.put(Data([1, 2]), id: session.id, kind: .window)
    }
    let orphan = files.path(UUID(), staged: false)
    try Data([1]).write(to: orphan)
    await #expect(throws: StorageFailure.corrupt) { try await session.destination(in: store) }
    await #expect(throws: StorageFailure.corrupt) { try await store.recover(permit: grant) }
    #expect(FileManager.default.fileExists(atPath: orphan.path))
}
