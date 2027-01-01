import CryptoKit
import Foundation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore
@testable import UnboundRendering

@MainActor private final class ReviewOwner: SessionAuthenticating {
    func authenticate() async throws -> SymmetricKey { SymmetricKey(size: .bits256) }
    func cancel() {}
}

@MainActor private final class ReviewFixture {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let file: URL
    let store: LibraryStore
    let reader: ReaderWindow

    init(
        scope: Protection = .ordinary, checkpoint: @escaping @Sendable (StorageCheckpoint) -> Void = { _ in }
    ) async throws {
        file = directory.appending(component: "Guide.pdf")
        store = LibraryStore(
            root: directory.appending(component: "store"), scope: scope, now: { Date() },
            checkpoint: checkpoint)
        reader = ReaderWindow(
            session: WindowSession(scope: scope, authenticator: ReviewOwner()), store: store)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try ReferenceManual.pdf(.original).write(to: file)
        if scope == .protected { try await reader.session.unlock() }
        await reader.openFile(file).value
        try await reader.display.go(to: 1)
    }
    func remove() {
        reader.close()
        try? FileManager.default.removeItem(at: directory)
    }
    func replace(_ data: Data) throws {
        var failure: NSError?
        var written: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &failure) { url in
            written = Result { try data.write(to: url, options: .atomic) }
        }
        if let failure { throw failure }
        try #require(written).get()
    }
    func waitForNotice(_ expected: LocalReview.Notice) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while reader.changes.notice != expected {
            guard ContinuousClock.now < deadline else { throw CocoaError(.fileReadUnknown) }
            try await Task.sleep(for: .milliseconds(15))
        }
    }
    func reviewDuplicate() async throws -> SourcePosition {
        let source = try #require(reader.display.reading?.anchor)
        let target = SourcePosition(page: 2, offset: source.offset)
        try replace(ReferenceManual.pdf(.duplicated))
        await reader.changes.check()?.value
        let review = try #require(reader.acceptChange())
        await review.value
        try #require(reader.changes.notice == .choose(.ambiguous([source, target])))
        return target
    }
}

@Test @MainActor
func localReviewDefersChangesPreservesThePageAndRearmsAfterAcceptance() async throws {
    let fixture = try await ReviewFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let previous = try #require(reader.display.reading?.revision)
    await reader.remember()?.value
    let document = try #require(reader.display.progress.document)
    #expect(reader.changes.isMonitoring && reader.changes.notice == .none)
    try fixture.replace(ReferenceManual.pdf(.inserted))
    try await fixture.waitForNotice(.available)
    #expect(reader.display.reading?.revision == previous)
    reader.changes.later()
    #expect(reader.changes.notice == .later)
    await reader.changes.check()?.value
    #expect(reader.changes.notice == .later && reader.display.reading?.revision == previous)
    await reader.acceptChange()?.value
    #expect(reader.changes.isMonitoring && reader.changes.notice == .none)
    #expect(reader.display.reading?.anchor.page == 2)
    #expect(reader.display.progress.document == document)
    #expect(reader.display.progress.status == .saved)
    let current = try #require(reader.display.reading?.revision)
    #expect(current != previous)
    let next = WindowSession(scope: .ordinary)
    let resumed = try await next.reopenLocal(document, from: fixture.store, using: LocalFiles())
    #expect(resumed.revision == current && resumed.anchor.page == 2)
    try fixture.replace(ReferenceManual.pdf(.original))
    try await fixture.waitForNotice(.available)
    #expect(reader.display.reading?.revision == current)
}

@Test @MainActor
func localReviewRefreshesTheAcceptingWindowsLibraryBeforeTheNextPageTurn() async throws {
    let fixture = try await ReviewFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    await reader.remember()?.value
    let original = try #require(reader.library.localItems.first)
    let peer = ReaderWindow(session: WindowSession(scope: .ordinary), store: fixture.store)
    defer { peer.close() }
    await peer.reopenLocal(original.id).value
    try #require(peer.display.reading?.revision == original.revision)
    let cover = try #require(try await reader.session.preview(original, in: fixture.store))
    #expect(cover.pageCount == 4 && original.position?.page == 2)

    try fixture.replace(ReferenceManual.pdf(.inserted))
    try await fixture.waitForNotice(.available)
    await reader.acceptChange()?.value
    let current = try #require(reader.display.reading)
    try #require(current.revision != original.revision && current.anchor.page == 2)
    #expect(original.position == nil && cover.image == nil)

    reader.showLibrary()
    let token = try #require(reader.libraryID)
    let saved = try #require(reader.library.results.first)
    guard case .file(let entry) = saved else {
        Issue.record("Missing updated file")
        return
    }
    #expect(entry.revision == current.revision && entry.position?.page == 3)
    #expect(try await reader.session.preview(entry, in: fixture.store)?.pageCount == 5)
    #expect(reader.openDocument(.file(original), from: token) == nil)
    let reopen = try #require(reader.openDocument(saved, from: token))
    await reopen.value
    #expect(reader.libraryID == nil && reader.problem == nil)
    #expect(reader.display.reading?.anchor.page == 2 && reader.display.reading?.revision == current.revision)
    #expect(peer.display.reading?.revision == original.revision && peer.display.reading?.anchor.page == 1)
}

@Test @MainActor
func localReviewRequiresAnExplicitChoiceAndDoesNotRetainTemporaryFiles() async throws {
    let fixture = try await ReviewFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let before = try #require(reader.display.reading?.revision)
    try fixture.replace(ReferenceManual.pdf(.duplicated))
    await reader.changes.check()?.value
    await reader.acceptChange()?.value
    guard case .choose(.ambiguous(let matches)) = reader.changes.notice, let target = matches.last else {
        Issue.record("Missing passage choices")
        return
    }
    #expect(reader.display.reading?.revision == before)
    #expect(!reader.isOpening && reader.problem == nil)
    await reader.acceptChange(.match(target))?.value
    #expect(reader.display.reading?.anchor == target)
    #expect(reader.display.progress.status == .inactive)
    #expect(reader.changes.notice == .none && reader.canRemember)
    try await reader.refreshFiles()
    #expect(reader.localItems.isEmpty)
}

@Test(.readerFixture) @MainActor
func localReviewWithdrawsPassageChoicesWhenTheReaderNavigatesAwayAndBack() async throws {
    let fixture = try await ReviewFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let original = try #require(reader.display.reading)
    let target = try await fixture.reviewDuplicate()
    let update = try #require(reader.changes.offer?.id)

    try await reader.display.go(to: 0)
    #expect(reader.changes.notice == .available)
    let stale = reader.acceptChange(.match(target))
    #expect(stale == nil)
    await stale?.value
    #expect(reader.problem == nil && !reader.isOpening)
    #expect(reader.display.reading?.revision == original.revision)
    #expect(reader.display.reading?.anchor.page == 0)

    try await reader.display.go(to: 1)
    #expect(reader.display.reading?.anchor == original.anchor)
    #expect(reader.changes.notice == .available)
    let beginning = reader.acceptChange(.beginning)
    try #require(beginning == nil)
    let review = try #require(reader.acceptChange())
    await review.value
    #expect(reader.changes.notice == .choose(.ambiguous([original.anchor, target])))
    #expect(reader.display.reading?.revision == original.revision)
    let accept = try #require(reader.acceptChange(.match(target)))
    await accept.value
    #expect(reader.display.reading?.revision == update && reader.display.reading?.anchor == target)
}

@Test(.readerFixture) @MainActor
func localReviewKeepsChoicesThroughRedrawButRechecksThePassageAfterScrolling() async throws {
    let fixture = try await ReviewFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let focus = try #require(reader.display.focus)
    let target = try await fixture.reviewDuplicate()
    let question = reader.changes.notice
    var style = ReaderStyle()
    style.pointSize = 23
    try reader.display.setStyle(style)
    await reader.changes.check()?.value
    #expect(reader.changes.notice == question)

    let next = SourcePosition(page: 1, offset: 334)
    try await reader.display.follow(next, from: focus)
    #expect(reader.display.focus?.id == focus.id && reader.display.reading?.anchor == next)
    #expect(reader.changes.notice == .available)
    let stale = reader.acceptChange(.match(target))
    try #require(stale == nil)
    reader.changes.later()
    #expect(reader.changes.notice == .later)
    let review = try #require(reader.acceptChange())
    await review.value
    #expect(reader.changes.notice == .choose(.ambiguous([next, SourcePosition(page: 2, offset: 334)])))
}

@Test(.readerFixture) @MainActor
func localReviewWithholdsChoicesUntilAnOriginalPageTurnSettles() async throws {
    let fixture = try await ReviewFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    try await reader.display.setMode(.original)
    let original = try #require(reader.display.reading)
    let focus = try #require(reader.display.focus)
    let target = try await fixture.reviewDuplicate()
    let first = SourcePosition(page: 0, offset: 0)

    // PDFKit has already turned the page. Extraction has not run yet.
    reader.display.observeOriginalPage(first, from: focus) { Issue.record("Page turn failed") }
    try #require(reader.display.visiblePage == 0 && reader.display.reading?.anchor == original.anchor)
    #expect(reader.changes.notice == .available)
    let stale = reader.acceptChange(.match(target))
    try #require(stale == nil)

    await reader.display.waitForOriginalPosition()
    #expect(reader.display.reading?.anchor == first && reader.changes.notice == .available)
    #expect(reader.display.reading?.revision == original.revision && reader.problem == nil)
    let review = try #require(reader.acceptChange())
    await review.value
    // The top of this PDF page has no quoted text to confirm a match.
    #expect(reader.changes.notice == .choose(.missing(section: nil)))
    #expect(reader.display.reading?.revision == original.revision && reader.display.reading?.anchor == first)
}

@Test(.readerFixture) @MainActor
func localReviewUsesTheVisibleOriginalPageForAnImmediateNewReview() async throws {
    let fixture = try await ReviewFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    try await reader.display.setMode(.original)
    let remember = try #require(reader.remember())
    await remember.value
    try #require(reader.display.progress.status == .saved)
    let original = try #require(reader.display.reading)
    let focus = try #require(reader.display.focus)
    _ = try await fixture.reviewDuplicate()
    let first = SourcePosition(page: 0, offset: 0)
    reader.display.observeOriginalPage(first, from: focus) { Issue.record("Page turn failed") }
    try #require(reader.display.hasPendingOriginalPosition && reader.changes.notice == .available)

    // View Update is already visible. One press should review the new page.
    let review = try #require(reader.acceptChange())
    await review.value
    await reader.display.waitForOriginalPosition()
    #expect(reader.display.reading?.anchor == first && reader.display.reading?.revision == original.revision)
    #expect(reader.changes.notice == .choose(.missing(section: nil)))
    #expect(reader.problem == nil && !reader.isOpening)
    #expect(reader.display.progress.status == .saved)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func localReviewDropsAnImmediateReviewAfterAnotherTurnOrCancellation(cancel: Bool) async throws {
    let fixture = try await ReviewFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    try await reader.display.setMode(.original)
    let original = try #require(reader.display.reading)
    let focus = try #require(reader.display.focus)
    _ = try await fixture.reviewDuplicate()
    let first = SourcePosition(page: 0, offset: 0)
    let last = SourcePosition(page: 3, offset: 0)
    reader.display.observeOriginalPage(first, from: focus) { Issue.record("Page turn failed") }
    let review = try #require(reader.acceptChange())
    if cancel {
        reader.cancelOpen()
    } else {
        reader.display.observeOriginalPage(last, from: focus) { Issue.record("Next page turn failed") }
    }
    await review.value
    await reader.display.waitForOriginalPosition()
    #expect(reader.display.reading?.anchor == (cancel ? first : last))
    #expect(reader.display.reading?.revision == original.revision && reader.changes.notice == .available)
    #expect(reader.problem == nil && !reader.isOpening)
}

@Test(.readerFixture) @MainActor
func localReviewRechecksAQueuedMatchAfterANewSelectionAtTheSameAnchor() async throws {
    let fixture = try await ReviewFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let original = try #require(reader.display.reading)
    let focus = try #require(reader.display.focus)
    let target = try await fixture.reviewDuplicate()
    let pending = try #require(reader.acceptChange(.match(target)))
    let selected = try reader.display.selectInReader(original.anchor, from: focus)
    await pending.value
    #expect(reader.display.focus?.id == selected.id && reader.display.reading?.anchor == original.anchor)
    #expect(reader.display.reading?.revision == original.revision)
    #expect(reader.changes.notice == .available && reader.problem == nil)
}

@Test @MainActor
func localReviewRejectsBrokenFilesThenSurfacesANewerOfferAfterLater() async throws {
    let fixture = try await ReviewFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let before = try #require(reader.display.reading?.revision)
    try fixture.replace(Data([0]))
    await reader.changes.check()?.value
    #expect(reader.changes.notice == .unavailable && reader.acceptChange() == nil)
    try fixture.replace(ReferenceManual.pdf(.inserted))
    await reader.changes.check()?.value
    reader.changes.later()
    #expect(reader.changes.notice == .later)
    try fixture.replace(ReferenceManual.pdf(.duplicated))
    await reader.changes.check()?.value
    #expect(reader.changes.notice == .available && reader.display.reading?.revision == before)
    try FileManager.default.removeItem(at: fixture.file)
    await reader.changes.check()?.value
    #expect(reader.changes.notice == .removed && reader.acceptChange() == nil)
    #expect(reader.display.reading?.revision == before)
}

@Test @MainActor
func localReviewClearsPrivateOffersAndIgnoresDelayedChecksAfterLock() async throws {
    let fixture = try await ReviewFixture(scope: .protected)
    defer { fixture.remove() }
    let reader = fixture.reader
    try fixture.replace(ReferenceManual.pdf(.inserted))
    await reader.changes.check()?.value
    #expect(reader.changes.notice == .available)
    let late = reader.changes.check()
    reader.session.lock()
    #expect(!reader.changes.isMonitoring && !reader.changes.isChecking)
    #expect(reader.changes.notice == .none && reader.acceptChange() == nil)
    await late?.value
    #expect(reader.changes.notice == .none && reader.changes.check() == nil)
}

@Test @MainActor
func localReviewOnReturnDoesNotReplaceAnActiveCheck() async throws {
    let fixture = try await ReviewFixture()
    defer { fixture.remove() }
    let review = fixture.reader.changes
    let active = try #require(review.check())
    #expect(review.isChecking)
    #expect(review.checkOnReturn() == nil)
    await active.value
    #expect(!review.isChecking && review.notice == .none)
}

@Test @MainActor
func localReviewOnReturnChecksAnUncoordinatedEditAndPreservesDeferral() async throws {
    let fixture = try await ReviewFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let before = try #require(reader.display.reading?.revision)
    let review = reader.changes
    // Exercise the foreground fallback when no presenter event is delivered.
    func registeredPresenters() -> [LocalPresenter] {
        NSFileCoordinator.filePresenters.compactMap { $0 as? LocalPresenter }
            .filter { $0.presentedItemURL == fixture.file }
    }
    let presenter = try #require(registeredPresenters().first)
    NSFileCoordinator.removeFilePresenter(presenter)
    defer {
        NSFileCoordinator.addFilePresenter(presenter)
        reader.close()
        #expect(review.checkOnReturn() == nil)
    }
    try #require(registeredPresenters().isEmpty)
    try #require(review.isMonitoring)
    #expect(await review.checkOnReturn()?.value == false)
    try ReferenceManual.pdf(.inserted).write(to: fixture.file, options: .atomic)
    #expect(await review.checkOnReturn()?.value == true)
    #expect(review.notice == .available)
    review.later()
    #expect(await review.checkOnReturn()?.value == false)
    #expect(review.notice == .later)
    try ReferenceManual.pdf(.duplicated).write(to: fixture.file)
    #expect(await review.checkOnReturn()?.value == true)
    #expect(review.notice == .available)
    #expect(reader.display.reading?.revision == before)
    try FileManager.default.removeItem(at: fixture.file)
    #expect(await review.checkOnReturn()?.value == true)
    #expect(review.notice == .removed)
    #expect(await review.checkOnReturn()?.value == false)
    try ReferenceManual.pdf(.original).write(to: fixture.file)
    #expect(await review.checkOnReturn()?.value == true)
    #expect(review.notice == .none)
}

@Test @MainActor
func localReviewOnReturnDoesNotCheckAPrivateFileAfterRevocation() async throws {
    let fixture = try await ReviewFixture(scope: .protected)
    defer { fixture.remove() }
    let reader = fixture.reader
    try ReferenceManual.pdf(.inserted).write(to: fixture.file)
    let pending = reader.changes.checkOnReturn()
    let check = try #require(pending)
    reader.session.lock()
    #expect(await check.value == false)
    let denied = reader.changes.checkOnReturn() == nil
    #expect(denied)
    #expect(reader.changes.notice == .none)
}

private enum LateAction: CaseIterable, Sendable {
    case cancel, drop, anotherOpen, lock
}

@Test(arguments: LateAction.allCases) @MainActor
private func committedReplacementRemainsVisibleAfterLateInput(_ action: LateAction) async throws {
    let blocked = OSAllocatedUnfairLock(initialState: false)
    let resume = DispatchSemaphore(value: 0)
    defer { resume.signal() }
    let fixture = try await ReviewFixture(scope: action == .lock ? .protected : .ordinary) { phase in
        if phase == .committedActivation {
            blocked.withLock { $0 = true }
            #expect(resume.wait(timeout: .now() + 6) == .success)
        }
    }
    defer { fixture.remove() }
    let reader = fixture.reader
    await reader.remember()?.value
    let document = try #require(reader.display.progress.document)
    try fixture.replace(ReferenceManual.pdf(.inserted))
    await reader.changes.check()?.value
    let revision = try #require(reader.changes.offer?.id)
    let accepting = try #require(reader.acceptChange())
    let deadline = ContinuousClock.now.advanced(by: .seconds(4))
    while !blocked.withLock({ $0 }) {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(5))
    }
    let missing = fixture.directory.appending(component: "Missing.pdf")
    var pending: Task<Void, Never>?
    #expect(throws: ReadingError.stale) {
        _ = try reader.session.prepareBookmark(in: fixture.store)
    }
    switch action {
    case .cancel: reader.cancelOpen()
    case .drop:
        let item = NSItemProvider(object: missing as NSURL)
        #expect(!reader.acceptFileDrop([item]))
    case .anotherOpen:
        pending = reader.openFile(missing)
        #expect(!reader.acceptFileDrop([NSItemProvider(object: missing as NSURL)]))
    case .lock:
        pending = reader.openFile(missing)
        reader.session.lock()
        #expect(reader.display.reading == nil && !reader.changes.isMonitoring)
        #expect(throws: ReadingError.locked) { _ = try reader.session.perform(.copy) }
    }
    resume.signal()
    await accepting.value
    await pending?.value
    #expect(!reader.isOpening)
    if action == .lock {
        #expect(reader.display.reading == nil && reader.session.isLocked)
        #expect(!reader.changes.isMonitoring && reader.display.progress.status == .inactive)
        return
    }
    #expect(reader.problem == (action == .anotherOpen ? .missing : nil))
    #expect(try reader.session.perform(.inspect).revision == revision)
    #expect(reader.display.reading?.revision == revision)
    #expect(reader.display.reading?.anchor.page == 2 && reader.display.slice != nil)
    #expect(reader.display.progress.document == document && reader.display.progress.status == .saved)
    #expect(reader.changes.isMonitoring && reader.changes.notice == .none)
    let fresh = LibraryStore(root: fixture.directory.appending(component: "store"), scope: .ordinary)
    let next = WindowSession(scope: .ordinary)
    defer { next.close() }
    let cold = try await next.reopenLocal(document, from: fresh, using: LocalFiles())
    #expect(cold.revision == revision && cold.anchor.page == 2)
}
