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
