import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func personalBookmarksSurviveColdOpenAndOnlyForgetWithTheRememberedPDF(scope: Protection) async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = source.root.appending(component: "Gauge.pdf")
    let marker = UUID()
    let bytes = ReferenceManual.pdf(.original, sentinel: marker)
    try bytes.write(to: file)
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let files = LocalFiles()
    let owner = StorageOwner()
    let reader = WindowSession(scope: scope, authenticator: owner)
    defer { reader.close() }
    if scope == .protected { try await reader.unlock() }
    try await reader.openFile(file, using: files)
    await #expect(throws: ReadingError.restricted) { try await reader.addBookmark(in: store) }
    #expect(space.files.isEmpty)
    let id = try await reader.rememberLocal(in: store, using: files)
    #expect(try await reader.bookmarks(in: store).isEmpty)
    let point = SourcePosition(page: 1, offset: 334)
    try await reader.showPage(point.page, at: point)
    let first = try await reader.addBookmark(in: store)
    #expect(first.isCurrentVersion && first.position == point && first.savedAt == dates.now)
    dates.advance(12)
    let repeated = try await reader.addBookmark(in: store)
    #expect(repeated.id == first.id && repeated.savedAt == first.savedAt)
    try await reader.showPage(3)
    let second = try await reader.addBookmark(in: store)
    let created = try await reader.bookmarks(in: store)
    #expect(created.map(\.id) == [second.id, first.id])
    reader.close()
    #expect(first.position == nil && first.savedAt == nil && !first.isCurrentVersion)
    if scope == .protected {
        let hidden = try !MarkerCheck(marker).detectsFiles(in: space.root)
        #expect(hidden)
    }
    let cold = LibraryStore(root: space.root, scope: scope)
    let next = WindowSession(scope: scope, authenticator: owner)
    defer { next.close() }
    if scope == .protected { try await next.unlock() }
    let reopened = try await next.reopenLocal(id, from: cold, using: files)
    #expect(reopened.anchor.page == 0)
    let restored = try await next.bookmarks(in: cold)
    #expect(restored.map(\.id) == [second.id, first.id])
    #expect(restored.last?.position == point)
    await #expect(throws: ReadingError.stale) { try await next.removeBookmark(first, in: cold) }
    let current = try #require(restored.first)
    try await next.removeBookmark(current, in: cold)
    #expect(try await next.bookmarks(in: cold).map(\.id) == [first.id])
    try await next.confirmRemoval(next.reviewLocalRemoval(id, in: cold))
    #expect(try await cold.recover(permit: next.permit()).interrupted == 0)
    #expect(try Data(contentsOf: file) == bytes)
    let hasText = try space.files.contains {
        try Data(contentsOf: $0).range(of: Data("Compare the two readings".utf8)) != nil
    }
    #expect(!hasText)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func personalBookmarksMergeTwoWindowsAndRejectForeignAndStaleActions(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let other = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    try await p.manager.openSaved(p.first.id, from: other)
    try await p.manager.showPage(3)
    await #expect(throws: ReadingError.restricted) { try await p.reader.addBookmark(in: other) }
    async let left = p.reader.addBookmark(in: p.store)
    async let right = p.manager.addBookmark(in: other)
    let (a, b) = try await (left, right)
    #expect(a.id != b.id && a.position == SourcePosition(page: 1, offset: 334))
    #expect(b.position?.page == 3)
    let all = try await p.reader.bookmarks(in: p.store)
    #expect(Set(all.map(\.id)) == [a.id, b.id])
    await #expect(throws: ReadingError.stale) { try await p.reader.removeBookmark(b, in: p.store) }
    if scope == .protected {
        p.reader.lock()
        #expect(a.position == nil && a.savedAt == nil && !a.isCurrentVersion)
        #expect(b.position?.page == 3)
        await #expect(throws: ReadingError.locked) { try await p.reader.bookmarks(in: p.store) }
        try await p.reader.unlock()
    }
    try await p.reader.openSaved(p.first.id, from: p.store)
    await #expect(throws: ReadingError.stale) { try await p.reader.removeBookmark(a, in: p.store) }
    let seen = try #require(try await p.reader.bookmarks(in: p.store).first { $0.id == b.id })
    try await p.manager.removeBookmark(b, in: other)
    let fresh = try await p.manager.addBookmark(in: other)
    #expect(fresh.id != b.id)
    await #expect(throws: ReadingError.stale) { try await p.reader.removeBookmark(seen, in: p.store) }
    #expect(Set(try await p.reader.bookmarks(in: p.store).map(\.id)) == [a.id, fresh.id])
    #expect(try await p.store.recover(permit: p.permit).interrupted == 0)
}

@Test(
    .libraryFixture, arguments: ["no-store", "no-cache", "must-revalidate"],
    [Protection.ordinary, .protected])
@MainActor
func personalBookmarksDiscardTheQuoteButKeepTheReadersLocationOnWithdrawal(policy: String, scope: Protection)
    async throws
{
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let saved = try await p.reader.addBookmark(in: p.store)
    let attempt = try await p.store.prepareRefresh(p.first.id, permit: p.permit)
    p.dates.advance(30)
    _ = try await p.store.validateFixture(attempt, dates: p.dates, headers: ["Cache-Control": policy])
    let kept = try await p.reader.bookmarks(in: p.store)
    #expect(kept.count == 1 && kept.first?.id == saved.id && kept.first?.position == saved.position)
    let filesOnDisk = await p.store.files
    try CatalogDatabase.transaction(filesOnDisk, .read, permit: p.permit) { db in
        let progress = try #require(try db.document(p.first.id).history?.focused[p.first.revision])
        let mark = try #require(try db.storedBookmarks(p.first.id)?.entries.first)
        #expect(progress.passage == progress.passage.coordinatesOnly())
        #expect(mark.passage == mark.passage.coordinatesOnly())
    }
    try await p.reader.showPage(3)
    if policy == "no-store" {
        await #expect(throws: ReadingError.restricted) { try await p.reader.addBookmark(in: p.store) }
    } else {
        try await p.reader.addBookmark(in: p.store)
        #expect(try await p.reader.bookmarks(in: p.store).count == 2)
    }
    let files = p.space.files.filter { $0.lastPathComponent.hasPrefix("catalog.sqlite") }
    let containsQuote = try files.contains {
        try Data(contentsOf: $0).range(of: Data("Compare the two readings".utf8)) != nil
    }
    #expect(!containsQuote)
    try await p.reader.removeBookmark(saved, in: p.store)
    #expect(try await p.reader.bookmarks(in: p.store).allSatisfy { $0.id != saved.id })
}

@Test(.libraryFixture) @MainActor
func personalBookmarksSurviveDownloadRemovalButDisappearWhenTheLinkIsForgotten() async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    let saved = try await p.reader.addBookmark(in: p.store)
    p.reader.close()
    let entry = try #require(try await p.store.linkedItems(permit: p.permit).first)
    let remove = try await p.manager.reviewRemoval(.download, of: entry, in: p.store)
    try await p.manager.confirmRemoval(remove)
    #expect(try await p.store.recover(permit: p.permit).interrupted == 0)
    p.dates.advance(45)
    _ = try await p.store.refreshManual(
        p.first.id, .original, response: p.dates.response("public"), permit: p.permit)
    try await p.manager.openSaved(p.first.id, from: p.store)
    let restored = try await p.manager.bookmarks(in: p.store)
    #expect(restored.map(\.id) == [saved.id] && restored.first?.isCurrentVersion == true)
    p.manager.close()
    let cleaner = WindowSession(scope: .ordinary)
    defer { cleaner.close() }
    let authorized = try #require(try await p.store.linkedItems(permit: cleaner.permit()).first)
    let review = try await cleaner.reviewRemoval(.link, of: authorized, in: p.store)
    try await cleaner.confirmRemoval(review)
    #expect(try await p.store.recover(permit: cleaner.permit()).interrupted == 0)
    let text = try p.space.files.contains {
        try Data(contentsOf: $0).range(of: Data("Compare the two readings".utf8)) != nil
    }
    #expect(!text)
}

@Test(
    .libraryFixture, arguments: [StorageCheckpoint.willCommitBookmarks, .committedBookmarks], [true, false])
@MainActor
func personalBookmarkLockKeepsTheLastCommitAndWarnsOnlyForAnUnfinishedEdit(
    stop: StorageCheckpoint, adding: Bool
) async throws {
    let p = try await HistoryLibrary(.protected)
    defer { p.close() }
    let prior = try await p.reader.addBookmark(in: p.store)
    let grant = p.permit
    let store = LibraryStore(
        root: p.space.root, scope: .protected, now: { Date() },
        checkpoint: { boundary in
            if boundary == stop { grant.revoke() }
        })
    try await p.manager.openSaved(p.first.id, from: store)
    let first = try #require(try await p.manager.bookmarks(in: store).first)
    try await p.manager.showPage(3)
    await #expect(throws: ReadingError.stale) {
        if adding {
            try await p.manager.addBookmark(in: store)
        } else {
            try await p.manager.removeBookmark(first, in: store)
        }
    }
    p.manager.lock()
    #expect(first.position == nil)
    try await p.manager.unlock()
    let cold = LibraryStore(root: p.space.root, scope: .protected)
    try await p.manager.openSaved(p.first.id, from: cold)
    let restored = try await p.manager.bookmarks(in: cold)
    let notice = try await p.manager.interruptions(in: cold)
    if stop == .willCommitBookmarks {
        #expect(restored.map(\.id) == [prior.id])
        let warning = try #require(notice)
        try await p.manager.acknowledge(warning)
    } else {
        #expect(restored.count == (adding ? 2 : 0))
        #expect(notice == nil)
    }
    #expect(try await p.manager.interruptions(in: cold) == nil)
}

@Test(.libraryFixture) @MainActor
func personalBookmarkAddedAfterReviewPreventsAnOlderConfirmationFromDeletingIt() async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    let entry = try #require(try await p.store.linkedItems(permit: p.permit).first)
    let review = try await p.manager.reviewRemoval(.link, of: entry, in: p.store)
    let mark = try await p.reader.addBookmark(in: p.store)
    p.reader.close()
    await #expect(throws: ReadingError.stale) { try await p.manager.confirmRemoval(review) }
    try await p.manager.openSaved(p.first.id, from: p.store)
    #expect(try await p.manager.bookmarks(in: p.store).map(\.id) == [mark.id])
}

@Test(.libraryFixture) @MainActor
func personalBookmarkRecoveryRejectsWrongRoleDuplicatePositionsAndBrokenProvenanceBeforeCleanup() async throws
{
    let p = try await HistoryLibrary(.protected)
    defer { p.close() }
    try await p.reader.addBookmark(in: p.store)
    let files = await p.store.files
    let id = p.first.id
    let orphan = files.path(UUID(), staged: false)
    try Data([0]).write(to: orphan)
    let stored = try CatalogDatabase.transaction(files, .read, permit: p.permit) { db in
        try #require(try db.storedBookmarks(id))
    }
    let entry = try #require(stored.entries.first)
    let textPresent = entry.passage.quote?.contains("Compare the two readings") == true
    #expect(textPresent)
    let hidden = try p.space.files.allSatisfy {
        try Data(contentsOf: $0).range(of: Data("Compare the two readings".utf8)) == nil
    }
    #expect(hidden)
    let duplicate = StoredBookmark(
        id: UUID(), revision: entry.revision, savedAt: p.dates.now, passage: entry.passage)
    let missing = StoredBookmark(id: UUID(), revision: UUID(), savedAt: p.dates.now, passage: entry.passage)
    for bad in [
        StoredBookmarks(source: .linked(id), entries: [entry, duplicate]),
        StoredBookmarks(source: .linked(id), entries: [missing]),
        StoredBookmarks(source: .linked(UUID()), entries: [entry]),
    ] {
        try CatalogDatabase.transaction(files, .write, permit: p.permit) { db in
            try db.put(JSONEncoder().encode(bad), id: id, kind: .bookmarks)
        }
        await #expect(throws: StorageFailure.corrupt) { try await p.store.recover(permit: p.permit) }
        #expect(FileManager.default.fileExists(atPath: orphan.path))
    }
    let encrypted = try p.permit.encode(Data([1]), for: .catalog(id), in: .protected)
    #expect(throws: StorageFailure.corrupt) {
        try p.permit.decode(encrypted, for: .bookmarks(id), in: .protected)
    }
}
