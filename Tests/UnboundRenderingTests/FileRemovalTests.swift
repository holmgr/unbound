import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@MainActor private final class RemovalOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@MainActor private final class RemovalFixture {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let reader: ReaderWindow
    let store: LibraryStore
    let root: URL
    let file: URL
    let document: UUID
    let owner = RemovalOwner()

    init(_ scope: Protection = .ordinary) async throws {
        file = directory.appending(component: "Coasts.pdf")
        root = directory.appending(component: "Library")
        store = LibraryStore(root: root, scope: scope)
        reader = ReaderWindow(
            session: WindowSession(scope: scope, authenticator: owner), store: store)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try ReferenceManual.pdf(.original).write(to: file)
        if scope == .protected { try await reader.session.unlock() }
        await reader.openFile(file).value
        await reader.remember()?.value
        let saved = reader.display.progress.document
        document = try #require(saved)
    }

    func ask() async throws -> UUID {
        let task = try #require(reader.requestRemoval(document))
        await task.value
        try #require(reader.removal.state == .ready)
        return try #require(reader.removal.prompt?.id)
    }

    func finish() {
        reader.close()
        try? FileManager.default.removeItem(at: directory)
    }
}

@Test(arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func readerRemovalRequiresFreshConsentAfterPendingOriginalInput(scope: Protection, selecting: Bool)
    async throws
{
    let f = try await RemovalFixture(scope)
    defer { f.finish() }
    let peer = ReaderWindow(session: WindowSession(scope: scope, authenticator: f.owner), store: f.store)
    defer { peer.close() }
    if scope == .protected { try await peer.session.unlock() }
    await peer.reopenLocal(f.document).value
    peer.checkFocus { true }
    try await peer.display.go(to: 2, mode: .original)
    try #require(await peer.display.progress.flush() == .saved)
    let diagram = try #require(peer.display.focus)
    let text = try #require(try await peer.session.find("station log")).position
    try #require(diagram.position.page == 2 && text.page == 3 && text.offset > 0)
    let token = try await f.ask()
    let removal = f.reader.removal
    let gate = ExtractionGate()
    defer { gate.release() }
    gate.close()
    let decision: Task<Void, Never>
    let chosen = selecting ? text : SourcePosition(page: 3, offset: 0)
    if selecting {
        // A click can queue confirmation just before the peer's selection.
        // The reservation itself still has to recheck the peer.
        decision = try #require(removal.confirm(token))
        try peer.display.selectInOriginal(chosen, from: diagram) { _ in }
    } else {
        peer.display.observeOriginalPage(chosen, from: diagram) { Issue.record("Page turn failed") }
        decision = try #require(removal.confirm(token))
    }
    try #require(peer.display.hasPendingOriginalPosition && peer.display.progress.status == .saved)
    await decision.value
    #expect(removal.state == .unsaved && removal.confirm(token) == nil)
    #expect(peer.display.reading?.anchor == diagram.position && peer.display.hasPendingOriginalPosition)
    let before = try await f.store.localItems(permit: peer.session.permit())
    try #require(before.first?.position?.page == 3)
    removal.cancel()
    gate.release()
    await peer.display.waitForOriginalPosition()
    try #require(await peer.finishWrites())
    #expect(peer.display.reading?.anchor == chosen)
    let after = try await f.store.localItems(permit: peer.session.permit())
    #expect(after.first?.position?.page == 4)
    let fresh = try await f.ask()
    #expect(fresh != token && removal.confirm(token) == nil)
    await removal.confirm(fresh)?.value
    #expect(removal.prompt == nil && peer.display.reading == nil && !peer.hasPendingWrites)
    peer.display.observeOriginalPage(chosen, from: diagram) { Issue.record("Stale callback") }
    #expect(!peer.display.hasPendingOriginalPosition && !peer.hasPendingWrites)
    #expect(try await f.store.localItems(permit: peer.session.permit()).isEmpty)
    #expect(try Data(contentsOf: f.file) == ReferenceManual.pdf(.original))
}

@Test(arguments: [Protection.ordinary, .protected]) @MainActor
func readerRemovalIgnoresACancelledOrRevokedOriginalTurn(scope: Protection) async throws {
    let f = try await RemovalFixture(scope)
    defer { f.finish() }
    let reviewer = WindowSession(scope: scope, authenticator: f.owner)
    defer { reviewer.close() }
    if scope == .protected { try await reviewer.unlock() }
    let reader = f.reader
    try await reader.display.go(to: 2, mode: .original)
    try #require(await reader.display.progress.flush() == .saved)
    let diagram = try #require(reader.display.focus)
    let review = try await reviewer.reviewLocalRemoval(f.document, in: f.store)
    let gate = ExtractionGate()
    defer { gate.release() }
    gate.close()
    reader.display.observeOriginalPage(SourcePosition(page: 3, offset: 0), from: diagram) {
        Issue.record("Cancelled page turn failed")
    }
    try #require(reader.display.hasPendingOriginalPosition)
    if scope == .protected {
        reader.session.lock()
    } else {
        reader.display.observeOriginalPage(diagram.position, from: diagram) { Issue.record("Return failed") }
    }
    try #require(!reader.display.hasPendingOriginalPosition)
    try await reviewer.confirmRemoval(review)
    gate.release()
    #expect(!reader.hasPendingWrites && reader.display.reading == nil)
    #expect(try await f.store.localItems(permit: reviewer.permit()).isEmpty)
}

@Test(arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func readerRemovalPreservesAnotherWindowsRetryableEdit(scope: Protection, bookmark: Bool) async throws {
    let f = try await RemovalFixture(scope)
    defer { f.finish() }
    let peer = ReaderWindow(
        session: WindowSession(scope: scope, authenticator: f.owner), store: f.store)
    defer { peer.close() }
    if scope == .protected { try await peer.session.unlock() }
    await peer.reopenLocal(f.document).value
    let token = try await f.ask()
    let moved = f.directory.appending(component: "Aside")
    try FileManager.default.moveItem(at: f.root, to: moved)
    try Data([1]).write(to: f.root)
    if bookmark {
        await peer.addBookmark()?.value
        try #require(peer.bookmarks.state == .failed(.save))
    } else {
        try await peer.display.go(to: 1)
        try #require(await peer.display.progress.flush() == .failed)
    }
    try #require(peer.hasPendingWrites)
    try FileManager.default.removeItem(at: f.root)
    try FileManager.default.moveItem(at: moved, to: f.root)
    let removal = f.reader.removal
    await removal.confirm(token)?.value
    #expect(removal.state == .unsaved && removal.failed && removal.confirm(token) == nil)
    #expect(peer.hasPendingWrites && peer.display.reading?.document == f.document)
    try #require(try await f.store.localItems(permit: peer.session.permit()).count == 1)
    removal.cancel()
    peer.retryWrite()
    #expect(await peer.finishWrites())
    #expect(!peer.hasPendingWrites)
    if bookmark {
        #expect(try await peer.session.bookmarks(in: f.store).count == 1)
    } else {
        #expect(peer.display.progress.status == .saved && peer.display.reading?.anchor.page == 1)
    }
    let fresh = try await f.ask()
    #expect(fresh != token && removal.confirm(token) == nil)
    await removal.confirm(fresh)?.value
    #expect(removal.prompt == nil && peer.display.reading == nil)
    #expect(try await f.store.localItems(permit: f.reader.session.permit()).isEmpty)
    #expect(try Data(contentsOf: f.file) == ReferenceManual.pdf(.original))
}

@Test(arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func readerRemovalRejectsChangesMadeWhileTheQuestionIsOpen(scope: Protection, relink: Bool) async throws {
    let f = try await RemovalFixture(scope)
    defer { f.finish() }
    let peer = WindowSession(scope: scope, authenticator: f.owner)
    defer { peer.close() }
    if scope == .protected { try await peer.unlock() }
    let other = LibraryStore(root: f.root, scope: scope)
    let files = LocalFiles()
    try await peer.reopenLocal(f.document, from: other, using: files)
    let token = try await f.ask()
    let replacement = f.directory.appending(component: "Headlands.pdf")
    let bytes = ReferenceManual.pdf(.original)
    if relink {
        try bytes.write(to: replacement)
        try await peer.relinkLocal(f.document, to: replacement, in: other, using: files)
    } else {
        try await peer.addBookmark(in: other)
    }
    let removal = f.reader.removal
    await removal.confirm(token)?.value
    let rows = try await other.localItems(permit: peer.permit())
    #expect(rows.count == 1)
    #expect(rows.first?.name == (relink ? replacement : f.file).lastPathComponent)
    #expect(try await peer.bookmarks(in: other).count == (relink ? 0 : 1))
    #expect(removal.state == .changed && removal.confirm(token) == nil)
    #expect(f.reader.rememberedDocument == f.document)
    removal.cancel()
    await f.reader.loadRecentFiles()
    let renewed = try await f.ask()
    #expect(renewed != token && removal.confirm(token) == nil)
    #expect(removal.prompt?.name == (relink ? replacement : f.file).lastPathComponent)
    await removal.confirm(renewed)?.value
    #expect(try await other.localItems(permit: peer.permit()).isEmpty)
    #expect(try Data(contentsOf: f.file) == bytes)
    if relink { #expect(try Data(contentsOf: replacement) == bytes) }
}

@Test @MainActor
func readerRemovalCannotConfirmAnUnfinishedOrUnavailableReview() async throws {
    let f = try await RemovalFixture()
    defer { f.finish() }
    let removal = f.reader.removal
    let task = try #require(f.reader.requestRemoval(f.document))
    let old = try #require(removal.prompt?.id)
    #expect(removal.state == .checking && removal.confirm(old) == nil)
    removal.cancel()
    await task.value
    #expect(removal.prompt == nil && removal.state == nil)
    let moved = f.directory.appending(component: "Aside")
    try FileManager.default.moveItem(at: f.root, to: moved)
    try Data([1]).write(to: f.root)
    await f.reader.requestRemoval(f.document)?.value
    let unavailable = try #require(removal.prompt?.id)
    #expect(removal.state == .unavailable && removal.prompt?.name == nil)
    #expect(removal.confirm(unavailable) == nil)
    try FileManager.default.removeItem(at: f.root)
    try FileManager.default.moveItem(at: moved, to: f.root)
    removal.cancel()
    let renewed = try await f.ask()
    #expect(renewed != unavailable && removal.confirm(unavailable) == nil && removal.confirm(old) == nil)
    #expect(try await f.store.localItems(permit: f.reader.session.permit()).count == 1)
}

@Test @MainActor
func readerRemovalNeedsTheCurrentConfirmationAndClosesOnlyTheChosenPDF() async throws {
    let f = try await RemovalFixture()
    defer { f.finish() }
    let reader = f.reader
    let removal = reader.removal
    #expect(reader.requestRemoval(UUID()) == nil)
    let first = try await f.ask()
    #expect(removal.prompt?.name == f.file.lastPathComponent)
    #expect(reader.display.reading?.document == f.document && !removal.isRemoving)
    #expect(removal.confirm(UUID()) == nil)
    removal.cancel()
    #expect(removal.prompt == nil && reader.localItems.count == 1)
    let second = try await f.ask()
    #expect(first != second && removal.confirm(first) == nil)
    let task = try #require(removal.confirm(second))
    #expect(removal.isRemoving && reader.hasPendingWrites)
    #expect(removal.confirm(second) == nil)
    #expect(await reader.finishWrites())
    await task.value
    #expect(!reader.hasPendingWrites && !removal.failed && removal.prompt == nil)
    #expect(reader.localItems.isEmpty && reader.display.reading == nil)
    #expect(try Data(contentsOf: f.file) == ReferenceManual.pdf(.original))
    await reader.openFile(f.file).value
    #expect(reader.canRemember && reader.display.reading?.document != f.document)
}

@Test @MainActor
func readerRemovalFailureKeepsThePageUntilAnExplicitRetry() async throws {
    let f = try await RemovalFixture()
    defer { f.finish() }
    let moved = f.directory.appending(component: "Aside")
    let reader = f.reader
    let token = try await f.ask()
    try FileManager.default.moveItem(at: f.root, to: moved)
    try Data([1]).write(to: f.root)
    await reader.removal.confirm(token)?.value
    #expect(reader.removal.failed && !reader.removal.isRemoving && reader.removal.prompt?.id == token)
    #expect(reader.display.reading?.document == f.document && reader.localItems.count == 1)
    try FileManager.default.removeItem(at: f.root)
    try FileManager.default.moveItem(at: moved, to: f.root)
    await reader.removal.confirm(token)?.value
    #expect(!reader.removal.failed && reader.display.reading == nil && reader.localItems.isEmpty)
}

@Test @MainActor
func readerRemovalPrivateLockAndPeerRemovalDiscardPendingConfirmation() async throws {
    let f = try await RemovalFixture(.protected)
    defer { f.finish() }
    let reader = f.reader
    let first = try await f.ask()
    reader.session.lock()
    let clear =
        reader.removal.prompt == nil && reader.removal.confirm(first) == nil
        && reader.requestRemoval(f.document) == nil
    #expect(clear)
    try await reader.session.unlock()
    await reader.loadRecentFiles()
    let second = try await f.ask()
    let oldRefused = reader.removal.confirm(first) == nil
    #expect(oldRefused)
    try await reader.session.confirmRemoval(reader.session.reviewLocalRemoval(f.document, in: f.store))
    let gone = reader.removal.prompt == nil && reader.removal.confirm(second) == nil
    #expect(gone)
}
