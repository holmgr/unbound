import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

private enum FocusChange: CaseIterable {
    case steady, lost, gained, laterPeer, laterPeerThenReturn
}

private enum DelayedJump: CaseIterable {
    case find, match, chapter, bookmark, bookmarkPanel, figure, returnFromFigure
}

@Test(.libraryFixture, arguments: FocusChange.allCases, DelayedJump.allCases) @MainActor
private func delayedNavigationKeepsSubmissionFocusAndYieldsToLaterPeerInput(
    _ change: FocusChange, jump: DelayedJump
) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Gauge.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let root = space.root.appending(component: "library")
    let store = LibraryStore(root: root, scope: .ordinary)
    let files = LocalFiles()
    let owner = WindowSession(scope: .ordinary)
    let peer = WindowSession(scope: .ordinary)
    defer {
        owner.close()
        peer.close()
    }
    let display = ReadingPresentation(session: owner)
    let other = ReadingPresentation(session: peer)
    try await owner.openFile(file, using: files)
    try await display.presentCurrent()
    let document = try await owner.rememberLocal(in: store, using: files)
    try display.progress.begin(in: store)
    display.isFocused = { true }
    try await display.go(to: 3)
    let bookmark = try await owner.addBookmark(in: store)
    try await display.go(to: 0)
    try #require(await display.progress.flush() == .saved)
    try await peer.reopenLocal(document, from: store, using: files)
    try await other.presentCurrent()
    try other.progress.begin(in: store)
    let later = try #require(try await peer.find("upward arrow")).position
    let chapter = try #require(try await owner.contents().chapters.last { $0.page > 0 })
    let match = try #require(try await owner.find("station log"))
    let find = WindowFind(display: display)
    let panel = WindowBookmarks(display: display, store: store)
    switch jump {
    case .find:
        try find.begin()
        try find.edit("station log")
    case .bookmarkPanel:
        await panel.begin(adding: false)?.value
        try #require(panel.state == .ready)
    case .returnFromFigure:
        try await display.inspectOriginal(on: 2, from: #require(display.focus))
        try #require(await display.progress.flush() == .saved)
    default: break
    }
    let initial = try #require(display.reading?.anchor)
    let start = try #require(display.focus)
    let ticket = owner.navigation
    display.isFocused = { change != .gained }
    let pending: Task<Void, any Error>
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        // Find and the bookmark panel accept input before their worker starts.
        // The other commands reserve navigation before awaiting extraction.
        switch jump {
        case .find:
            let search = try find.search()
            pending = Task { await search.value }
        case .match: pending = Task { try await display.visit(match) }
        case .chapter: pending = Task { try await display.visit(chapter) }
        case .bookmark:
            pending = Task { try #require(try await display.visit(bookmark, in: store) == .displayed) }
        case .bookmarkPanel:
            let token = try #require(panel.id)
            let visit = try #require(panel.visit(bookmark, from: token))
            pending = Task { await visit.value }
        case .figure: pending = Task { try await display.inspectOriginal(on: 2, from: start) }
        case .returnFromFigure: pending = Task { try await display.setMode(.reader) }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while owner.navigation == ticket && !find.isSearching && panel.state != .locating {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        try #require(display.reading?.anchor == initial)
        display.isFocused = { false }
        if change == .laterPeer || change == .laterPeerThenReturn {
            other.isFocused = { true }
            _ = try other.selectInReader(later, from: #require(other.focus))
            other.isFocused = { false }
        }
        display.isFocused = { change != .lost && change != .laterPeer }
    }
    try await pending.value
    let destination = try #require(display.reading?.anchor)
    try #require(destination != initial && destination != later)
    try #require(await display.progress.flush() == .saved)
    try #require(await other.progress.flush() == .saved)
    let cold = LibraryStore(root: root, scope: .ordinary)
    let window = WindowSession(scope: .ordinary, id: owner.id)
    let fresh = WindowSession(scope: .ordinary)
    defer {
        window.close()
        fresh.close()
    }
    let restored = try await window.reopenLocal(document, from: cold, using: files, restoring: true)
    let preferred = try await fresh.reopenLocal(document, from: cold, using: files)
    #expect(restored.anchor == destination)
    switch change {
    case .lost, .steady: #expect(preferred.anchor == destination)
    case .gained: #expect(preferred.anchor == initial)
    case .laterPeer, .laterPeerThenReturn: #expect(preferred.anchor == later)
    }
}

private enum GraphicFocus: CaseIterable {
    case lost, gained, peerSaved, peerSaving
}

@Test(.libraryFixture, arguments: GraphicFocus.allCases, [false, true]) @MainActor
private func inspectingAGraphicAtTheSameAnchorUsesSubmissionFocusWithoutAdvancingNavigation(
    _ change: GraphicFocus, returning: Bool
) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Gauge.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let store = LibraryStore(root: space.root.appending(component: "library"), scope: .ordinary)
    let files = LocalFiles()
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.openFile(file, using: files)
    try await display.presentCurrent()
    try await display.go(to: 2)
    if returning { try await display.inspectOriginal(on: 2, from: #require(display.focus)) }
    let initial = try owner.perform(.read)
    let document = try await owner.rememberLocal(in: store, using: files)
    try display.progress.begin(in: store)
    let before = try await store.localFile(document, permit: owner.permit())
    let preferred = try #require(before.history.focused[initial.revision])
    let start = try #require(display.focus)
    let peer = WindowSession(scope: .ordinary)
    defer { peer.close() }
    let edited = change == .peerSaved || change == .peerSaving
    var style = initial.style
    style.pointSize = 25
    if edited {
        try await peer.reopenLocal(document, from: store, using: files)
        try peer.perform(.mode(.reader))
    }
    let focused = change != .gained
    display.isFocused = { focused }
    SourcePDF.workQueue.suspend()
    let transfer = Task { () throws -> ProgressEdit? in
        defer { SourcePDF.workQueue.resume() }
        display.isFocused = { !focused }
        guard edited else { return nil }
        try peer.perform(.style(style))
        let preference = try peer.captureProgress(.focusedPreferences)
        if change == .peerSaving { return preference }
        try await store.save(preference)
        return nil
    }
    if returning {
        try await display.setMode(.reader)
    } else {
        try await display.inspectOriginal(on: 2, from: start)
    }
    let pending = try await transfer.value
    let mode: ReadingMode = returning ? .reader : .original
    try #require(display.reading?.anchor == initial.anchor && display.reading?.mode == mode)
    try #require(await display.progress.flush() == .saved)
    if let pending { try await store.save(pending) }
    let saved = try await store.localFile(document, permit: owner.permit())
    let latest = try #require(saved.history.focused[initial.revision])
    #expect(saved.history.windows[owner.id]?.mode == mode)
    #expect(saved.history.windows[owner.id]?.style == initial.style)
    #expect(latest.style == (edited ? style : initial.style))
    #expect(latest.mode == (edited ? .reader : (focused ? mode : initial.mode)))
    #expect(latest.order.focusedOrder == preferred.order.focusedOrder)
}

@Test(.libraryFixture, arguments: [false, true], [false, true]) @MainActor
func findSubmittedBeforeProgressTrackingFollowsItsSelectionAndYieldsToALaterPeer(
    selecting: Bool, peerNavigates: Bool
) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Gauge.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let store = LibraryStore(root: space.root.appending(component: "library"), scope: .ordinary)
    let files = LocalFiles()
    let owner = WindowSession(scope: .ordinary)
    let peer = WindowSession(scope: .ordinary)
    defer {
        owner.close()
        peer.close()
    }
    let display = ReadingPresentation(session: owner)
    let other = ReadingPresentation(session: peer)
    try await owner.openFile(file, using: files)
    try await display.presentCurrent()
    try await display.go(to: 2, mode: .original)
    let initial = try owner.perform(.read)
    let diagram = try #require(display.focus)
    let text = try #require(try await owner.find("station log")).position
    let hit = try #require(try await owner.find("upward arrow")).position
    let find = WindowFind(display: display)
    try find.begin()
    try find.edit("upward arrow")

    // The initial save has committed, but the submitting window has not
    // attached its progress queue yet. Prepare the peer before delivering input.
    let registration = try display.prepareRegistration(in: store)
    let document = try await owner.rememberLocal(registration, using: files)
    try await peer.reopenLocal(document, from: store, using: files)
    try await other.presentCurrent()
    try other.progress.begin(in: store)
    let later = try #require(try await peer.find("painted scale")).position
    display.isFocused = { true }
    var selected: ReadingFocus?
    if selecting {
        try display.selectInOriginal(text, from: diagram) { selected = $0 }
    }
    let search = try find.search()
    try #require(display.progress.document == nil && find.isSearching)
    display.progress.registered(registration.edit)
    if peerNavigates {
        display.isFocused = { false }
        other.isFocused = { true }
        _ = try other.selectInOriginal(later, from: #require(other.focus))
        other.isFocused = { false }
        display.isFocused = { true }
    }
    await search.value
    if selecting { try #require(selected?.position == text) }
    try #require(display.reading?.anchor == hit)
    try #require(await display.progress.flush() == .saved)
    try #require(await other.progress.flush() == .saved)
    let saved = try await store.localFile(document, permit: owner.permit())
    #expect(saved.history.windows[owner.id]?.passage.position == hit)
    #expect(saved.history.focused[initial.revision]?.passage.position == (peerNavigates ? later : hit))
}

@Test(.libraryFixture, arguments: [false, true], [false, true]) @MainActor
private func delayedJumpToThePreferredPassageHonorsNewerPeerPreferences(
    peerSavesFirst: Bool, startsPreferred: Bool
) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Gauge.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let store = LibraryStore(root: space.root.appending(component: "library"), scope: .ordinary)
    let files = LocalFiles()
    let owner = WindowSession(scope: .ordinary)
    let peer = WindowSession(scope: .ordinary)
    defer {
        owner.close()
        peer.close()
    }
    let display = ReadingPresentation(session: owner)
    try await owner.openFile(file, using: files)
    try await display.presentCurrent()
    try await display.go(to: 2)
    let initial = try owner.perform(.read)
    let document = try await owner.rememberLocal(in: store, using: files)
    try display.progress.begin(in: store)
    try await peer.reopenLocal(document, from: store, using: files)
    let caption = try #require(try await owner.find("painted scale")).position
    try #require(caption.page == initial.anchor.page && caption != initial.anchor)
    display.isFocused = { !startsPreferred }
    let start = try display.selectInReader(caption, from: #require(display.focus))
    try #require(await display.progress.flush() == .saved)
    let before = try await store.localFile(document, permit: owner.permit())
    let preferred = try #require(before.history.focused[initial.revision])
    try #require(preferred.passage.position == (startsPreferred ? initial.anchor : caption))
    var style = initial.style
    style.pointSize = 25
    display.isFocused = { true }
    SourcePDF.workQueue.suspend()
    let transfer = Task {
        defer { SourcePDF.workQueue.resume() }
        display.isFocused = { false }
        try peer.perform(.style(style))
        let edit = try peer.captureProgress(.focusedPreferences)
        if peerSavesFirst { try await store.save(edit) }
        return edit
    }
    try await display.inspectOriginal(on: 2, from: start)
    let edit = try await transfer.value
    try #require(await display.progress.flush() == .saved)
    if !peerSavesFirst { try await store.save(edit) }
    let saved = try await store.localFile(document, permit: owner.permit())
    let latest = try #require(saved.history.focused[initial.revision])
    #expect(latest.order.focusedOrder > preferred.order.focusedOrder)
    #expect(latest.passage.position == initial.anchor)
    #expect(latest.style == style && latest.mode == initial.mode)
    #expect(saved.history.windows[owner.id]?.mode == .original)
    #expect(saved.history.windows[owner.id]?.style == initial.style)
    #expect(saved.history.windows[peer.id]?.style == style)
}
