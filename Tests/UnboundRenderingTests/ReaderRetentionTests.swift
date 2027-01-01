import CryptoKit
import Foundation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore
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

@MainActor private final class RetainedSelection {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let file: URL
    let other: URL
    let store: LibraryStore
    let owner: WindowSession
    let reader: ReaderWindow
    let document: UUID

    init(_ scope: Protection, publisher: LocalPublisher? = nil) async throws {
        let identity = FileOwner()
        file = directory.appending(component: "Gauge.pdf")
        other = directory.appending(component: "Another.pdf")
        let store = LibraryStore(root: directory.appending(component: "store"), scope: scope)
        self.store = store
        owner = WindowSession(scope: scope, authenticator: identity)
        let session = WindowSession(scope: scope, authenticator: identity)
        if let publisher {
            let client = LinkedLibrary(store: store, route: publisher.route)
            reader = ReaderWindow(session: session, client: client)
        } else {
            reader = ReaderWindow(session: session, store: store)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try ReferenceManual.pdf(.original).write(to: file)
        try ReferenceManual.pdf(.inserted).write(to: other)
        if scope == .protected {
            try await owner.unlock()
            try await session.unlock()
        }
        let files = LocalFiles()
        try await owner.openFile(file, using: files)
        document = try await owner.rememberLocal(in: store, using: files)
    }

    func forget() async throws {
        let removal = try await owner.reviewLocalRemoval(document, in: store)
        try await owner.confirmRemoval(removal)
    }

    func finish() {
        reader.close()
        owner.close()
        try? FileManager.default.removeItem(at: directory)
    }
}

// A focused save can still be refreshing the Library after finishWrites().
// Keep each swap on the store actor so a read cannot recreate the missing root.
extension LibraryStore {
    private var aside: URL { root.deletingLastPathComponent().appending(component: "aside") }

    fileprivate func blockStorage() throws {
        try FileManager.default.moveItem(at: root, to: aside)
        try Data([1]).write(to: root)
    }

    fileprivate func restoreStorage() throws {
        try FileManager.default.removeItem(at: root)
        try FileManager.default.moveItem(at: aside, to: root)
    }
}

private enum BlockedSelection: CaseIterable, Sendable {
    case progress, bookmark, bothEdits, discardBookmark, acceptingChange
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], BlockedSelection.allCases) @MainActor
private func readerRetentionForgettingTheRequestedFileKeepsOnlyTheDisplayedEditRetry(
    scope: Protection, selection: BlockedSelection
) async throws {
    let pair = try await RetainedSelection(scope)
    defer { pair.finish() }
    let reader = pair.reader
    reader.display.isFocused = { true }
    await reader.openFile(pair.other).value
    await reader.remember()?.value
    let current = try #require(reader.rememberedDocument)
    if selection == .acceptingChange {
        try ReferenceManual.pdf(.inserted).write(to: pair.file)
        await reader.openFile(pair.file).value
        try #require(reader.savedChange == .available)
    }
    if selection == .bookmark {
        try await reader.display.go(to: 2)
        try #require(await reader.finishWrites())
    }
    try await pair.store.blockStorage()
    if selection != .bookmark {
        try await reader.display.go(to: 2)
        try #require(await reader.display.progress.flush() == .failed)
    }
    let bookmarking = [.bookmark, .bothEdits, .discardBookmark].contains(selection)
    if bookmarking {
        await reader.addBookmark()?.value
        try #require(reader.bookmarks.state == .failed(.save))
    }
    let before = try #require(reader.display.reading?.anchor)
    let focus = try #require(reader.display.focus?.id)
    if selection == .acceptingChange {
        await reader.acceptSavedChange()?.value
    } else {
        await reader.reopenLocal(pair.document).value
    }
    let problem: ReaderProblem = bookmarking ? .bookmark : .progress
    try #require(reader.problem == problem && reader.canRetry && reader.hasPendingWrites)
    try await pair.store.restoreStorage()
    try await pair.forget()
    #expect(reader.problem == problem && reader.canRetry && reader.hasPendingWrites)
    #expect(reader.relinkTarget == nil && !reader.removedDestination)
    if selection == .discardBookmark {
        let token = try #require(reader.bookmarks.id)
        try #require(reader.bookmarks.dismiss(token, discardFailedEdit: true))
    }
    try await pair.store.blockStorage()
    await reader.retry()?.value
    let stillBlocked: ReaderProblem = selection == .discardBookmark ? .progress : problem
    #expect(reader.problem == stillBlocked && reader.canRetry && reader.hasPendingWrites)
    try await pair.store.restoreStorage()
    let retry = try #require(reader.retry())
    let opening = reader.isOpening
    #expect(!opening)
    await retry.value
    let clear = reader.problem == nil && !reader.canRetry && reader.relinkTarget == nil
    #expect(clear)
    #expect(!reader.hasPendingWrites && reader.bookmarks.id == nil)
    #expect(reader.rememberedDocument == current && reader.display.reading?.anchor == before)
    #expect(reader.display.focus?.id == focus && reader.display.progress.status == .saved)
    #expect(try await pair.store.localItems(permit: reader.session.permit()).map(\.id) == [current])
    let reopened = try await pair.owner.reopenLocal(current, from: pair.store, using: LocalFiles())
    #expect(reopened.anchor == before)
    await reader.reopenLocal(current).value
    #expect(reader.problem == nil && reader.display.reading?.anchor == before)
    if bookmarking {
        let saved = try await reader.session.bookmarks(in: pair.store)
        if selection == .discardBookmark {
            #expect(saved.isEmpty)
        } else {
            #expect(saved.count == 1 && saved.first?.position == before)
        }
    }
}

@Test(.readerFixture) @MainActor
func readerRetentionForgettingTheRequestedFileKeepsTheLinkSettingRetry() async throws {
    let publisher = try await ReaderFixture.publisher([.init(200, body: ReferenceManual.pdf(.original))])
    defer { publisher.stop() }
    let pair = try await RetainedSelection(.ordinary, publisher: publisher)
    defer { pair.finish() }
    let reader = pair.reader
    let draft = try #require(reader.enterLink("https://manuals.example.com/book"))
    try draft.choose(.manualOnly)
    await reader.submitLink(draft)?.value
    await reader.link.inspect()?.value
    let item = try #require(reader.link.item)
    try await reader.display.go(to: 1)
    try #require(await reader.finishWrites())
    let before = try #require(reader.display.reading?.anchor)
    try await pair.store.blockStorage()
    await reader.link.change(.pin(true), for: item)?.value
    await reader.reopenLocal(pair.document).value
    try #require(reader.problem == .linkSettings && reader.needsLinkRetry)
    try await pair.store.restoreStorage()
    try await pair.forget()
    #expect(reader.canRetry && reader.relinkTarget == nil)
    let retry = try #require(reader.retry())
    let opening = reader.isOpening
    #expect(!opening)
    await retry.value
    #expect(reader.problem == nil && !reader.canRetry && reader.relinkTarget == nil)
    #expect(reader.display.reading?.document == item.id && reader.display.reading?.anchor == before)
    #expect(!reader.hasPendingWrites && reader.link.item?.isPinned == true)
    #expect(publisher.requests.count == 1)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerRetentionForgettingALiveReplacementWithdrawsItsFailedRetry(scope: Protection) async throws {
    let pair = try await RetainedSelection(scope)
    defer { pair.finish() }
    let reader = pair.reader
    await reader.reopenLocal(pair.document).value
    try ReferenceManual.pdf(.inserted).write(to: pair.file)
    await reader.changes.check()?.value
    try #require(reader.changes.hasOffer)
    try await pair.store.blockStorage()
    let opening = try #require(reader.acceptChange(.beginning))
    await opening.value
    try #require(reader.canRetry && reader.problem == .unavailable)
    try await pair.store.restoreStorage()
    try await pair.forget()
    #expect(reader.display.reading == nil && reader.removedDestination)
    let clear = reader.problem == nil && !reader.canRetry && reader.relinkTarget == nil
    try #require(clear)
    #expect(reader.retry() == nil && reader.acceptChange() == nil)
    #expect(try await pair.store.localItems(permit: reader.session.permit()).isEmpty)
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
    private let blockingRead: Int
    private let reads = OSAllocatedUnfairLock(initialState: 0)
    private let resume = DispatchSemaphore(value: 0)

    init(_ url: URL, blockingRead: Int = 1) {
        presentedItemURL = url
        self.blockingRead = blockingRead
        super.init()
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
    }

    func relinquishPresentedItem(toReader reader: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
        let hold = reads.withLock { count in
            count += 1
            return count == blockingRead
        }
        if hold { #expect(resume.wait(timeout: .now() + 6) == .success) }
        reader(nil)
    }

    func waitForRead() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while reads.withLock({ $0 < blockingRead }) {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func releaseRead() { resume.signal() }
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerRetentionForgettingADirectMatchWithInvalidStyleWithdrawsRetry(scope: Protection) async throws {
    let pair = try await RetainedSelection(scope)
    defer { pair.finish() }
    let reader = pair.reader
    await reader.openFile(pair.other).value
    try await reader.display.go(to: 1)
    await reader.remember()?.value
    let current = try #require(reader.rememberedDocument)
    let before = try #require(reader.display.reading?.anchor)
    let focus = try #require(reader.display.focus?.id)
    // The catalog entry still decodes and matches the selection. Only
    // constructing its opening request rejects the saved preferences.
    let files = await pair.store.files
    try CatalogDatabase.transaction(files, .write, permit: pair.owner.permit()) { db in
        var saved = try db.local(pair.document)
        saved.history.focused[saved.current]?.style.pointSize = 100
        try db.save(saved)
    }

    await reader.openFile(pair.file).value
    try #require(reader.problem == .unavailable && reader.canRetry && reader.rememberedDocument == current)
    try await pair.forget()
    #expect(reader.problem == nil && !reader.canRetry && !reader.removedDestination)
    let retry = reader.retry()
    #expect(retry == nil)
    await retry?.value
    #expect(reader.rememberedDocument == current && reader.display.reading?.anchor == before)
    #expect(reader.display.focus?.id == focus && reader.changes.isMonitoring)

    await reader.openFile(pair.file).value
    #expect(reader.canRemember && reader.display.reading?.document != pair.document)
    #expect(reader.display.fileName == (scope == .ordinary ? pair.file.lastPathComponent : nil))
    #expect(try await pair.store.localItems(permit: reader.session.permit()).map(\.id) == [current])
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerRetentionIdentifiesAChangedDirectSelectionBeforeReplacementReview(scope: Protection) async throws {
    let pair = try await RetainedSelection(scope)
    defer { pair.finish() }
    try ReferenceManual.pdf(.inserted).write(to: pair.file)
    let session = pair.reader.session
    let files = LocalFiles()
    var match: UUID?
    await #expect(throws: LocalFailure.changed) {
        try await session.openSelection(pair.file, using: files, matching: pair.store) { match = $0.document }
    }
    // A peer can forget this record before the second lookup starts.
    #expect(match == pair.document)
    try await pair.forget()
    await #expect(throws: StorageFailure.notFound) {
        try await session.reviewSavedChange(match, choosing: pair.file, in: pair.store, using: files)
    }
}

private enum DirectSelection: CaseIterable, Sendable {
    case retained, forgottenBeforeMatch, forgottenBeforeRetry
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], DirectSelection.allCases) @MainActor
private func readerRetentionRetriesADirectSelectionOnlyWhileItsSavedDestinationSurvives(
    scope: Protection, selection: DirectSelection
) async throws {
    let pair = try await RetainedSelection(scope)
    defer { pair.finish() }
    let reader = pair.reader
    reader.display.isFocused = { true }
    await reader.openFile(pair.other).value
    await reader.remember()?.value
    let current = try #require(reader.rememberedDocument)

    let gate = BlockedDocument(pair.file)
    NSFileCoordinator.addFilePresenter(gate)
    defer {
        gate.releaseRead()
        NSFileCoordinator.removeFilePresenter(gate)
    }
    let opening = reader.openFile(pair.file)
    try await gate.waitForRead()
    try await pair.store.blockStorage()
    try await reader.display.go(to: 2)
    try #require(await reader.display.progress.flush() == .failed)
    let before = try #require(reader.display.reading?.anchor)
    let focus = try #require(reader.display.focus?.id)
    // The catalog must be readable when the direct open checks the file.
    try await pair.store.restoreStorage()
    if selection == .forgottenBeforeMatch { try await pair.forget() }
    gate.releaseRead()
    await opening.value
    try #require(reader.problem == .progress && reader.canRetry && reader.hasPendingWrites)
    if selection == .forgottenBeforeRetry { try await pair.forget() }
    let retry = try #require(reader.retry())
    let reopening = reader.isOpening
    if selection == .forgottenBeforeRetry { #expect(!reopening) }
    await retry.value
    #expect(reader.problem == nil && !reader.canRetry && !reader.hasPendingWrites)
    #expect(reader.relinkTarget == nil && reader.savedChange == nil && !reader.removedDestination)
    switch selection {
    case .forgottenBeforeRetry:
        #expect(reader.rememberedDocument == current && reader.display.reading?.anchor == before)
        #expect(reader.display.focus?.id == focus && reader.changes.isMonitoring)
    case .forgottenBeforeMatch:
        // A fresh file grant with no matching record still permits a temporary open.
        #expect(reader.canRemember && reader.display.reading?.document != current)
    case .retained:
        #expect(reader.rememberedDocument == pair.document)
    }
    let reopened = try await pair.owner.reopenLocal(current, from: pair.store, using: LocalFiles())
    #expect(reopened.anchor == before)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func readerRetentionForgettingDuringDirectReplacementReviewWithdrawsOnlyTheOldOffer(
    scope: Protection, superseded: Bool
) async throws {
    let pair = try await RetainedSelection(scope)
    defer { pair.finish() }
    let reader = pair.reader
    await reader.openFile(pair.other).value
    try await reader.display.go(to: 1)
    let before = try #require(reader.display.reading)
    try ReferenceManual.pdf(.inserted).write(to: pair.file)
    // The first coordinated read discovers a changed file. Review looks
    // up its saved identity before coordinating the second read.
    let gate = BlockedDocument(pair.file, blockingRead: 2)
    NSFileCoordinator.addFilePresenter(gate)
    defer {
        gate.releaseRead()
        NSFileCoordinator.removeFilePresenter(gate)
    }
    let opening = reader.openFile(pair.file)
    try await gate.waitForRead()
    try #require(reader.isOpening && reader.savedChange == nil)
    var next: Task<Void, Never>?
    if superseded {
        if scope == .protected {
            reader.session.lock()
            #expect(!reader.isOpening && reader.display.reading == nil && !reader.canRetry)
            try await reader.session.unlock()
        }
        // A fresh explicit selection of this very same path has no saved
        // identity yet. Forget must leave it free to open temporarily.
        next = reader.openFile(pair.file)
    }
    try await pair.forget()
    let stillOpening = reader.isOpening
    #expect(stillOpening == superseded)
    gate.releaseRead()
    await opening.value
    await next?.value
    let clear = reader.savedChange == nil && reader.problem == nil
    let withdrawn = !reader.canRetry && reader.relinkTarget == nil && !reader.removedDestination
    #expect(clear)
    #expect(withdrawn)
    if superseded {
        #expect(reader.display.reading?.document != before.document)
        #expect(reader.display.reading?.anchor.page == 0)
    } else {
        #expect(reader.display.reading?.document == before.document)
        #expect(reader.display.reading?.anchor == before.anchor)
    }
    #expect(reader.changes.isMonitoring && !reader.isOpening)
    try #require(reader.acceptSavedChange() == nil && reader.retry() == nil)
    if !superseded { await reader.openFile(pair.file).value }
    #expect(reader.canRemember && reader.display.reading?.document != pair.document)
    #expect(reader.display.fileName == (scope == .ordinary ? pair.file.lastPathComponent : nil))
    #expect(reader.problem == nil)
    #expect(try await pair.store.localItems(permit: reader.session.permit()).isEmpty)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerRetentionRejectsAForgottenReviewEvenWithoutAWindowObserver(scope: Protection) async throws {
    let pair = try await RetainedSelection(scope)
    defer { pair.finish() }
    try ReferenceManual.pdf(.inserted).write(to: pair.file)
    let gate = BlockedDocument(pair.file)
    NSFileCoordinator.addFilePresenter(gate)
    defer {
        gate.releaseRead()
        NSFileCoordinator.removeFilePresenter(gate)
    }
    let review = Task {
        try await pair.owner.reviewSavedChange(choosing: pair.file, in: pair.store, using: LocalFiles())
    }
    try await gate.waitForRead()
    let peer = pair.reader.session
    let removal = try await peer.reviewLocalRemoval(pair.document, in: pair.store)
    try await peer.confirmRemoval(removal)
    gate.releaseRead()
    await #expect(throws: ReadingError.stale) { _ = try await review.value }
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerRetentionForgettingAnInvalidDirectReplacementClearsTheRetry(scope: Protection) async throws {
    let pair = try await RetainedSelection(scope)
    defer { pair.finish() }
    try Data([1]).write(to: pair.file)
    let reader = pair.reader
    await reader.openFile(pair.file).value
    try #require(reader.problem == .invalid && reader.canRetry && reader.savedChange == nil)
    try await pair.forget()
    let clear = reader.problem == nil && !reader.canRetry && reader.relinkTarget == nil
    #expect(clear)
    #expect(reader.display.reading == nil && reader.removedDestination)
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

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func readerRetentionDoesNotSwitchLocationsBetweenReadingAndReview(
    scope: Protection, changedAtNewLocation: Bool
) async throws {
    let pair = try await RetainedSelection(scope)
    defer { pair.finish() }
    let reader = pair.reader
    await reader.openFile(pair.other).value
    let outgoing = try #require(reader.display.reading)
    let moved = pair.directory.appending(component: "Moved.pdf")
    let selected = pair.directory.appending(component: "Selected.pdf")
    try FileManager.default.copyItem(at: pair.file, to: moved)
    try FileManager.default.copyItem(at: pair.file, to: selected)
    try ReferenceManual.pdf(.deleted).write(to: pair.file)
    let gate = BlockedDocument(pair.file)
    NSFileCoordinator.addFilePresenter(gate)
    defer {
        gate.releaseRead()
        NSFileCoordinator.removeFilePresenter(gate)
    }
    let pending = reader.reopenLocal(pair.document)
    try await gate.waitForRead()
    try await pair.owner.relinkLocal(pair.document, to: moved, in: pair.store, using: LocalFiles())
    let permit = try pair.owner.permit()
    let latest = try await pair.store.localFile(pair.document, permit: permit)
    if changedAtNewLocation { try ReferenceManual.pdf(.inserted).write(to: moved) }
    gate.releaseRead()
    await pending.value

    #expect(reader.savedChange == nil && reader.relinkTarget == nil && !reader.canRetry)
    #expect(reader.problem == .savedAccessChanged)
    #expect(reader.display.reading?.document == outgoing.document)
    await reader.relink(pair.document, to: selected)?.value
    let record = try await pair.store.localFile(pair.document, permit: permit)
    try #require(record.access == latest.access && record.pathKey == latest.pathKey)
    await reader.reopenLocal(pair.document).value
    if changedAtNewLocation {
        #expect(reader.savedChange == .available && reader.relinkTarget == pair.document)
    } else {
        #expect(reader.rememberedDocument == pair.document && reader.problem == nil)
    }
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func readerRetentionBindsAChangedSelectionBeforeLookingUpItsReview(
    scope: Protection, fromLibrary: Bool
) async throws {
    let pair = try await RetainedSelection(scope)
    defer { pair.finish() }
    let session = pair.reader.session
    let files = LocalFiles()
    let client = LinkedLibrary(store: pair.store)
    let request: ReaderRequest =
        fromLibrary ? .remembered(pair.document, restoring: false) : .file(pair.file)
    var selected: ReaderRequest?
    try ReferenceManual.pdf(.inserted).write(to: pair.file)
    await #expect(throws: LocalFailure.changed) {
        try await request.load(
            in: session, files: files, client: client, tracking: false,
            identified: { selected = $0 }, progress: { _ in })
    }
    let pending = try #require(selected)
    try #require(pending.localDocument == pair.document)

    // Another window accepted the new edition at the same path. A subsequent
    // change belongs to a fresh review, even though the document ID survived.
    let offer = try #require(try await pair.owner.replacement(using: files))
    try await pair.owner.acceptReplacement(offer, using: files, resolution: .beginning)
    try ReferenceManual.pdf(.deleted).write(to: pair.file)
    await #expect(throws: ReadingError.stale) {
        try await pending.reviewChange(in: session, files: files, store: pair.store) { _ in }
    }
    await #expect(throws: ReadingError.stale) {
        try await pending.load(
            in: session, files: files, client: client, tracking: false,
            identified: { _ in }, progress: { _ in })
    }
    await pair.reader.openFile(pair.file).value
    #expect(pair.reader.savedChange == .available && pair.reader.relinkTarget == pair.document)
}

private enum WhileMapping: CaseIterable, Sendable {
    case original, moved, advanced
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], WhileMapping.allCases) @MainActor
private func readerRetentionRechecksTheSavedPassageBeforeOfferingMatches(
    scope: Protection, peer: WhileMapping
) async throws {
    let pair = try await RetainedSelection(scope)
    defer { pair.finish() }
    let reader = pair.reader
    let known = SourcePosition(page: 1, offset: 334)
    try await pair.owner.showPage(1, at: known)
    try await pair.store.save(pair.owner.captureProgress(.focusedNavigation))
    await reader.openFile(pair.other).value
    let outgoing = try #require(reader.display.reading)
    let moved = pair.directory.appending(component: "Moved.pdf")
    try FileManager.default.copyItem(at: pair.file, to: moved)
    try ReferenceManual.pdf(.duplicated).write(to: pair.file)
    await reader.reopenLocal(pair.document).value
    try #require(reader.savedChange == .available)
    let gate = BlockedDocument(pair.file)
    NSFileCoordinator.addFilePresenter(gate)
    defer {
        gate.releaseRead()
        NSFileCoordinator.removeFilePresenter(gate)
    }
    let accepting = try #require(reader.acceptSavedChange(.automatic))
    try await gate.waitForRead()
    switch peer {
    case .original: break
    case .moved:
        try await pair.owner.relinkLocal(pair.document, to: moved, in: pair.store, using: LocalFiles())
    case .advanced:
        try await pair.owner.showPage(3)
        try await pair.store.save(pair.owner.captureProgress(.focusedNavigation))
    }
    gate.releaseRead()
    await accepting.value
    #expect(reader.display.reading?.document == outgoing.document)
    switch peer {
    case .original:
        guard case .choose(.ambiguous(let points)) = reader.savedChange, points.count == 2 else {
            Issue.record("The unchanged passage should still have two choices")
            return
        }
    case .moved:
        #expect(reader.problem == .savedAccessChanged && !reader.canRetry)
        #expect(reader.savedChange == nil && reader.relinkTarget == nil)
    case .advanced:
        #expect(reader.savedChange == .superseded)
    }
}
