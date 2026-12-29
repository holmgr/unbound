import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures
import os

@testable import UnboundRendering

@MainActor
private final class FileOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@Test @MainActor
func readerRetentionIsOptInAndRestoresWithoutOverridingTheRememberedStyle() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Gauge.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: file)
    let root = directory.appending(component: "library")
    let store = LibraryStore(root: root, scope: .ordinary)
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    await reader.openFile(file).value
    #expect(reader.display.progress.status == .inactive)
    #expect(reader.localItems.isEmpty)
    let before = try #require(reader.display.reading?.document)
    try await reader.display.go(to: 1)
    await reader.remember()?.value
    #expect(reader.display.progress.status == .saved)
    #expect(reader.display.progress.document == before)
    #expect(reader.localItems.map(\.id) == [before])
    #expect(reader.remember() == nil)
    reader.display.isFocused = { true }
    var style = ReaderStyle()
    style.pointSize = 23
    style.palette = .paper
    try reader.setStyle(style)
    try await reader.display.go(to: 2, mode: .original)
    #expect(await reader.display.progress.flush() == .saved)
    reader.close()

    let suite = "com.holmgr.Unbound.Test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(try JSONEncoder().encode(ReaderStyle()), forKey: "readerStyle")
    let cold = ReaderWindow(
        session: WindowSession(scope: .ordinary), defaults: defaults,
        store: LibraryStore(root: root, scope: .ordinary))
    try await cold.refreshFiles()
    #expect(cold.localItems.map(\.id) == [before])
    await cold.reopenLocal(before).value
    #expect(cold.display.reading?.anchor.page == 2 && cold.display.reading?.mode == .original)
    #expect(cold.display.reading?.style == style)
    #expect(cold.display.progress.status == .saved && cold.problem == nil)
    #expect(try Data(contentsOf: file) == bytes)
    cold.close()
}

@Test @MainActor
func readerRetentionClearsMetadataOnLockAndProtectsTheOpenPageOnGrantLoss() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: UUID().uuidString + ".pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let store = LibraryStore(root: directory.appending(component: "library"), scope: .protected)
    let session = WindowSession(scope: .protected, authenticator: FileOwner())
    let reader = ReaderWindow(session: session, store: store)
    try await session.unlock()
    await reader.openFile(file).value
    await reader.remember()?.value
    let document = try #require(reader.display.progress.document)
    let count = reader.localItems.count
    #expect(count == 1)
    session.lock()
    #expect(reader.localItems.isEmpty && reader.display.progress.status == .inactive)
    await #expect(throws: ReadingError.locked) { try await reader.refreshFiles() }
    await reader.reopenLocal(document).value
    #expect(reader.display.reading == nil && reader.problem == nil)
    try await session.unlock()
    try await reader.refreshFiles()
    await reader.reopenLocal(document).value
    let live = try #require(reader.display.reading?.revision)
    try FileManager.default.removeItem(at: file)
    await reader.reopenLocal(document).value
    #expect(reader.problem == .permission || reader.problem == .missing)
    let preserved = reader.display.reading?.revision == live
    #expect(preserved)
    session.lock()
    #expect(reader.localItems.isEmpty && !reader.canRetry && reader.problem == nil)
    reader.close()
}

@Test @MainActor
func readerRetentionNeverDiscardsAFailedPositionWriteOnAnotherOpen() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let one = directory.appending(component: "Gauge.pdf")
    let two = directory.appending(component: "Another.pdf")
    try ReferenceManual.pdf(.original).write(to: one)
    try ReferenceManual.pdf(.inserted).write(to: two)
    let root = directory.appending(component: "store")
    let aside = directory.appending(component: "aside")
    let store = LibraryStore(root: root, scope: .ordinary)
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    await reader.openFile(one).value
    await reader.remember()?.value
    let id = try #require(reader.display.progress.document)
    reader.display.isFocused = { true }
    try FileManager.default.moveItem(at: root, to: aside)
    try Data([1]).write(to: root)
    try await reader.display.go(to: 2)
    await reader.openFile(two).value
    #expect(reader.display.reading?.document == id)
    #expect(reader.problem == .progress && reader.canRetry && reader.display.progress.status == .failed)
    try FileManager.default.removeItem(at: root)
    try FileManager.default.moveItem(at: aside, to: root)
    await reader.retry()?.value
    #expect(reader.display.fileName == "Another.pdf" && reader.problem == nil)
    #expect(reader.display.progress.status == .inactive)
    await reader.reopenLocal(id).value
    #expect(reader.display.reading?.anchor.page == 2)
    reader.close()
}

@Test @MainActor
func readerRetentionRecognizesAnExplicitOpenButKeepsCopiesAndChangesSeparate() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Report.pdf")
    let copy = directory.appending(component: "Another.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: file)
    try bytes.write(to: copy)
    let root = directory.appending(component: "store")
    let store = LibraryStore(root: root, scope: .ordinary)
    let owner = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    await owner.openFile(file).value
    try await owner.display.go(to: 2, mode: .original)
    await owner.remember()?.value
    let document = try #require(owner.display.progress.document)
    let revision = try #require(owner.display.reading?.revision)
    owner.close()

    let reader = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    defer { reader.close() }
    await reader.openFile(file).value
    #expect(reader.display.reading?.document == document)
    #expect(reader.display.reading?.revision == revision)
    #expect(reader.display.reading?.anchor.page == 2 && reader.display.reading?.mode == .original)
    #expect(reader.display.progress.status == .saved && !reader.canRemember)
    await reader.openFile(copy).value
    let other = try #require(reader.display.reading)
    #expect(other.document != document && other.anchor.page == 0)
    #expect(reader.canRemember && reader.display.progress.status == .inactive)
    try ReferenceManual.pdf(.inserted).write(to: file, options: .atomic)
    await reader.openFile(file).value
    #expect(reader.problem == .changed && reader.canRetry)
    #expect(reader.display.reading?.document == other.document)
    try bytes.write(to: file, options: .atomic)
    await reader.retry()?.value
    #expect(reader.display.reading?.document == document)
    #expect(reader.display.reading?.anchor.page == 2 && reader.problem == nil)
    try await reader.refreshFiles()
    #expect(reader.localItems.map(\.id) == [document])
}

@Test @MainActor
func readerRetentionDoesNotRequireWorkingStorageForAnOrdinarySelection() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Read.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let blocked = directory.appending(component: "blocked")
    try Data([0]).write(to: blocked)
    let reader = ReaderWindow(
        session: WindowSession(scope: .ordinary), store: LibraryStore(root: blocked, scope: .ordinary))
    defer { reader.close() }
    await reader.openFile(file).value
    #expect(reader.display.reading?.anchor.page == 0)
    #expect(reader.filesUnavailable && reader.display.progress.status == .inactive)
    #expect(reader.problem == nil)
    #expect(try Data(contentsOf: blocked) == Data([0]))
    try FileManager.default.removeItem(at: blocked)
    await reader.loadRecentFiles()
    #expect(!reader.filesUnavailable && reader.localItems.isEmpty)
}

@Test @MainActor
func readerRetentionRelinksOnlyThePendingRequestAndCanRecoverFromAWrongChoice() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Report.pdf")
    let next = directory.appending(component: "Renamed.pdf")
    let other = directory.appending(component: "Unrelated.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: file)
    try ReferenceManual.pdf(.inserted).write(to: other)
    let store = LibraryStore(root: directory.appending(component: "store"), scope: .ordinary)
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    defer { reader.close() }
    await reader.openFile(file).value
    try await reader.display.go(to: 2)
    await reader.remember()?.value
    let document = try #require(reader.display.progress.document)
    await reader.openFile(other).value
    let existing = try #require(reader.display.reading?.document)
    try FileManager.default.removeItem(at: file)
    try bytes.write(to: next)
    await reader.reopenLocal(document).value
    #expect(reader.relinkTarget == document && reader.canRetry)
    #expect(reader.relink(UUID(), to: next) == nil)
    await reader.relink(document, to: other)?.value
    #expect(reader.problem == .differentFile && reader.relinkTarget == document)
    #expect(reader.display.reading?.document == existing)
    reader.dismissProblem()
    #expect(reader.relink(document, to: next) == nil)
    await reader.reopenLocal(document).value
    await reader.relink(document, to: next)?.value
    #expect(reader.problem == nil && reader.relinkTarget == nil)
    #expect(reader.display.progress.document == document)
    #expect(reader.display.reading?.anchor.page == 2)
    #expect(reader.localItems.map(\.name) == ["Renamed.pdf"])
    #expect(try Data(contentsOf: next) == bytes)
}

final class BlockedDocument: NSObject, NSFilePresenter, Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    private let holding = OSAllocatedUnfairLock(initialState: false)
    private let resume = DispatchSemaphore(value: 0)

    init(_ url: URL) {
        presentedItemURL = url
        super.init()
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
    }

    func relinquishPresentedItem(toReader reader: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
        let first = holding.withLock { busy -> Bool in
            defer { busy = true }
            return !busy
        }
        if first { #expect(resume.wait(timeout: .now() + 6) == .success) }
        reader(nil)
    }

    func waitForRead() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !holding.withLock({ $0 }) {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func releaseRead() { resume.signal() }
}

private enum PendingLocalRead: CaseIterable, Sendable {
    case reopen, relink, savedChange, liveChange
}

@Test(.readerFixture, arguments: PendingLocalRead.allCases) @MainActor
private func readerRetentionForgettingAFileCancelsAPeerReadDuringCoordination(_ read: PendingLocalRead)
    async throws
{
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Gauge.pdf")
    let other = directory.appending(component: "Another.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    try ReferenceManual.pdf(.inserted).write(to: other)
    let store = LibraryStore(root: directory.appending(component: "store"), scope: .ordinary)
    let owner = WindowSession(scope: .ordinary)
    let peer = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    defer {
        owner.close()
        peer.close()
    }
    let files = LocalFiles()
    try await owner.openFile(file, using: files)
    let document = try await owner.rememberLocal(in: store, using: files)
    if read == .liveChange {
        await peer.reopenLocal(document).value
    } else {
        await peer.openFile(other).value
    }
    try await peer.display.go(to: 1)
    try #require(await peer.finishWrites())
    let before = try #require(peer.display.reading)
    let target = read == .relink ? directory.appending(component: "Moved.pdf") : file
    if read == .relink { try ReferenceManual.pdf(.original).write(to: target) }
    if read != .reopen {
        try ReferenceManual.pdf(.inserted).write(to: file)
        if read == .liveChange {
            await peer.changes.check()?.value
        } else {
            await peer.openFile(file).value
            try #require(peer.savedChange == .available)
        }
    }

    let gate = BlockedDocument(target)
    NSFileCoordinator.addFilePresenter(gate)
    defer {
        gate.releaseRead()
        NSFileCoordinator.removeFilePresenter(gate)
    }
    let pending: Task<Void, Never>
    switch read {
    case .reopen: pending = peer.reopenLocal(document)
    case .relink: pending = try #require(peer.relink(document, to: target))
    case .savedChange: pending = try #require(peer.acceptSavedChange())
    case .liveChange: pending = try #require(peer.acceptChange())
    }
    try await gate.waitForRead()
    let review = try await owner.reviewLocalRemoval(document, in: store)
    try #require(peer.isOpening)
    try await owner.confirmRemoval(review)
    #expect(peer.isOpening == false)
    gate.releaseRead()
    await pending.value
    #expect(peer.problem == nil)
    #expect(peer.canRetry == false)
    #expect(peer.relinkTarget == nil && peer.savedChange == nil)
    if read == .liveChange {
        #expect(peer.display.reading == nil && peer.removedDestination)
    } else {
        #expect(peer.display.reading?.document == before.document)
        #expect(peer.display.reading?.anchor == before.anchor)
        #expect(peer.changes.isMonitoring && !peer.removedDestination)
    }
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func readerRetentionForgettingAPrivateRestoreSparesANewerSelection(superseded: Bool) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Gauge.pdf")
    let other = directory.appending(component: "Another.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    try ReferenceManual.pdf(.inserted).write(to: other)
    let store = LibraryStore(root: directory.appending(component: "store"), scope: .protected)
    let identity = FileOwner()
    let owner = ReaderWindow(session: WindowSession(scope: .protected, authenticator: identity), store: store)
    let peer = ReaderWindow(session: WindowSession(scope: .protected, authenticator: identity), store: store)
    defer {
        owner.close()
        peer.close()
    }
    try await peer.session.unlock()
    await peer.openFile(file).value
    await peer.remember()?.value
    let saved = peer.rememberedDocument
    let document = try #require(saved)
    peer.session.lock()
    try await owner.session.unlock()
    try await owner.refreshFiles()
    var otherDocument: UUID?
    if superseded {
        await owner.openFile(other).value
        await owner.remember()?.value
        otherDocument = owner.rememberedDocument
        let distinct = otherDocument != nil && otherDocument != document
        try #require(distinct)
    }
    try await peer.session.unlock()

    let gate = BlockedDocument(file)
    NSFileCoordinator.addFilePresenter(gate)
    defer {
        gate.releaseRead()
        NSFileCoordinator.removeFilePresenter(gate)
    }
    let pending = try #require(peer.restoreWindow(peer.session.id))
    try await gate.waitForRead()
    await owner.requestRemoval(document)?.value
    let token = try #require(owner.removal.prompt?.id)
    try #require(peer.isOpening && owner.removal.state == .ready)
    var next: Task<Void, Never>?
    if let otherDocument {
        peer.session.lock()
        let revoked = !peer.isOpening && peer.display.reading == nil && !peer.canRetry
        #expect(revoked)
        try await peer.session.unlock()
        next = peer.reopenLocal(otherDocument)
    }
    await owner.removal.confirm(token)?.value
    let gone = owner.removal.prompt == nil && !owner.localItems.contains { $0.id == document }
    try #require(gone)
    let opening = peer.isOpening
    let removed = peer.removedDestination
    #expect(opening == superseded && removed == !superseded)
    gate.releaseRead()
    await pending.value
    await next?.value
    let clear = peer.problem == nil && !peer.canRetry && peer.relinkTarget == nil
    let preserved =
        peer.display.reading?.document == otherDocument && peer.rememberedDocument == otherDocument
    #expect(clear && preserved)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func readerRetentionForgettingAQueuedReopenPreservesANewerFileSelection(superseded: Bool) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Gauge.pdf")
    let other = directory.appending(component: "Another.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    try ReferenceManual.pdf(.inserted).write(to: other)
    let store = LibraryStore(root: directory.appending(component: "store"), scope: .ordinary)
    let owner = WindowSession(scope: .ordinary)
    let peer = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    defer {
        owner.close()
        peer.close()
    }
    let files = LocalFiles()
    try await owner.openFile(file, using: files)
    let document = try await owner.rememberLocal(in: store, using: files)
    let review = try await owner.reviewLocalRemoval(document, in: store)

    // The first page is installed. Further opens wait for this job to finish.
    let gate = ExtractionGate()
    defer { gate.release() }
    gate.closeOnNextSlice(of: peer.display)
    let opening = peer.openFile(other)
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while peer.display.slice == nil {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(1))
    }
    try #require(peer.display.isExpanding && !peer.isOpening)
    let queued = peer.reopenLocal(document)
    let latest = superseded ? peer.openFile(file) : nil
    try await owner.confirmRemoval(review)
    gate.release()
    await opening.value
    await queued.value
    await latest?.value
    #expect(peer.problem == nil)
    #expect(peer.canRetry == false && peer.relinkTarget == nil)
    #expect(peer.display.fileName == (superseded ? file : other).lastPathComponent)
    #expect(peer.canRemember && peer.display.reading?.document != document)
}

@Test @MainActor
func readerRetentionKeepsTheFailedEditMadeWhileAnotherPDFWaitsForCoordination() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let one = directory.appending(component: "Gauge.pdf")
    let two = directory.appending(component: "Another.pdf")
    try ReferenceManual.pdf(.original).write(to: one)
    try ReferenceManual.pdf(.inserted).write(to: two)
    let root = directory.appending(component: "store")
    let aside = directory.appending(component: "aside")
    let store = LibraryStore(root: root, scope: .ordinary)
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    defer { reader.close() }
    await reader.openFile(one).value
    await reader.remember()?.value
    let document = try #require(reader.display.progress.document)
    reader.display.isFocused = { true }
    let writer = BlockedDocument(two)
    NSFileCoordinator.addFilePresenter(writer)
    defer {
        writer.releaseRead()
        NSFileCoordinator.removeFilePresenter(writer)
    }
    let pending = reader.openFile(two)
    try await writer.waitForRead()
    try #require(reader.isOpening && reader.display.progress.status == .saved)
    try FileManager.default.moveItem(at: root, to: aside)
    try Data([1]).write(to: root)
    try await reader.display.go(to: 2)
    try #require(await reader.display.progress.flush() == .failed)
    writer.releaseRead()
    await pending.value
    #expect(reader.display.reading?.document == document && reader.display.reading?.anchor.page == 2)
    #expect(reader.problem == .progress && reader.canRetry && reader.display.progress.status == .failed)
    #expect(reader.changes.isMonitoring)
    try FileManager.default.removeItem(at: root)
    try FileManager.default.moveItem(at: aside, to: root)
    await reader.retry()?.value
    #expect(reader.display.fileName == "Another.pdf" && reader.problem == nil)
    #expect(reader.display.progress.status == .inactive)
    await reader.reopenLocal(document).value
    #expect(reader.display.reading?.anchor.page == 2)
}

@Test @MainActor
func readerRetentionCanRetryRememberingAfterStorageRecovers() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Gauge.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let root = directory.appending(component: "library")
    try Data([0]).write(to: root)
    let reader = ReaderWindow(
        session: WindowSession(scope: .ordinary), store: LibraryStore(root: root, scope: .ordinary))
    defer { reader.close() }
    await reader.openFile(file).value
    try await reader.display.go(to: 2)
    let before = try #require(reader.display.reading)
    let first = try #require(reader.remember())
    #expect(reader.isRemembering && reader.hasPendingWrites)
    await first.value
    #expect(reader.problem == .retention && reader.canRemember)
    #expect(!reader.isRemembering && !reader.hasPendingWrites)
    #expect(reader.rememberedDocument == nil && reader.localItems.isEmpty)
    #expect(reader.display.reading?.anchor == before.anchor)
    try FileManager.default.removeItem(at: root)
    reader.retryWrite()
    #expect(await reader.finishWrites())
    #expect(reader.problem == nil && !reader.canRemember && !reader.hasPendingWrites)
    #expect(reader.localItems.map(\.id) == [before.document])
    #expect(reader.rememberedDocument == before.document && reader.display.reading?.anchor == before.anchor)
}
