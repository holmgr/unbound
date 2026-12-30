import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

private enum FindStart: CaseIterable {
    case reader, original, pendingOriginalTurn
}

@Test(.libraryFixture, arguments: FindStart.allCases) @MainActor
private func returningToTheStartingPassageDuringFindKeepsTheReadersPosition(_ start: FindStart) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Stations.pdf")
    try ScaleManual.text().write(to: file)
    let root = space.root.appending(component: "library")
    let store = LibraryStore(root: root, scope: .ordinary)
    let files = LocalFiles()
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let opened = try await owner.openFile(file, using: files)
    try await display.presentCurrent()
    if start != .reader { try await display.setMode(.original) }
    let document = try await owner.rememberLocal(in: store, using: files)
    try display.progress.begin(in: store)
    display.isFocused = { true }
    let focus = try #require(display.focus)
    func passage(on page: Int) throws -> SourcePosition {
        guard start == .reader else { return SourcePosition(page: page, offset: 0) }
        let flow = try owner.read(#require(display.slice))
        return try #require(flow.sourcePages.first { $0.index == page }?.start)
    }
    func report(_ passage: SourcePosition) throws {
        if start == .reader {
            _ = try display.observeReaderViewport(passage, from: focus)
        } else {
            display.observeOriginalPage(passage, from: focus) { Issue.record("Unexpected turn failure") }
        }
    }
    let initial = try passage(on: 1)
    let next = try passage(on: 2)
    let find = WindowFind(display: display)
    try find.begin()
    try find.edit("Station 75")
    try report(initial)
    if start == .pendingOriginalTurn {
        try #require(display.hasPendingOriginalPosition)
    } else {
        await display.waitForOriginalPosition()
    }
    let ticket = owner.navigation
    let search = try find.search()
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while case .searching(0, _) = find.state {
        try #require(ContinuousClock.now < deadline)
        await Task.yield()
    }
    try #require(find.isSearching && display.reading?.anchor == initial)
    // Both observations must commit. Merely replacing a pending turn or
    // reserving another jump would already invalidate the search.
    for passage in [next, initial] {
        try report(passage)
        await display.waitForOriginalPosition()
        try #require(try owner.perform(.read).anchor == passage)
        try #require(display.reading?.anchor == passage && display.focus?.id == focus.id)
    }
    try #require(find.isSearching && owner.navigation == ticket)
    await search.value
    #expect(find.state == .ready && find.canSearch)
    #expect(display.focus?.id == focus.id && display.focus?.selectionLength == 0)
    #expect(display.reading?.anchor == initial)
    #expect(try owner.perform(.read).anchor == initial)
    try #require(await display.progress.flush() == .saved)
    let cold = LibraryStore(root: root, scope: .ordinary)
    let saved = try await cold.localFile(document, permit: owner.permit())
    #expect(saved.history.windows[owner.id]?.passage.position == initial)
    #expect(saved.history.focused[opened.revision]?.passage.position == initial)
}

@Test(arguments: [false, true]) @MainActor
func findChecksForARoundTripWhileExtractingTheDestination(returning: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    let focus = try #require(display.focus)
    let next = try #require(try await owner.find("Before you begin")).position
    let find = WindowFind(display: display)
    try find.begin()
    try find.edit("footbridge")
    let ticket = owner.navigation
    let search = try find.search()
    // Let the current-page match finish but hold the extraction for its visit.
    await withCheckedContinuation { ready in
        DispatchQueue.main.async {
            SourcePDF.workQueue.async {
                SourcePDF.workQueue.suspend()
                ready.resume()
            }
        }
    }
    do {
        defer { SourcePDF.workQueue.resume() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while owner.navigation == ticket {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        try #require(find.isSearching && display.reading?.anchor == focus.position)
        var style = try #require(display.reading?.style)
        style.pointSize = 25
        try display.setStyle(style)
        if returning {
            _ = try display.observeReaderViewport(next, from: focus)
            try #require(display.reading?.anchor == next && next != focus.position)
        }
        _ = try display.observeReaderViewport(focus.position, from: focus)
        try #require(display.reading?.anchor == focus.position && display.focus?.id == focus.id)
    }
    await search.value
    #expect(display.reading?.style.pointSize == 25)
    if returning {
        #expect(find.state == .ready)
        #expect(display.reading?.anchor == focus.position && display.focus?.id == focus.id)
    } else {
        #expect(find.state == .found(page: 0, wrapped: false))
        #expect(display.focus?.selectionLength == "footbridge".utf16.count)
    }
}

@Test @MainActor
func findUsesTheViewportAtSubmissionAndLetsTheReaderSearchAgain() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let opened = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    let focus = try #require(display.focus)
    let later = try #require(opened.page.blocks.last?.id)
    let find = WindowFind(display: display)
    try find.begin()
    try find.edit("station log")
    let search = try find.search()
    // Keep the main actor until both observations have been accepted.
    _ = try display.observeReaderViewport(later, from: focus)
    try #require(display.reading?.anchor == later && later != opened.anchor)
    _ = try display.observeReaderViewport(opened.anchor, from: focus)
    await search.value
    #expect(find.state == .ready && display.focus?.id == focus.id)
    #expect(display.reading?.anchor == opened.anchor)
    try await find.search().value
    #expect(find.state == .found(page: 3, wrapped: false))
    #expect(display.focus?.selectionLength == "station log".utf16.count)
}
