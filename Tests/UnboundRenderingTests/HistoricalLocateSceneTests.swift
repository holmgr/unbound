import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@MainActor private final class HistoricalLocateFixture: SessionAuthenticating {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let store: LibraryStore
    let window = UUID()
    let source: URL
    let original = ReferenceManual.pdf(.original)
    let replacement = ReferenceManual.pdf(.inserted)
    private let key = SymmetricKey(size: .bits256)

    init(_ scope: Protection) {
        store = LibraryStore(root: directory.appending(component: "Library"), scope: scope)
        source = directory.appending(component: "Guide.pdf")
    }

    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}

    func reader(_ id: UUID = UUID()) async throws -> ReaderWindow {
        let session = WindowSession(scope: store.scope, id: id, authenticator: self)
        if store.scope == .protected { try await session.unlock() }
        let reader = ReaderWindow(session: session, store: store)
        reader.checkFocus { true }
        return reader
    }

    func saveEditions(_ mode: ReadingMode = .original) async throws -> (ReadingSnapshot, ReadingSnapshot) {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try original.write(to: source)
        let old: ReadingSnapshot
        do {
            let first = try await reader(window)
            defer { first.close() }
            await first.openFile(source).value
            await first.remember()?.value
            // Only this window should return to the middle of the page.
            first.checkFocus { false }
            try await first.display.go(to: 1)
            let focus = try #require(first.display.focus)
            try await first.display.follow(SourcePosition(page: 1, offset: 334), from: focus)
            try await first.display.setMode(mode)
            var style = ReaderStyle()
            style.pointSize = 25
            try first.setStyle(style)
            await first.addBookmark()?.value
            try #require(await first.finishWrites() && first.bookmarks.feedback != nil)
            old = try #require(first.display.reading)
            try #require(old.anchor == SourcePosition(page: 1, offset: 334) && old.mode == mode)
        }

        try replacement.write(to: source)
        let peer = try await reader()
        defer { peer.close() }
        await peer.reopenLocal(old.document).value
        try #require(peer.savedChange == .available)
        let accept = try #require(peer.acceptSavedChange(.beginning))
        await accept.value
        try #require(peer.rememberedDocument == old.document && peer.problem == nil)
        try await peer.display.go(to: 4, mode: .reader)
        await peer.addBookmark()?.value
        try #require(await peer.finishWrites() && peer.bookmarks.feedback != nil)
        let current = try #require(peer.display.reading)
        try #require(current.document == old.document && current.revision != old.revision)
        try #require(current.mode == .reader && current.anchor.page == 4)
        return (old, current)
    }

    func checkReading(_ reader: ReaderWindow, _ expected: ReadingSnapshot, other: ReadingSnapshot)
        async throws
    {
        let reading = try #require(reader.display.reading)
        #expect(reader.rememberedDocument == expected.document && reader.display.progress.status == .saved)
        #expect(
            reading.revision == expected.revision && reading.summary.pageCount == expected.summary.pageCount)
        #expect(reading.anchor == expected.anchor && reading.mode == expected.mode)
        #expect(reader.display.focus?.position == expected.anchor)
        #expect(reading.style == expected.style)
        #expect(reader.changes.isMonitoring && reader.problem == nil)
        #expect(!reader.canRetry && reader.savedChange == nil && reader.relinkTarget == nil)
        await reader.showBookmarks()?.value
        let token = try #require(reader.bookmarks.id)
        let marks = reader.bookmarks.entries
        #expect(marks.filter(\.isCurrentVersion).map(\.position) == [expected.anchor])
        #expect(marks.filter { !$0.isCurrentVersion }.map(\.position) == [other.anchor])
        try #require(reader.bookmarks.dismiss(token))
    }
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [ReadingMode.reader, .original])
@MainActor
func historicalLocateRestoresOnlyTheSavedWindowAndKeepsTheLibraryEdition(
    scope: Protection, mode: ReadingMode
) async throws {
    let f = HistoricalLocateFixture(scope)
    defer { try? FileManager.default.removeItem(at: f.directory) }
    let (old, current) = try await f.saveEditions(mode)
    let reader = try await f.reader(f.window)
    defer { reader.close() }
    await reader.restoreWindow(f.window)?.value
    try #require(reader.savedChange == .available && reader.relinkTarget == old.document)
    try #require(reader.display.reading == nil && reader.problem == .changed)
    let copy = f.directory.appending(component: "Original.pdf")
    try f.original.write(to: copy)
    let locate = try #require(reader.relink(old.document, to: copy))
    await locate.value
    try #require(reader.problem == nil)
    try await f.checkReading(reader, old, other: current)

    let fresh = try await f.reader()
    defer { fresh.close() }
    try await fresh.refreshFiles()
    let row = try #require(fresh.localItems.first)
    #expect(fresh.localItems.count == 1 && row.id == old.document && row.name == f.source.lastPathComponent)
    #expect(row.revision == current.revision && row.position?.page == current.anchor.page + 1)
    await fresh.reopenLocal(old.document).value
    try await f.checkReading(fresh, current, other: old)
    #expect(reader.display.reading?.revision == old.revision && reader.display.reading?.anchor == old.anchor)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func historicalLocateFromFileOpenTargetsTheCurrentEdition(scope: Protection, correcting: Bool) async throws {
    try await checkExplicitLocate(scope, fromLibrary: false, correcting: correcting)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func historicalLocateFromLibraryTargetsTheCurrentEdition(scope: Protection, correcting: Bool) async throws {
    try await checkExplicitLocate(scope, fromLibrary: true, correcting: correcting)
}

@MainActor private func checkExplicitLocate(_ scope: Protection, fromLibrary: Bool, correcting: Bool)
    async throws
{
    let f = HistoricalLocateFixture(scope)
    defer { try? FileManager.default.removeItem(at: f.directory) }
    let (old, current) = try await f.saveEditions()
    let owned = f.directory.appending(component: "Separate.pdf")
    try f.replacement.write(to: owned)
    let owner = try await f.reader()
    defer { owner.close() }
    await owner.openFile(owned).value
    await owner.remember()?.value
    let separate = try #require(owner.rememberedDocument)
    try #require(separate != old.document)

    try ReferenceManual.pdf(.deleted).write(to: f.source)
    let reader = try await f.reader(f.window)
    defer { reader.close() }
    let temporary = f.directory.appending(component: "Temporary.pdf")
    try f.original.write(to: temporary)
    await reader.openFile(temporary).value
    try await reader.display.go(to: 2, mode: .original)
    let outgoing = try #require(reader.display.reading)
    try #require(outgoing.document != old.document && reader.canRemember)
    let focus = try #require(reader.display.focus?.id)
    if fromLibrary {
        await reader.loadRecentFiles()
        reader.showLibrary()
        let token = try #require(reader.libraryID)
        let row = try #require(reader.library.results.first { $0.id == old.document })
        let open = try #require(reader.openDocument(row, from: token))
        await open.value
    } else {
        await reader.openFile(f.source).value
    }
    try #require(reader.savedChange == .available && reader.relinkTarget == old.document)
    #expect(reader.problem == .changed && reader.display.focus?.id == focus)
    // A is this window's old copy. The other PDF has exactly B's bytes but its own Library identity.
    for wrong in correcting ? [temporary, owned] : [] {
        let locate = try #require(reader.relink(old.document, to: wrong))
        await locate.value
        try #require(reader.problem == .differentFile && reader.relinkTarget == old.document)
        #expect(reader.savedChange == nil && reader.canRetry && reader.changes.isMonitoring)
        #expect(reader.display.reading?.document == outgoing.document && reader.display.focus?.id == focus)
        #expect(
            reader.display.reading?.anchor == outgoing.anchor && reader.display.reading?.mode == .original)
    }
    let copy = f.directory.appending(component: "Current.pdf")
    try f.replacement.write(to: copy)
    let corrected = try #require(reader.relink(old.document, to: copy))
    await corrected.value
    try #require(reader.problem == nil)
    try await f.checkReading(reader, current, other: old)
    #expect(reader.localItems.first { $0.id == separate }?.name == owned.lastPathComponent)
    #expect(reader.localItems.first { $0.id == old.document }?.name == copy.lastPathComponent)
}
