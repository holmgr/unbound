import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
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

@Test(.libraryFixture) @MainActor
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

@Test(.libraryFixture) @MainActor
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

@Test(.libraryFixture) @MainActor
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

@Test(.libraryFixture) @MainActor
func focusedPreferencesPreserveThePreferredPassageAndNavigationOrderAcrossWindows() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let file = source.root.appending(component: "Gauge.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let files = LocalFiles()
    let a = WindowSession(scope: .ordinary)
    let b = WindowSession(scope: .ordinary)
    defer {
        a.close()
        b.close()
    }
    let first = ReadingPresentation(session: a)
    let second = ReadingPresentation(session: b)
    let opened = try await a.openFile(file, using: files)
    try await first.presentCurrent()
    try await first.go(to: 1)
    let id = try await a.rememberLocal(in: store, using: files)
    try first.progress.begin(in: store)
    try await b.reopenLocal(id, from: store, using: files)
    try await second.presentCurrent()
    try second.progress.begin(in: store)
    second.isFocused = { true }
    try await second.go(to: 3)
    try #require(await second.progress.flush() == .saved)
    let earlier = try await store.localFile(id, permit: b.permit())
    let preferred = try #require(earlier.history.focused[opened.revision])
    try #require(preferred.passage.position.page == 3)
    var style = ReaderStyle()
    style.pointSize = 24
    first.isFocused = { true }
    second.isFocused = { false }
    try first.setStyle(style)
    try await first.setMode(.original)
    try #require(await first.progress.flush() == .saved)
    let later = try await store.localFile(id, permit: a.permit())
    let same = try #require(later.history.focused[opened.revision])
    #expect(same.order.focusedOrder == preferred.order.focusedOrder)
    #expect(same.passage.position == preferred.passage.position && same.style == preferred.style)
    let fresh = LibraryStore(root: space.root, scope: .ordinary)
    for window in [a.id, b.id, UUID()] {
        let session = WindowSession(scope: .ordinary, id: window)
        defer { session.close() }
        let restored = try await session.reopenLocal(
            id, from: fresh, using: files, restoring: window == a.id || window == b.id)
        if window == a.id {
            #expect(restored.anchor.page == 1 && restored.mode == .original && restored.style == style)
        } else {
            #expect(
                restored.anchor.page == 3 && restored.mode == .reader && restored.style == preferred.style)
        }
    }
}

@Test(.libraryFixture) @MainActor
func lateAppearanceSavesNeverOverwriteNewerPreferencesOrChangeTheNavigationSequence() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let file = source.root.appending(component: "Gauge.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let files = LocalFiles()
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let opened = try await owner.openFile(file, using: files)
    let id = try await owner.rememberLocal(in: store, using: files)
    let initial = try await store.localFile(id, permit: owner.permit())
    let preferred = try #require(initial.history.focused[opened.revision])
    try owner.perform(.mode(.original))
    let older = try owner.captureProgress(.focusedPreferences)
    var style = ReaderStyle()
    style.pointSize = 25
    try owner.perform(.style(style))
    let newer = try owner.captureProgress(.focusedPreferences)
    try await store.save(newer)
    try await store.save(older)
    let result = try await store.localFile(id, permit: owner.permit())
    let saved = try #require(result.history.focused[opened.revision])
    #expect(saved.order.focusedOrder == preferred.order.focusedOrder)
    #expect(saved.order.windowOrder == preferred.order.windowOrder)
    #expect(saved.style == style && saved.mode == .original)
    #expect(result.history.windows[owner.id]?.style == style)
}

@Test(.libraryFixture) @MainActor
func windowProgressStopsOnANoStoreDowngradeWithoutBlockingTheNextOpen() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let session = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { session.close() }
    try await session.unlock()
    let grant = try session.permit()
    let first = try await store.saveTestManual(
        .original, response: dates.response("public"), permit: grant
    ).item
    try await session.openSaved(first.id, from: store)
    let progress = WindowProgress(session: session)
    try progress.begin(in: store)
    #expect(await progress.flush() == .saved)
    let validation = try await store.prepareRefresh(first.id, permit: grant)
    let response = try await store.validateFixture(
        validation, dates: dates, headers: ["Cache-Control": "no-store"])
    #expect(response == .onlineOnly)
    try await session.showPage(2)
    progress.note(.focusedNavigation)
    #expect(await progress.flush() == .inactive)
    #expect(progress.document == nil)
    #expect(try session.perform(.inspect).anchor.page == 2)
    let direct = try session.captureProgress(.restoreWindow)
    await #expect(throws: ReadingError.restricted) { try await store.save(direct) }
    #expect(try await session.interruptions(in: store) == nil)
    let next = try await session.open(OpenPDF(data: ReferenceManual.pdf(.inserted)))
    #expect(next.document != first.id)
}

private enum DelayedProgress: CaseIterable { case passive, navigation, savedNavigation, preference }

@Test(.libraryFixture, arguments: DelayedProgress.allCases) @MainActor
private func windowProgressPreservesTheLastFocusedChoiceWhileCoalescingWindowChanges(
    _ change: DelayedProgress
) async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let file = source.root.appending(component: "Gauge.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let store = LibraryStore(root: source.root.appending(component: "library"), scope: .ordinary)
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let files = LocalFiles()
    let progress = WindowProgress(session: owner)
    let opened = try await owner.openFile(file, using: files)
    let document = try await owner.rememberLocal(in: store, using: files)
    try progress.begin(in: store)
    let text = try #require(try await owner.find("upward arrow")).position
    let other = try #require(try await owner.find("in your notebook")).position
    try await owner.showPage(text.page, at: text)
    let first = try owner.perform(.read)
    try #require(text.page == other.page && text != other)
    let delayed = InputOrder(.focusedNavigation)
    progress.note(.focusedNavigation)
    if change == .savedNavigation { try #require(await progress.flush() == .saved) }
    let earlierStyle = InputOrder(.focusedPreferences)
    var preferred = first.style
    preferred.pointSize = 23
    try owner.perform(.style(preferred))
    progress.note(.focusedPreferences)

    // Complete this whole burst before the save worker starts. The last
    // observed position belongs in this window, even when it arrived late.
    let last = change == .preference ? text : other
    try owner.perform(.move(revision: opened.revision, to: last))
    switch change {
    case .navigation, .savedNavigation: progress.note(.focusedNavigation, order: delayed)
    case .passive: progress.note(.restoreWindow)
    case .preference: break
    }
    var final = preferred
    final.pointSize = 27
    try owner.perform(.style(final))
    progress.note(.focusedPreferences, order: change == .preference ? earlierStyle : nil)
    try #require(await progress.flush() == .saved)
    let cold = LibraryStore(root: store.root, scope: .ordinary)
    let saved = try await cold.localFile(document, permit: owner.permit())
    let shared = try #require(saved.history.focused[opened.revision])
    let restored = try #require(saved.history.windows[owner.id])
    #expect(shared.passage.position == text && shared.style == preferred)
    #expect(restored.passage.position == last && restored.style == final)
    #expect(try await owner.destination(in: cold) == .local(document))
}
