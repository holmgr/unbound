import CryptoKit
import Foundation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore
@testable import UnboundRendering

@MainActor private final class BookmarkOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@MainActor private final class BookmarkReaders {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let file: URL
    let other: URL
    let root: URL
    let store: LibraryStore
    let first: ReaderWindow
    let second: ReaderWindow

    init(
        _ scope: Protection = .ordinary,
        checkpoint: @escaping @Sendable (StorageCheckpoint) -> Void = { _ in }
    ) async throws {
        file = directory.appending(component: "Gauge.pdf")
        other = directory.appending(component: "North.pdf")
        root = directory.appending(component: "library")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try ReferenceManual.pdf(.original).write(to: file)
        try ReferenceManual.pdf(.inserted).write(to: other)
        store = LibraryStore(root: root, scope: scope, now: { Date() }, checkpoint: checkpoint)
        let owner = BookmarkOwner()
        first = ReaderWindow(session: WindowSession(scope: scope, authenticator: owner), store: store)
        second = ReaderWindow(session: WindowSession(scope: scope, authenticator: owner), store: store)
        for reader in [first, second] {
            if scope == .protected { try await reader.session.unlock() }
            reader.checkFocus { true }
        }
    }

    func close() {
        first.close()
        second.close()
        try? FileManager.default.removeItem(at: directory)
    }

    func waitForList(_ count: Int) async throws {
        let until = ContinuousClock.now.advanced(by: .seconds(3))
        while second.bookmarks.state != .ready || second.bookmarks.entries.count != count {
            guard ContinuousClock.now < until else { throw TransportFailure.timedOut }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

@Test(arguments: [Protection.ordinary, .protected]) @MainActor
func readerBookmarksRequireFileConsentBeforeSavingAndAllowOnlyTheirOwnCommands(scope: Protection) async throws
{
    let pair = try await BookmarkReaders(scope)
    defer { pair.close() }
    let reader = pair.first
    #expect(!reader.canShowBookmarks && reader.addBookmark() == nil)
    await reader.openFile(pair.file).value
    try await reader.display.go(to: 1)
    let before = try #require(reader.display.reading)
    #expect(reader.canShowBookmarks)
    await reader.addBookmark()?.value
    let token = try #require(reader.bookmarks.id)
    #expect(reader.bookmarks.state == .permission && reader.rememberedDocument == nil)
    #expect(!reader.canPresentFilePanel && !reader.canReceiveDrop && !reader.canEnterLink)
    #expect(!reader.canShowBookmarks && !reader.canShowPreviousVersions && !reader.canRemember)
    #expect(reader.remember() == nil && reader.showBookmarks() == nil)
    reader.showLibrary()
    #expect(reader.libraryID == nil && reader.rememberAndBookmark(from: UUID()) == nil)
    await reader.openFile(pair.other).value
    #expect(reader.display.reading?.document == before.document && reader.rememberedDocument == nil)
    let save = try #require(reader.rememberAndBookmark(from: token))
    #expect(reader.hasPendingWrites)
    #expect(await reader.finishWrites())
    await save.value
    #expect(!reader.hasPendingWrites && reader.rememberedDocument == before.document)
    #expect(reader.bookmarks.entries.first?.position == before.anchor)
    #expect(reader.requestRemoval(before.document) == nil)
    #expect(reader.bookmarks.dismiss(token))
    try await reader.display.go(to: 3)
    #expect(await reader.finishWrites())
    await reader.showBookmarks()?.value
    let review = try #require(reader.bookmarks.id)
    let entry = try #require(reader.bookmarks.entries.first)
    await reader.bookmarks.visit(entry, from: review)?.value
    #expect(reader.display.reading?.anchor == before.anchor)
    #expect(await reader.finishWrites())
    await pair.second.reopenLocal(before.document).value
    #expect(pair.second.display.reading?.anchor == before.anchor)
}

@Test(arguments: [Protection.ordinary, .protected]) @MainActor
func readerBookmarksRefreshAnOpenListWithoutMovingTheOtherWindow(scope: Protection) async throws {
    let pair = try await BookmarkReaders(scope)
    defer { pair.close() }
    let first = pair.first
    let second = pair.second
    await first.openFile(pair.file).value
    await first.remember()?.value
    let document = try #require(first.rememberedDocument)
    await second.reopenLocal(document).value
    await second.showBookmarks()?.value
    let token = try #require(second.bookmarks.id)
    #expect(second.bookmarks.entries.isEmpty)
    let before = try #require(second.display.focus)
    try await first.display.go(to: 1)
    await first.addBookmark()?.value
    try await pair.waitForList(1)
    #expect(second.bookmarks.id == token && second.display.focus?.id == before.id)
    let entry = try #require(second.bookmarks.entries.first)
    await first.showBookmarks()?.value
    let approval = try #require(first.bookmarks.id)
    let item = try #require(first.bookmarks.entries.first)
    #expect(first.bookmarks.requestRemoval(item, from: approval))
    guard case .confirmRemoval(let question) = first.bookmarks.state else {
        Issue.record("Missing confirmation")
        return
    }
    await first.bookmarks.confirmRemoval(question, from: approval)?.value
    try await pair.waitForList(0)
    #expect(second.bookmarks.visit(entry, from: token) == nil)
    #expect(second.display.focus?.id == before.id)
    #expect(first.bookmarks.dismiss(approval))
    if scope == .protected { second.session.lock() } else { second.close() }
    await first.addBookmark()?.value
    #expect(second.bookmarks.id == nil && second.bookmarks.entries.isEmpty)
}

@Test @MainActor
func readerBookmarksBlockReplacementOnFailedWriteAndRetryDuringClose() async throws {
    let pair = try await BookmarkReaders()
    defer { pair.close() }
    // An unused peer's registration refresh could recreate the directory
    // between moving the library and installing the write blocker.
    pair.second.close()
    let reader = pair.first
    await reader.openFile(pair.file).value
    await reader.remember()?.value
    let id = try #require(reader.rememberedDocument)
    let aside = pair.directory.appending(component: "aside")
    try FileManager.default.moveItem(at: pair.root, to: aside)
    try Data([1]).write(to: pair.root)
    await reader.addBookmark()?.value
    #expect(reader.hasPendingWrites && reader.bookmarks.state == .failed(.save))
    #expect(await !reader.finishWrites())
    await reader.openFile(pair.other).value
    #expect(reader.display.reading?.document == id)
    try FileManager.default.removeItem(at: pair.root)
    try FileManager.default.moveItem(at: aside, to: pair.root)
    reader.retryWrite()
    #expect(await reader.finishWrites())
    #expect(!reader.hasPendingWrites && reader.bookmarks.entries.count == 1)
    let token = try #require(reader.bookmarks.id)
    #expect(reader.bookmarks.dismiss(token))
    await reader.openFile(pair.other).value
    #expect(reader.display.reading?.document != id && reader.bookmarks.feedback == nil)
    await reader.reopenLocal(id).value
    #expect(try await reader.session.bookmarks(in: pair.store).count == 1)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerBookmarkExcerptsLeaveThePanelOnDismissalLockOrRestrictiveRevalidation(scope: Protection)
    async throws
{
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(root: directory, scope: scope)
    let server = try await ReaderFixture.publisher([
        .init(200, headers: ["ETag": "\"first\""], body: ReferenceManual.pdf(.original)),
        .init(304, headers: ["Cache-Control": "no-cache"]),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let reader = ReaderWindow(
        session: WindowSession(scope: scope, authenticator: BookmarkOwner()), client: client)
    defer { reader.close() }
    if scope == .protected { try await reader.session.unlock() }
    let draft = try #require(reader.enterLink("https://manuals.example.com/current"))
    try draft.choose(.manualOnly)
    await reader.submitLink(draft)?.value
    let reading = try #require(reader.display.reading)
    try await reader.display.go(to: 1)
    let focus = try #require(reader.display.focus)
    try await reader.display.follow(SourcePosition(page: 1, offset: 334), from: focus)
    await reader.addBookmark()?.value
    let panel = reader.bookmarks
    await reader.showBookmarks()?.value
    let entry = try #require(panel.entries.first)
    let visible = panel.excerpt(for: entry) == "Compare the two readings before you leave."
    #expect(visible)
    let token = try #require(panel.id)
    #expect(panel.dismiss(token))
    #expect(panel.excerpt(for: entry) == nil)
    if scope == .protected {
        await reader.showBookmarks()?.value
        reader.session.lock()
        #expect(panel.entries.isEmpty && panel.excerpt(for: entry) == nil)
        try await reader.session.unlock()
        await reader.reopenLinked(reading.document)?.value
    }
    await reader.showBookmarks()?.value
    let current = try #require(panel.entries.first)
    #expect(panel.excerpt(for: current) != nil)
    if scope == .protected { #expect(panel.excerpt(for: entry) == nil) }
    _ = try await client.check(reading.document, permit: reader.session.permit())
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while panel.state == .loading {
        guard ContinuousClock.now < deadline else { throw TransportFailure.timedOut }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(panel.state == .ready && panel.entries.count == 1)
    #expect(panel.excerpt(for: current) == nil)
    #expect(panel.entries.first?.position == SourcePosition(page: 1, offset: 334))
    #expect(server.requests.count == 2)
}

@Test @MainActor
func readerBookmarkFailurePreservesTheRequestedFileUntilExplicitDiscard() async throws {
    let pair = try await BookmarkReaders()
    defer { pair.close() }
    // Keep the synthetic storage failure isolated from peer catalog reads.
    pair.second.close()
    let reader = pair.first
    await reader.openFile(pair.file).value
    await reader.remember()?.value
    let id = try #require(reader.rememberedDocument)
    let aside = pair.directory.appending(component: "aside")
    try FileManager.default.moveItem(at: pair.root, to: aside)
    try Data([1]).write(to: pair.root)
    await reader.addBookmark()?.value
    await reader.openFile(pair.other).value
    let token = try #require(reader.bookmarks.id)
    #expect(reader.problem == .bookmark && reader.canRetry && !reader.bookmarks.dismiss(token))
    await reader.retry()?.value
    #expect(reader.canRetry && reader.display.reading?.document == id)
    try FileManager.default.removeItem(at: pair.root)
    try FileManager.default.moveItem(at: aside, to: pair.root)
    #expect(reader.bookmarks.dismiss(token, discardFailedEdit: true))
    await reader.retry()?.value
    #expect(reader.display.fileName == "North.pdf" && !reader.hasPendingWrites)
    await reader.reopenLocal(id).value
    #expect(try await reader.session.bookmarks(in: pair.store).isEmpty)
}

@Test(arguments: [false, true]) @MainActor
func readerBookmarkCommitStillRefreshesOtherReadersWhenTheWriterLocks(confirming: Bool) async throws {
    let permit = OSAllocatedUnfairLock<SessionPermit?>(initialState: nil)
    let pair = try await BookmarkReaders(.protected) { checkpoint in
        if checkpoint == .committedBookmarks { permit.withLock { $0?.revoke() } }
    }
    defer { pair.close() }
    let writer = pair.first
    let observer = pair.second
    await writer.openFile(pair.file).value
    await writer.remember()?.value
    await writer.addBookmark()?.value
    let document = try #require(writer.rememberedDocument)
    await observer.reopenLocal(document).value
    await observer.showBookmarks()?.value
    let focus = try #require(observer.display.focus)
    let token = try #require(observer.bookmarks.id)
    let entry = try #require(observer.bookmarks.entries.first)
    if confirming { try #require(observer.bookmarks.requestRemoval(entry, from: token)) }
    let mark = try #require(try await writer.session.bookmarks(in: pair.store).first)
    let grant = try writer.session.permit()
    permit.withLock { $0 = grant }
    await #expect(throws: ReadingError.stale) {
        try await writer.session.removeBookmark(mark, in: pair.store)
    }
    writer.session.lock()
    #expect(try await observer.session.bookmarks(in: pair.store).isEmpty)
    if confirming { try #require(observer.bookmarks.back(from: token)) }
    try await pair.waitForList(0)
    #expect(observer.display.focus?.id == focus.id && observer.bookmarks.id == token)
    #expect(observer.bookmarks.visit(entry, from: token) == nil)
}

private enum BookmarkRestriction: CaseIterable, Sendable {
    case displayed, earlier, validation
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], BookmarkRestriction.allCases) @MainActor
private func publisherWithdrawalTakesEffectInAnOpenBookmarkPanel(
    scope: Protection, restriction: BookmarkRestriction
) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let recorded = AsyncStream.makeStream(of: StorageCheckpoint.self)
    let resume = DispatchSemaphore(value: 0)
    let checkpoint: StorageCheckpoint =
        restriction == .validation ? .authorizedRestriction : .journaledWithdrawal
    let store = LibraryStore(
        root: directory, scope: scope, now: { Date() },
        checkpoint: { point in
            guard point == checkpoint else { return }
            recorded.continuation.yield(point)
            #expect(resume.wait(timeout: .now() + 5) == .success)
        })
    var responses: [LocalPublisher.Reply] = [
        .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original))
    ]
    if restriction == .earlier {
        responses.append(.init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted)))
        responses.append(
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.original)))
    } else {
        responses.append(
            .init(304, headers: ["Cache-Control": restriction == .validation ? "no-cache" : "no-store"]))
    }
    let server = try await ReaderFixture.publisher(responses)
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let owner = BookmarkOwner()
    let reader = ReaderWindow(session: WindowSession(scope: scope, authenticator: owner), client: client)
    let peer = ReaderWindow(session: WindowSession(scope: scope, authenticator: owner), client: client)
    defer {
        peer.close()
        reader.close()
    }
    if scope == .protected {
        try await reader.session.unlock()
        try await peer.session.unlock()
    }
    let draft = try #require(reader.enterLink("https://manuals.example.com/current"))
    try draft.choose(.manualOnly)
    try await #require(reader.submitLink(draft)).value
    try await reader.display.go(to: 1)
    let focus = try #require(reader.display.focus)
    try await reader.display.follow(SourcePosition(page: 1, offset: 334), from: focus)
    try await #require(reader.addBookmark()).value
    if restriction == .earlier {
        await reader.link.inspect()?.value
        try await #require(reader.link.check()).value
        let update = try #require(reader.versions.update)
        try await #require(reader.acceptUpdate(update)).value
        try #require(reader.display.reading?.revision == update.id)
        try await #require(reader.addBookmark()).value
    }
    try await #require(reader.link.inspect()).value
    let reading = try #require(reader.display.reading)
    try await #require(reader.showBookmarks()).value
    let panel = reader.bookmarks
    let current = try #require(panel.entries.first { $0.isCurrentVersion })
    let original = try #require(panel.entries.first { restriction != .earlier || !$0.isCurrentVersion })
    try #require(panel.excerpt(for: original) != nil && panel.excerpt(for: current) != nil)
    try #require(reader.allowsBookmarksOnDisplayedVersion && reader.link.item?.canPin == true)
    try await #require(peer.reopenLinked(reading.document)).value
    try await #require(peer.link.inspect()).value
    try #require(peer.display.reading?.revision == reading.revision && peer.canAddBookmark)

    let change = Task {
        defer { recorded.continuation.finish() }
        _ = try await client.check(reading.document, permit: reader.session.permit())
    }
    defer { change.cancel() }
    var seen = 0
    for await _ in recorded.stream {
        defer { resume.signal() }
        seen += 1
        #expect(panel.excerpt(for: original) == nil)
        #expect((panel.excerpt(for: current) != nil) == (restriction == .earlier))
        #expect(original.position == SourcePosition(page: 1, offset: 334))
        #expect(reader.display.reading?.anchor == reading.anchor)
        #expect(panel.state == .ready)
        // A no-cache response may still keep opaque coordinates. No-store
        // on this exact revision forbids adding another bookmark.
        let allowed = restriction != .displayed
        #expect(reader.allowsBookmarksOnDisplayedVersion == allowed)
        #expect(peer.canShowBookmarks == allowed && peer.canAddBookmark == allowed)
        if !allowed {
            #expect(peer.addBookmark() == nil && peer.showBookmarks() == nil)
            #expect(!peer.hasPendingWrites)
        }
    }
    try await change.value
    #expect(seen == 1)
    try await #require(reader.link.inspect()).value
    #expect(reader.allowsBookmarksOnDisplayedVersion == (restriction != .displayed))
    #expect(panel.excerpt(for: original) == nil)
    #expect(server.requests.count == responses.count)
}

private enum BookmarkInterruption: CaseIterable { case lock, idle, dismiss, remove }

@Test(.readerFixture, arguments: BookmarkInterruption.allCases) @MainActor
private func aBookmarkVisitRechecksThePanelAfterSamplingFocus(_ event: BookmarkInterruption) async throws {
    let pair = try await BookmarkReaders(.protected)
    defer { pair.close() }
    let reader = pair.first
    reader.session.lock()
    let clock = FixtureWindowClock()
    let policy = WindowProtection(session: reader.session, clock: clock, visible: { true }, cover: {})
    let protection = try #require(policy)
    await protection.unlock()?.value
    await reader.openFile(pair.file).value
    try await #require(reader.remember()).value
    try await #require(reader.addBookmark()).value
    try await reader.display.go(to: 1)
    try #require(await reader.finishWrites())
    let saved = try reader.session.perform(.read)
    try await #require(reader.showBookmarks()).value
    let panel = reader.bookmarks
    let token = try #require(panel.id)
    let mark = try #require(panel.entries.first)
    try #require(mark.position?.page != saved.anchor.page)
    var sampled = 0
    reader.checkFocus {
        sampled += 1
        switch event {
        case .lock: protection.lock()
        case .idle: clock.advance(.seconds(300), deliver: false)
        case .dismiss: _ = panel.dismiss(token)
        case .remove: _ = panel.requestRemoval(mark, from: token)
        }
        return true
    }
    let submitted = panel.visit(mark, from: token)
    reader.checkFocus { true }
    await submitted?.value
    try #require(sampled == 1)
    #expect(submitted == nil)
    switch event {
    case .lock, .idle:
        try #require(reader.session.isLocked)
        await protection.unlock()?.value
        #expect(panel.id == nil && panel.state == .idle && panel.target == nil)
        #expect(reader.canPresentFilePanel)
        await reader.reopenLocal(saved.document).value
    case .dismiss:
        #expect(panel.id == nil && panel.state == .idle)
    case .remove:
        guard case .confirmRemoval = panel.state else {
            Issue.record("The newer removal choice was lost")
            return
        }
        #expect(panel.id == token && panel.target?.id == mark.id)
    }
    #expect(reader.display.reading?.anchor == saved.anchor)
}
