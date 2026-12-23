import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

private let oldPlace = SourcePosition(page: 1, offset: 334)
private let movedPlace = SourcePosition(page: 2, offset: 334)

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [ReadingMode.reader, .original])
@MainActor
func bookmarkVisitRestoresTheExactPassageInEitherModeAndMapsOnlyTheCurrentWindow(
    scope: Protection, mode: ReadingMode
) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let a = try await p.reader.addBookmark(in: p.store)
    try await p.manager.openSaved(p.first.id, from: p.store)
    let other = try #require(try await p.manager.bookmarks(in: p.store).first)
    try await p.manager.showPage(3)
    let b = try await p.publish(.inserted)
    let fromA = try #require(try await p.reader.bookmarks(in: p.store).first)
    #expect(!fromA.isCurrentVersion && other.isCurrentVersion)
    let view = ReadingPresentation(session: p.reader)
    try await view.presentCurrent()
    try await view.setMode(mode)
    let before = try #require(view.focus?.id)
    await #expect(throws: ReadingError.stale) { try await view.visit(a, in: p.store) }
    await #expect(throws: ReadingError.stale) { try await view.visit(other, in: p.store) }
    #expect(try await view.visit(fromA, in: p.store) == .displayed)
    #expect(view.focus?.position == movedPlace && view.focus?.id != before)
    #expect(view.reading?.anchor == movedPlace && view.reading?.mode == mode)
    #expect(view.reading?.revision == b && view.reading?.page.index == 2)
    #expect(try p.manager.perform(.read).anchor.page == 3)
    #expect(try await p.manager.visit(other, in: p.store) == .displayed)
    #expect(try p.manager.perform(.read).anchor == oldPlace)
    let kept = try #require(try await p.reader.bookmarks(in: p.store).first)
    #expect(kept.position == oldPlace && kept.id == a.id)
    try await p.manager.removeBookmark(other, in: p.store)
    try await view.go(to: 0)
    await #expect(throws: ReadingError.stale) { try await view.visit(kept, in: p.store) }
    #expect(view.reading?.anchor.page == 0)
}

@Test(.libraryFixture, arguments: [ReferenceManual.duplicated, .deleted]) @MainActor
func bookmarkVisitPreservesUnresolvedPassagesAndRejectsAnUnverifiedChoice(edition: ReferenceManual)
    async throws
{
    let p = try await HistoryLibrary()
    defer { p.close() }
    let a = try await p.reader.addBookmark(in: p.store)
    let b = try await p.publish(edition)
    let bookmark = try #require(try await p.reader.bookmarks(in: p.store).first)
    let view = ReadingPresentation(session: p.reader)
    try await view.presentCurrent()
    let focus = try #require(view.focus?.id)
    let question: PassageMatch =
        edition == .deleted ? .missing(section: nil) : .ambiguous([oldPlace, movedPlace])
    #expect(try await view.visit(bookmark, in: p.store) == .needsChoice(question))
    #expect(view.focus?.id == focus && view.reading?.anchor.page == 0)
    for invalid in [RevisionResolution.match(SourcePosition(page: 0, offset: 0)), .previousPosition] {
        await #expect(throws: ReadingError.invalidPosition) {
            try await view.visit(bookmark, in: p.store, resolution: invalid)
        }
    }
    #expect(view.focus?.id == focus && view.reading?.anchor.page == 0)
    if edition == .duplicated {
        #expect(try await view.visit(bookmark, in: p.store, resolution: .match(movedPlace)) == .displayed)
        #expect(view.reading?.anchor == movedPlace)
    } else {
        #expect(try await view.visit(bookmark, in: p.store, resolution: .samePage) == .displayed)
        #expect(view.reading?.anchor.page == 1 && view.reading?.anchor != oldPlace)
    }
    #expect(try await view.visit(bookmark, in: p.store) == .needsChoice(question))
    let original = try #require(try await p.reader.bookmarks(in: p.store).first)
    #expect(original.id == a.id && original.position == oldPlace && !original.isCurrentVersion)
    #expect(try await p.store.item(p.first.id, permit: p.permit).revision == b)
}

@Test(.libraryFixture) @MainActor
func bookmarkVisitNeverInfersAPassageFromRestrictedCoordinatesOrFromAnEarlierUnlock() async throws {
    let p = try await HistoryLibrary(.protected)
    defer { p.close() }
    try await p.reader.addBookmark(in: p.store)
    let attempt = try await p.store.prepareRefresh(p.first.id, permit: p.permit)
    p.dates.advance(20)
    _ = try await p.store.validateFixture(attempt, dates: p.dates, headers: ["Cache-Control": "no-cache"])
    try await p.publish(.inserted)
    let entry = try #require(try await p.reader.bookmarks(in: p.store).first)
    #expect(try await p.reader.visit(entry, in: p.store) == .needsChoice(.missing(section: nil)))
    #expect(try p.reader.perform(.read).anchor.page == 0)
    p.reader.lock()
    await #expect(throws: ReadingError.locked) { try await p.reader.visit(entry, in: p.store) }
    try await p.reader.unlock()
    try await p.reader.openSaved(p.first.id, from: p.store)
    await #expect(throws: ReadingError.stale) {
        try await p.reader.visit(entry, in: p.store, resolution: .samePage)
    }
    #expect(try p.reader.perform(.read).anchor.page == 0)
}

@Test(.libraryFixture) @MainActor
func bookmarkVisitMapsAReplacedFileWithoutChangingItsFallbackOrWritingToTheSource() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Gauge.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let files = LocalFiles()
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let a = WindowSession(scope: .ordinary)
    defer { a.close() }
    try await a.openFile(file, using: files)
    _ = try await a.rememberLocal(in: store, using: files)
    try await a.showPage(1, at: oldPlace)
    let prior = try await a.addBookmark(in: store)
    try await a.showPage(0)
    let next = ReferenceManual.pdf(.inserted)
    try replaceFile(file, contents: next)
    let change = try #require(try await a.replacement(using: files))
    #expect(
        try await a.acceptReplacement(change, using: files, resolution: .beginning) == .displayed(change.id))
    let bookmark = try #require(try await a.bookmarks(in: store).first)
    #expect(!bookmark.isCurrentVersion && bookmark.id == prior.id)
    let cancelled = Task { @MainActor in
        withUnsafeCurrentTask { $0?.cancel() }
        return try await a.visit(bookmark, in: store)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(try a.perform(.read).anchor.page == 0)
    #expect(try await a.visit(bookmark, in: store) == .displayed)
    #expect(try a.perform(.read).anchor == movedPlace)
    #expect(try await a.bookmarks(in: store).first?.position == oldPlace)
    #expect(try Data(contentsOf: file) == next)
}
