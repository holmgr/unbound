import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test @MainActor
func windowProgressCoalescesRapidChangesWithoutPromotingPassiveReads() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let file = source.root.appending(component: "Gauge.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let files = LocalFiles()
    let owner = WindowSession(scope: .ordinary)
    let progress = WindowProgress(session: owner)
    #expect(progress.status == .inactive)
    let opened = try await owner.openFile(file, using: files)
    progress.note(.focusedNavigation)
    #expect(space.files.isEmpty && progress.status == .inactive)
    try await owner.rememberLocal(in: store, using: files)
    try progress.begin(in: store)
    #expect(progress.document == opened.document && progress.status == .saved)
    try await owner.showPage(1)
    for offset in 322...334 {
        try owner.perform(.move(revision: opened.revision, to: SourcePosition(page: 1, offset: offset)))
        progress.note(.focusedNavigation)
        #expect(progress.status == .saving)
    }
    try owner.perform(.mode(.original))
    progress.note(.restoreWindow)
    #expect(await progress.flush() == .saved)
    let current = try await store.localFile(opened.document, permit: owner.permit())
    let focused = try #require(current.history.focused[opened.revision])
    #expect(focused.passage.position == SourcePosition(page: 1, offset: 334))
    #expect(focused.mode == .reader)
    #expect(current.history.windows[owner.id]?.mode == .original)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.inserted)))
    #expect(progress.status == .inactive && progress.document == nil)
    progress.note(.focusedNavigation)
    #expect(progress.status == .inactive)
}

@Test @MainActor
func windowProgressDoesNotAcknowledgeARejectedWriteAndRetriesTheLatestInput() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let owner = WindowSession(scope: .ordinary)
    let id = try await store.saveTestManual(
        .original, response: dates.response("public"), permit: owner.permit()
    ).item.id
    let reading = try await owner.openSaved(id, from: store)
    let progress = WindowProgress(session: owner)
    try progress.begin(in: store)
    let directory = await store.files.directory
    let moved = space.root.appending(component: "moved")
    try FileManager.default.moveItem(at: directory, to: moved)
    try Data([1]).write(to: directory)
    try await owner.showPage(1)
    progress.note(.focusedNavigation)
    #expect(await progress.flush() == .failed)
    #expect(progress.status == .failed)
    try await owner.showPage(2)
    progress.note(.focusedNavigation)
    #expect(await progress.flush() == .failed)
    try FileManager.default.removeItem(at: directory)
    try FileManager.default.moveItem(at: moved, to: directory)
    progress.retry()
    #expect(await progress.flush() == .saved)
    let next = WindowSession(scope: .ordinary)
    let restored = try await next.openSaved(id, from: store)
    #expect(restored.revision == reading.revision && restored.anchor.page == 2)
    #expect(try await store.recover(permit: next.permit()).interrupted == 0)
}

@Test @MainActor
func windowProgressDropsUnsealedPrivateWorkOnRevocation() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .protected)
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await owner.unlock()
    let id = try await store.saveTestManual(
        .original, response: dates.response("private"), permit: owner.permit()
    ).item.id
    try await owner.openSaved(id, from: store)
    let progress = WindowProgress(session: owner)
    try progress.begin(in: store)
    try await owner.showPage(1)
    progress.note(.focusedNavigation)
    #expect(await progress.flush() == .saved)
    try await owner.showPage(3)
    progress.note(.focusedNavigation)
    owner.lock()
    #expect(progress.status == .inactive && progress.document == nil)
    progress.retry()
    #expect(await progress.flush() == .inactive)
    try await owner.unlock()
    let current = try await owner.openSaved(id, from: store, restoring: true)
    #expect(current.anchor.page == 1)
}

@Test @MainActor
func windowProgressTracksNavigationAndSearchButNeverPromotesBackgroundViewportChanges() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let file = source.root.appending(component: "Gauge.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let owner = WindowSession(scope: .ordinary)
    let display = ReadingPresentation(session: owner)
    let files = LocalFiles()
    let opened = try await owner.openFile(file, using: files)
    try await display.presentCurrent()
    try await owner.rememberLocal(in: store, using: files)
    try display.progress.begin(in: store)
    display.isFocused = { true }
    try await display.go(to: 3)
    #expect(await display.progress.flush() == .saved)
    let moved = try await store.localFile(opened.document, permit: owner.permit())
    #expect(moved.history.focused[opened.revision]?.passage.position.page == 3)
    let hit = try #require(try await owner.find("Compare the two readings"))
    try await display.visit(hit)
    var style = ReaderStyle()
    style.pointSize = 23
    try display.setStyle(style)
    try await display.setMode(.original)
    #expect(await display.progress.flush() == .saved)
    let saved = try await store.localFile(opened.document, permit: owner.permit())
    let focused = try #require(saved.history.focused[opened.revision])
    #expect(focused.passage.position == hit.position && focused.mode == .original)
    #expect(focused.style == style)
    display.isFocused = { false }
    let anchor = try #require(display.focus)
    try await display.follow(SourcePosition(page: 2, offset: 0), from: anchor)
    try await display.presentCurrent()
    #expect(await display.progress.flush() == .saved)
    let latest = try await store.localFile(opened.document, permit: owner.permit())
    #expect(latest.history.windows[owner.id]?.passage.position.page == 2)
    #expect(latest.history.focused[opened.revision]?.passage.position == hit.position)
    #expect(latest.history.focused[opened.revision]?.order.focusedOrder == focused.order.focusedOrder)
    owner.close()
    #expect(display.progress.status == .inactive)
}
