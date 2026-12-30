import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@MainActor private struct RelinkHistory {
    let scope: Protection
    let owner = StorageOwner()
    let root: URL
    let file: URL
    let copy: URL
    let original = ReferenceManual.pdf(.original)
    let replacement = ReferenceManual.pdf(.inserted)
    let oldWindow = UUID()
    let acceptingWindow = UUID()
    let oldPosition = SourcePosition(page: 1, offset: 334)
    let currentPosition = SourcePosition(page: 2, offset: 337)
    let oldStyle: ReaderStyle
    let currentStyle: ReaderStyle
    let oldRevision: UUID
    let oldMark: UUID
    let currentMark: UUID
    let accepted: StoredFile

    init(_ scope: Protection, in space: ScratchSpace) async throws {
        self.scope = scope
        root = space.root.appending(component: "catalog")
        file = space.root.appending(component: "Guide.pdf")
        copy = space.root.appending(component: "Original.pdf")
        try original.write(to: file)
        try original.write(to: copy)
        let files = LocalFiles()
        let store = LibraryStore(root: root, scope: scope)
        let reader = WindowSession(scope: scope, id: acceptingWindow, authenticator: owner)
        defer { reader.close() }
        let old = WindowSession(scope: scope, id: oldWindow, authenticator: owner)
        defer { old.close() }
        if scope == .protected {
            try await reader.unlock()
            try await old.unlock()
        }
        oldRevision = try await reader.openFile(file, using: files).revision
        let document = try await reader.rememberLocal(in: store, using: files)
        try await old.reopenLocal(document, from: store, using: files)
        // Keep A's focused record at the beginning, distinct from this window's saved passage.
        try await old.showPage(oldPosition.page, at: oldPosition)
        var style = ReaderStyle()
        style.pointSize = 26
        style.palette = .sepia
        oldStyle = style
        try old.perform(.style(style))
        try old.perform(.mode(.original))
        try await store.save(old.captureProgress(.restoreWindow))
        oldMark = try await old.addBookmark(in: store).id

        try replaceFile(file, contents: replacement)
        let offer = try #require(try await reader.replacement(using: files))
        let result = try await reader.acceptReplacement(offer, using: files, resolution: .beginning)
        try #require(result == .displayed(offer.id))
        try await reader.showPage(currentPosition.page, at: currentPosition)
        style.pointSize = 21
        style.palette = .paper
        currentStyle = style
        try reader.perform(.style(style))
        try await store.save(reader.captureProgress(.focusedNavigation))
        currentMark = try await reader.addBookmark(in: store).id
        accepted = try await store.localFile(document, permit: reader.permit())
        try #require(accepted.current == offer.id && accepted.current != oldRevision)
        try #require(accepted.history.windows[oldWindow]?.revision == oldRevision)
    }

    func window(_ id: UUID = UUID()) async throws -> WindowSession {
        let session = WindowSession(scope: scope, id: id, authenticator: owner)
        if scope == .protected { try await session.unlock() }
        return session
    }

    func expectDefaultUnchanged(in store: LibraryStore, from reader: WindowSession) async throws {
        let saved = try await store.localFile(accepted.id, permit: reader.permit())
        let samePath = saved.pathKey == accepted.pathKey && saved.name == accepted.name
        let sameGrant = saved.access == accepted.access && saved.bookmark == accepted.bookmark
        #expect(samePath && sameGrant)
        #expect(saved.current == accepted.current && saved.revisions == accepted.revisions)
        let focused = try #require(saved.history.focused[accepted.current])
        #expect(focused.order == accepted.history.focused[accepted.current]?.order)
        #expect(focused.passage.position == currentPosition)
        #expect(focused.mode == .reader && focused.style == currentStyle)
        let window = try #require(saved.history.windows[acceptingWindow])
        #expect(window.order == accepted.history.windows[acceptingWindow]?.order)
        #expect(window.revision == accepted.current && window.passage.position == currentPosition)
        #expect(window.mode == .reader && window.style == currentStyle)
    }
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func relinkHistoricalWindowResumesItsPassageAndKeepsTheDefault(scope: Protection) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let f = try await RelinkHistory(scope, in: space)
    let document = f.accepted.id
    let next = SourcePosition(page: 3, offset: 111)
    let added: UUID
    do {
        let store = LibraryStore(root: f.root, scope: scope)
        let old = try await f.window(f.oldWindow)
        defer { old.close() }
        let listing = try #require(try await store.localItems(permit: old.permit()).first)
        #expect(try await old.destination(in: store) == .local(document))
        await #expect(throws: LocalFailure.changed) {
            try await old.reopenLocal(document, from: store, using: LocalFiles(), restoring: true)
        }
        let recovered = try await old.relinkLocal(
            document, to: f.copy, in: store, using: LocalFiles(), restoring: true)
        #expect(recovered.document == document && recovered.revision == f.oldRevision)
        #expect(recovered.anchor == f.oldPosition)
        #expect(recovered.mode == .original && recovered.style == f.oldStyle)
        let exact = try old.originalBytes(for: f.oldRevision) == f.original
        #expect(exact)
        let initial = try await old.bookmarks(in: store)
        #expect(initial.filter(\.isCurrentVersion).map(\.id) == [f.oldMark])
        #expect(initial.first { $0.id == f.oldMark }?.position == f.oldPosition)
        try await f.expectDefaultUnchanged(in: store, from: old)
        let passive = try await store.localFile(document, permit: old.permit())
        #expect(passive.lastRead == f.accepted.lastRead && listing.lifetime.isCurrent)

        try await old.showPage(next.page, at: next)
        try await store.save(old.captureProgress(.focusedNavigation))
        added = try await old.addBookmark(in: store).id
    } catch LocalFailure.changed {
        Issue.record("Locate Original rejected the exact bytes saved for the restoring window")
        return
    }

    let cold = LibraryStore(root: f.root, scope: scope)
    let restored = try await f.window(f.oldWindow)
    defer { restored.close() }
    #expect(try await restored.destination(in: cold) == .local(document))
    let resumed = try await restored.relinkLocal(
        document, to: f.copy, in: cold, using: LocalFiles(), restoring: true)
    #expect(resumed.document == document && resumed.revision == f.oldRevision)
    #expect(resumed.anchor == next && resumed.mode == .original && resumed.style == f.oldStyle)
    let marks = try await restored.bookmarks(in: cold).filter(\.isCurrentVersion)
    #expect(marks.map(\.id) == [added, f.oldMark])
    #expect(marks.compactMap(\.position) == [next, f.oldPosition])
    try await f.expectDefaultUnchanged(in: cold, from: restored)

    let fresh = try await f.window()
    defer { fresh.close() }
    let current = try await fresh.reopenLocal(document, from: cold, using: LocalFiles())
    #expect(current.document == document && current.revision == f.accepted.current)
    #expect(current.anchor == f.currentPosition)
    #expect(current.mode == .reader && current.style == f.currentStyle)
    let unchanged = try fresh.originalBytes(for: current.revision) == f.replacement
    #expect(unchanged)
    let all = try await fresh.bookmarks(in: cold)
    #expect(Set(all.map(\.id)) == [added, f.oldMark, f.currentMark])
    #expect(all.filter(\.isCurrentVersion).map(\.id) == [f.currentMark])
    #expect(try restored.perform(.read).anchor == next)
    let items = try await cold.localItems(permit: fresh.permit())
    #expect(items.map(\.id) == [document])
    #expect(items.first?.revision == f.accepted.current && items.first?.position?.page == 3)
    // The independently selected path cannot supply a shared replacement.
    try replaceFile(f.copy, contents: ReferenceManual.pdf(.deleted))
    await #expect(throws: ReadingError.stale) { try await restored.replacement(using: LocalFiles()) }
    #expect(try restored.originalBytes(for: f.oldRevision) == f.original)
    try await f.expectDefaultUnchanged(in: cold, from: fresh)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func relinkHistoricalWindowRequiresItsExactBytesAndAnExplicitRestore(scope: Protection) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let f = try await RelinkHistory(scope, in: space)
    let store = LibraryStore(root: f.root, scope: scope)
    let old = try await f.window(f.oldWindow)
    defer { old.close() }
    let fresh = try await f.window()
    defer { fresh.close() }
    let files = LocalFiles()
    let document = f.accepted.id
    let wrong = space.root.appending(component: "Different.pdf")
    // The passages and page count are identical, but the selected bytes must match too.
    try (f.original + Data("\n".utf8)).write(to: wrong)
    let displayed = try await old.openFile(wrong, using: files)
    for candidate in [wrong, f.file] {
        await #expect(throws: LocalFailure.changed) {
            try await old.relinkLocal(document, to: candidate, in: store, using: files, restoring: true)
        }
    }
    await #expect(throws: LocalFailure.changed) {
        try await old.relinkLocal(document, to: f.copy, in: store, using: files)
    }
    await #expect(throws: LocalFailure.changed) {
        try await fresh.relinkLocal(document, to: f.copy, in: store, using: files, restoring: true)
    }
    #expect(try old.perform(.read).document == displayed.document)
    #expect(throws: ReadingError.empty) { try fresh.perform(.read) }
    let saved = try await store.localFile(document, permit: old.permit())
    #expect(saved.history.windows[old.id]?.passage.position == f.oldPosition)
    #expect(saved.history.windows[fresh.id] == nil)
    try await f.expectDefaultUnchanged(in: store, from: old)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func relinkHistoricalWindowRejectsACopyRememberedAsAnotherDocument(scope: Protection) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let f = try await RelinkHistory(scope, in: space)
    let store = LibraryStore(root: f.root, scope: scope)
    let other = try await f.window()
    defer { other.close() }
    let files = LocalFiles()
    try await other.openFile(f.copy, using: files)
    let separate = try await other.rememberLocal(in: store, using: files)
    let before = try await store.localFile(separate, permit: other.permit())
    let old = try await f.window(f.oldWindow)
    defer { old.close() }
    await #expect(throws: StorageFailure.conflict) {
        try await old.relinkLocal(f.accepted.id, to: f.copy, in: store, using: files, restoring: true)
    }
    #expect(throws: ReadingError.empty) { try old.perform(.read) }
    let after = try await store.localFile(separate, permit: other.permit())
    #expect(after.access == before.access && after.pathKey == before.pathKey)
    #expect(try await store.localItems(permit: old.permit()).count == 2)
    try await f.expectDefaultUnchanged(in: store, from: old)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func relinkCurrentWindowStillRenewsTheSharedGrantAfterReplacement(scope: Protection) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let f = try await RelinkHistory(scope, in: space)
    let store = LibraryStore(root: f.root, scope: scope)
    let reader = try await f.window(f.acceptingWindow)
    defer { reader.close() }
    let moved = space.root.appending(component: "Moved.pdf")
    try f.replacement.write(to: moved)
    let before = f.accepted
    let opened = try await reader.relinkLocal(
        before.id, to: moved, in: store, using: LocalFiles(), restoring: true)
    #expect(opened.revision == before.current && opened.anchor == f.currentPosition)
    let after = try await store.localFile(before.id, permit: reader.permit())
    #expect(after.name == moved.lastPathComponent && after.pathKey != before.pathKey)
    #expect(after.access != before.access && after.bookmark != before.bookmark)
    #expect(after.current == before.current && after.revisions == before.revisions)
    #expect(after.history.windows[f.oldWindow]?.revision == f.oldRevision)
    try replaceFile(f.file, contents: f.original)
    let cold = LibraryStore(root: f.root, scope: scope)
    let fresh = try await f.window()
    defer { fresh.close() }
    let reopened = try await fresh.reopenLocal(before.id, from: cold, using: LocalFiles())
    #expect(reopened.revision == before.current && reopened.anchor == f.currentPosition)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func aLocatedHistoricalCopyBelongsToTheOriginalWindowAndPassage(scope: Protection, otherWindow: Bool)
    async throws
{
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let f = try await RelinkHistory(scope, in: space)
    let store = LibraryStore(root: f.root, scope: scope)
    let old = try await f.window(f.oldWindow)
    let other = try await f.window()
    defer {
        old.close()
        other.close()
    }
    let grant = try old.permit()
    let snapshot = try await LocalFiles().read(f.copy, permit: grant)
    let prepared = try f.accepted.opening(snapshot, in: store, restoring: f.oldWindow)
    if otherWindow {
        await #expect(throws: ReadingError.stale) { try await other.open(prepared) }
        #expect(try await other.destination(in: store) == nil)
    } else {
        try await old.open(prepared)
        try await old.showPage(2)
        let next = try old.perform(.read).anchor
        try #require(next != f.oldPosition)
        try await store.save(old.captureProgress(.restoreWindow))
        await #expect(throws: ReadingError.stale) { try await old.open(prepared) }
        let saved = try await store.localFile(f.accepted.id, permit: grant)
        #expect(saved.history.windows[f.oldWindow]?.passage.position == next)
        #expect(try old.perform(.read).anchor == next)
    }
    try await f.expectDefaultUnchanged(in: store, from: old)
}
