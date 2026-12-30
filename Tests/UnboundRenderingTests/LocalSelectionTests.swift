import CryptoKit
import Foundation
import Testing
import UnboundFixtures
import UnboundRendering
import os

@testable import UnboundCore

@MainActor private final class SelectionOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

private enum FileRow: Sendable { case library, continueReading, recent }

@MainActor private struct SelectionFixture {
    let owner = SelectionOwner()
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let file: URL
    let files = LocalFiles()
    let store: LibraryStore
    let peer: WindowSession
    let reader: ReaderWindow
    let document: UUID
    var cold: LibraryStore { LibraryStore(root: store.root, scope: store.scope) }

    init(_ scope: Protection, checkpoint: @escaping @Sendable (StorageCheckpoint) -> Void = { _ in })
        async throws
    {
        store = LibraryStore(
            root: directory.appending(component: "Library"), scope: scope, now: { Date() },
            checkpoint: checkpoint)
        peer = WindowSession(scope: scope, authenticator: owner)
        if scope == .protected { try await peer.unlock() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        file = directory.appending(component: "Guide.pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        try await peer.openFile(file, using: files)
        document = try await peer.rememberLocal(in: store, using: files)
        reader = ReaderWindow(session: WindowSession(scope: scope, authenticator: owner), store: store)
        reader.checkFocus { true }
        if scope == .protected { try await reader.session.unlock() }
        await reader.loadRecentFiles()
    }

    func close() {
        peer.close()
        reader.close()
        try? FileManager.default.removeItem(at: directory)
    }

    func select(_ row: FileRow) throws -> Task<Void, Never> {
        switch row {
        case .library:
            reader.showLibrary()
            let token = try #require(reader.libraryID)
            let entry = try #require(reader.library.results.first { $0.id == document })
            return try #require(reader.openDocument(entry, from: token))
        case .continueReading:
            let entry = try #require(reader.library.recents.first { $0.id == document })
            return try #require(reader.openDocument(entry))
        case .recent:
            let entry = try #require(reader.menuRecents.first { $0.id == document })
            return try #require(reader.openRecent(entry))
        }
    }

    func selectUpdatedRow(_ row: FileRow) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !reader.localItems.contains(where: { $0.id == document && $0.lifetime.isCurrent }) {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        try await select(row).value
        #expect(reader.rememberedDocument == document && reader.problem == nil && reader.changes.isMonitoring)
        #expect(reader.session.installedFileGeneration == peer.installedFileGeneration)
    }
}

@Test(
    .readerFixture,
    arguments: [
        (Protection.ordinary, FileRow.library), (.protected, .library),
        (.ordinary, .continueReading), (.protected, .continueReading), (.ordinary, .recent),
    ])
@MainActor private func selectingAFileRequiresAFreshChoiceAfterPeerAcceptance(scope: Protection, row: FileRow)
    async throws
{
    let waiting = OSAllocatedUnfairLock(initialState: false)
    let resume = DispatchSemaphore(value: 0)
    let fixture = try await SelectionFixture(scope) { step in
        guard step == .willCommitActivation else { return }
        waiting.withLock { $0 = true }
        #expect(resume.wait(timeout: .now() + 6) == .success)
    }
    defer { fixture.close() }
    let reader = fixture.reader
    if row != .continueReading {
        await reader.reopenLocal(fixture.document).value
        try await reader.display.go(to: 2, mode: .original)
        try #require(await reader.finishWrites())
    }
    let before = reader.display.reading
    try ReferenceManual.pdf(.inserted).write(to: fixture.file)
    let offer = try #require(try await fixture.peer.replacement(using: fixture.files))
    let peer = Task {
        try await fixture.peer.acceptReplacement(offer, using: fixture.files, resolution: .beginning)
    }
    let selection: Task<Void, Never>
    do {
        // The row is still current at input. The first lookup will see the peer's commit.
        defer { resume.signal() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !waiting.withLock({ $0 }) {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        selection = try fixture.select(row)
    }
    _ = try await peer.value
    await selection.value
    let saved = try await fixture.cold.localFile(fixture.document, permit: fixture.peer.permit())
    try #require(saved.current == offer.id)
    let window = saved.history.windows[reader.session.id]
    #expect(window?.revision == before?.revision && window?.passage.position == before?.anchor)
    #expect(
        reader.display.reading?.revision == before?.revision
            && reader.display.reading?.anchor == before?.anchor)
    try #require(reader.problem == .savedAccessChanged && !reader.canRetry && reader.relinkTarget == nil)

    try await fixture.selectUpdatedRow(row)
    #expect(reader.display.reading?.revision == offer.id)
}

@Test(
    .readerFixture,
    arguments: [(Protection.ordinary, FileRow.library), (.protected, .library), (.ordinary, .recent)])
@MainActor private func retryingAFileRowSavesTheOutgoingPageWithoutFollowingAPeerMove(
    scope: Protection, row: FileRow
) async throws {
    let fixture = try await SelectionFixture(scope)
    defer { fixture.close() }
    let reader = fixture.reader
    let other = fixture.directory.appending(component: "Other.pdf")
    try ReferenceManual.pdf(.deleted).write(to: other)
    await reader.openFile(other).value
    try await #require(reader.remember()).value
    let outgoing = try #require(reader.rememberedDocument)
    try await fixture.store.suspendSelectionWrites(true)
    try await reader.display.go(to: 2, mode: .original)
    try #require(await reader.display.progress.flush() == .failed)
    try await fixture.store.suspendSelectionWrites(false)
    try await fixture.select(row).value
    try #require(reader.problem == .progress && reader.canRetry && reader.hasPendingWrites)

    let copy = fixture.directory.appending(component: "Moved.pdf")
    try FileManager.default.copyItem(at: fixture.file, to: copy)
    try await fixture.peer.relinkLocal(fixture.document, to: copy, in: fixture.store, using: fixture.files)
    try await #require(reader.retry()).value
    try #require(await reader.finishWrites())
    let cold = fixture.cold
    let saved = try await cold.localFile(outgoing, permit: reader.session.permit())
    #expect(saved.history.windows[reader.session.id]?.passage.position.page == 2)
    #expect(try await reader.session.destination(in: cold) == .local(outgoing))
    #expect(reader.rememberedDocument == outgoing && reader.display.reading?.anchor.page == 2)
    try #require(reader.problem == .savedAccessChanged && !reader.canRetry && reader.relinkTarget == nil)

    try await fixture.selectUpdatedRow(row)
}

// Keep each swap on the store actor so a pending listing cannot recreate the directory.
extension LibraryStore {
    fileprivate func suspendSelectionWrites(_ blocked: Bool) throws {
        let aside = root.deletingLastPathComponent().appending(component: "Aside")
        if blocked {
            try FileManager.default.moveItem(at: root, to: aside)
            try Data([1]).write(to: root)
        } else {
            try FileManager.default.removeItem(at: root)
            try FileManager.default.moveItem(at: aside, to: root)
        }
    }
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false])
@MainActor private func retryingTheInitialLookupRestoresOnlyTheFailedWindow(
    scope: Protection, superseded: Bool
) async throws {
    let fixture = try await SelectionFixture(scope)
    defer { fixture.close() }
    let prior = fixture.reader
    try await fixture.select(.library).value
    let window = prior.session.id
    prior.checkFocus { false }
    try await prior.display.go(to: 2, mode: .original)
    try #require(await prior.finishWrites())
    let reading = try #require(prior.display.reading)
    prior.close()

    let store = fixture.cold
    try await store.suspendSelectionWrites(true)
    let session = WindowSession(scope: scope, id: window, authenticator: fixture.owner)
    if scope == .protected { try await session.unlock() }
    let next = ReaderWindow(session: session, store: store)
    defer { next.close() }
    try await #require(next.restoreWindow(window)).value
    try #require(next.problem == .unavailable && next.display.reading == nil)
    await next.checkLibrary()
    try #require(next.recovery.state == .unavailable)
    let first = next.recoveryActions
    if !superseded {
        try await #require(first.retry()).value
        try #require(next.problem == .unavailable && first.retry() == nil)
    }
    try await store.suspendSelectionWrites(false)
    await next.checkLibrary()
    try #require(next.recovery.state == .clear)
    let row = try #require(next.localItems.first { $0.id == reading.document })
    try #require(row.position?.page == 1 && reading.anchor.page == 2)
    if superseded {
        if scope == .protected {
            session.lock()
            try await session.unlock()
            #expect(next.problem == nil && next.display.reading == nil)
        } else {
            await next.openFile(fixture.file).value
            #expect(next.display.reading?.anchor.page == 0)
        }
        #expect(!next.canRetry && first.retry() == nil)
        return
    }
    let recovery = next.recoveryActions
    try #require(next.canRetry)
    try await #require(recovery.retry()).value
    let restored = try #require(next.display.reading)
    #expect(restored.anchor == reading.anchor && restored.mode == .original)
    #expect(restored.revision == reading.revision && next.problem == nil)
    #expect(!next.canRetry && recovery.retry() == nil)
}
