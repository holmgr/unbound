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

    init(_ scope: Protection = .ordinary) async throws {
        file = directory.appending(component: "Coasts.pdf")
        root = directory.appending(component: "Library")
        store = LibraryStore(root: root, scope: scope)
        reader = ReaderWindow(
            session: WindowSession(scope: scope, authenticator: RemovalOwner()), store: store)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try ReferenceManual.pdf(.original).write(to: file)
        if scope == .protected { try await reader.session.unlock() }
        await reader.openFile(file).value
        await reader.remember()?.value
        let saved = reader.display.progress.document
        document = try #require(saved)
    }

    func finish() {
        reader.close()
        try? FileManager.default.removeItem(at: directory)
    }
}

@Test @MainActor
func readerRemovalNeedsTheCurrentConfirmationAndClosesOnlyTheChosenPDF() async throws {
    let f = try await RemovalFixture()
    defer { f.finish() }
    let reader = f.reader
    let removal = reader.removal
    #expect(reader.requestRemoval(UUID()) == nil)
    let first = try #require(reader.requestRemoval(f.document))
    #expect(removal.prompt?.name == f.file.lastPathComponent)
    #expect(reader.display.reading?.document == f.document && !removal.isRemoving)
    #expect(removal.confirm(UUID()) == nil)
    removal.cancel()
    #expect(removal.prompt == nil && reader.localItems.count == 1)
    let second = try #require(reader.requestRemoval(f.document))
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
    let token = try #require(reader.requestRemoval(f.document))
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
    let pending = reader.requestRemoval(f.document)
    let first = try #require(pending)
    reader.session.lock()
    let clear =
        reader.removal.prompt == nil && reader.removal.confirm(first) == nil
        && reader.requestRemoval(f.document) == nil
    #expect(clear)
    try await reader.session.unlock()
    await reader.loadRecentFiles()
    let next = reader.requestRemoval(f.document)
    let second = try #require(next)
    let oldRefused = reader.removal.confirm(first) == nil
    #expect(oldRefused)
    try await reader.session.forgetLocal(f.document, in: f.store)
    let gone = reader.removal.prompt == nil && reader.removal.confirm(second) == nil
    #expect(gone)
}
