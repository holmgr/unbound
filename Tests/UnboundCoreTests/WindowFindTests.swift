import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test @MainActor
func findReportsTheMixedScanGapWithoutMovingTheReader() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let find = WindowFind(display: display)
    let opening = try await owner.open(OpenPDF(data: mixedScanPDF()))
    try await display.presentCurrent()
    try find.begin()
    let focusID = try #require(find.focus)
    try find.edit("The first bud opened")
    try await find.search().value
    #expect(find.state == .incomplete(pages: 1, firstPage: 1))
    #expect(find.pageToInspect == 1)
    #expect(display.reading?.anchor == opening.anchor)
    let cancelled = try find.inspectGap(on: 1, from: focusID)
    try find.edit("A second impression")
    await cancelled.value
    #expect(find.state == .ready && find.pageToInspect == nil)
    #expect(display.reading?.anchor == opening.anchor && display.reading?.mode == .reader)
    #expect(throws: ReadingError.stale) { try find.inspectGap(on: 1, from: focusID) }
    try await find.search().value
    #expect(find.state == .found(page: 2, wrapped: false))
    try find.edit("The first bud opened")
    try await find.search(.backward).value
    #expect(display.reading?.anchor.page == 2)
    try await find.inspectGap(on: 1, from: focusID).value
    #expect(display.reading?.anchor.page == 1 && display.reading?.mode == .original)
    #expect(find.focus == nil && find.pageToInspect == nil)
    try await display.navigate(.back)
    #expect(display.reading?.anchor == opening.anchor && !display.canNavigate(.back))
}

@Test @MainActor
func inspectingAFindGapReplacesForwardOnlyWhenTheJumpCommits() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let find = WindowFind(display: display)
    try await owner.open(OpenPDF(data: mixedScanPDF()))
    try await display.presentCurrent()
    let origin = try #require(try await owner.find("garden notebook")).position
    try await display.follow(origin, from: #require(display.focus))
    try await display.go(to: 2)
    try await display.navigate(.back)
    try find.begin()
    let focusID = try #require(find.focus)
    try find.edit("The first bud opened")
    try await find.search().value
    let cancelled = try find.inspectGap(on: 1, from: focusID)
    find.cancel()
    await cancelled.value
    #expect(display.reading?.anchor == origin)
    #expect(!display.canNavigate(.back) && display.canNavigate(.forward))

    try await find.inspectGap(on: 1, from: focusID).value
    try #require(display.reading?.anchor.page == 1 && display.reading?.mode == .original)
    #expect(!display.canNavigate(.forward))
    try #require(display.canNavigate(.back))
    try await display.navigate(.back)
    #expect(display.reading?.anchor == origin && display.reading?.mode == .original)
    try await display.navigate(.forward)
    #expect(display.reading?.anchor.page == 1 && !display.canNavigate(.forward))
}

@Test(arguments: [true, false]) @MainActor
func findClearsAnUnsearchableDocumentAndItsInspectionOnLockOrReplacement(lock: Bool) async throws {
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let find = WindowFind(display: display)
    try await owner.unlock()
    let start = try await owner.open(OpenPDF(data: FindManual.pdf(withText: false)))
    try await display.presentCurrent()
    try find.begin()
    let focusID = try #require(find.focus)
    try find.edit("A second impression")
    try await find.search().value
    #expect(find.state == .noSearchableText(firstPage: 0))
    #expect(display.reading?.anchor == start.anchor)
    if lock {
        let inspection = try find.inspectGap(on: 0, from: focusID)
        owner.lock()
        await inspection.value
        #expect(display.reading == nil)
        #expect(throws: ReadingError.locked) { try find.inspectGap(on: 0, from: focusID) }
    }
    if lock { try await owner.unlock() }
    let fresh = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    #expect(find.focus == nil && find.query.isEmpty && find.state == .ready && find.pageToInspect == nil)
    #expect(display.reading?.anchor == fresh.anchor && display.reading?.mode == .reader)
    #expect(throws: ReadingError.stale) { try find.inspectGap(on: 0, from: focusID) }
}

@Test @MainActor
func anOldFindActionCannotInspectAnotherPrivateOpeningWithTheSameGap() async throws {
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let find = WindowFind(display: display)
    func openAndSearch() async throws {
        try await owner.unlock()
        try await owner.open(OpenPDF(data: FindManual.pdf(withText: true)))
        try await display.presentCurrent()
        try find.begin()
        try find.edit("A second impression")
        try await find.search().value
        try #require(find.pageToInspect == 1)
    }

    try await openAndSearch()
    let focusID = try #require(find.focus)
    let inspect = { try find.inspectGap(on: 1, from: focusID) }
    owner.lock()
    try await openAndSearch()
    #expect(throws: ReadingError.stale) { try inspect() }
    try #require(display.reading?.mode == .reader)
    let current = try #require(find.focus)
    try await find.inspectGap(on: 1, from: current).value
    #expect(display.reading?.mode == .original)
}

@Test @MainActor
func scrollingDuringFindGapInspectionKeepsTheNewReaderPosition() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let find = WindowFind(display: display)
    let opened = try await owner.open(OpenPDF(data: FindManual.pdf(withText: true)))
    try await display.presentCurrent()
    let origin = try #require(display.focus)
    let later = try #require(opened.page.blocks.last?.id)
    try #require(later != origin.position)
    try find.begin()
    try find.edit("A second impression")
    try await find.search().value
    try #require(find.pageToInspect == 1)
    let focusID = try #require(find.focus)
    let inspection: Task<Void, Never>
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        let navigation = owner.navigation
        inspection = try find.inspectGap(on: 1, from: focusID)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while owner.navigation == navigation {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        _ = try display.observeReaderViewport(later, from: origin)
        try #require(display.reading?.anchor == later)
    }
    await inspection.value
    #expect(display.reading?.anchor == later && display.reading?.mode == .reader)
    #expect(!display.canNavigate(.back))
    #expect(find.pageToInspect == 1)
}

@Test @MainActor
func findUsesTheCurrentAnchorAndReportsDirectionWrappingAndNoMatches() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let find = WindowFind(display: display)
    #expect(throws: ReadingError.empty) { try find.begin() }
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.duplicated)))
    try await display.presentCurrent()
    try find.begin()
    let focus = try #require(find.focus)
    try find.begin()
    #expect(find.focus != focus)
    try find.edit("Compare the two readings")
    try await find.search().value
    #expect(find.state == .found(page: 1, wrapped: false))
    #expect(display.reading?.anchor.page == 1)
    #expect(display.focus?.selectionLength == 24)
    try await find.search().value
    #expect(find.state == .found(page: 2, wrapped: false))
    try await find.search().value
    #expect(find.state == .found(page: 1, wrapped: true))
    try await display.setMode(.original)
    try await find.search(.backward).value
    #expect(find.state == .found(page: 2, wrapped: true))
    #expect(display.reading?.mode == .original)
    let prior = try #require(display.reading?.anchor)
    try find.edit("unusual spelling")
    try await find.search().value
    #expect(find.state == .noMatches)
    #expect(display.reading?.anchor == prior)
    try find.edit("    ")
    #expect(!find.canSearch)
    try await find.search().value
    #expect(find.state == .ready)
    try find.edit(String(repeating: "a", count: 1025))
    #expect(find.state == .tooLong && !find.canSearch)
    #expect(find.query.utf16.count <= 1024)
    find.dismiss()
    #expect(find.focus == nil && find.query.isEmpty)
    #expect(throws: ReadingError.stale) { try find.edit("ignored") }
}

@Test(arguments: [true, false]) @MainActor
func anEarlierFindCannotTakeOverANewOriginalPosition(selecting: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    try await display.inspectOriginal(on: 2, from: #require(display.focus))
    let diagram = try #require(display.focus)
    let notebook = try #require(try await owner.find("station log"))
    try #require(notebook.position.page == 3 && diagram.position.page == 2)

    let find = WindowFind(display: display)
    try find.begin()
    try find.edit("painted scale")
    let earlier = try find.search()
    // The result is on the extracted diagram. The new position still needs
    // its page, so neither the focus nor the anchor has changed yet.
    let destination = selecting ? notebook.position : SourcePosition(page: 3, offset: 0)
    var selected: ReadingFocus?
    if selecting {
        try display.selectInOriginal(destination, from: diagram) { selected = $0 }
    } else {
        display.observeOriginalPage(destination, from: diagram) { Issue.record("Unexpected page failure") }
    }
    try #require(display.focus?.id == diagram.id && display.reading?.anchor == diagram.position)
    await earlier.value
    #expect(find.state == .ready)
    try await display.setMode(.reader)
    if selecting { #expect(selected?.position == destination) }
    #expect(try owner.perform(.read).anchor == destination)
    #expect(display.focus?.position == destination && display.focus?.selectionLength == 0)

    try await find.search().value
    #expect(find.state == .found(page: 2, wrapped: true))
    #expect(display.focus?.selectionLength == "painted scale".utf16.count)
}

@Test(.libraryFixture, arguments: [ReadingMode.original, .reader]) @MainActor
func turningAPageDuringFindDestinationExtractionKeepsTheNewPosition(mode: ReadingMode) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Guide.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let store = LibraryStore(root: space.root.appending(component: "library"), scope: .ordinary)
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let files = LocalFiles()
    let opened = try await owner.openFile(file, using: files)
    try await display.presentCurrent()
    try await owner.rememberLocal(in: store, using: files)
    try display.progress.begin(in: store)
    display.isFocused = { true }
    if mode == .original {
        try await display.inspectOriginal(on: 2, from: #require(display.focus))
    } else {
        try await display.go(to: 2)
    }
    let diagram = try #require(display.focus)
    let navigation = owner.navigation
    let find = WindowFind(display: display)
    try find.begin()
    try find.edit("painted scale")
    let earlier = try find.search()
    // Queue a barrier behind the current page match, before its main-actor
    // continuation requests a second extraction to visit the result.
    await withCheckedContinuation { ready in
        DispatchQueue.main.async {
            SourcePDF.workQueue.async {
                SourcePDF.workQueue.suspend()
                ready.resume()
            }
        }
    }
    let destination = SourcePosition(page: 3, offset: 0)
    do {
        defer { SourcePDF.workQueue.resume() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while owner.navigation == navigation {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        try #require(find.isSearching && display.reading?.anchor == diagram.position)
        if mode == .original {
            display.observeOriginalPage(destination, from: diagram) {
                Issue.record("Unexpected page failure")
            }
            try #require(display.hasPendingOriginalPosition)
        } else {
            // Reader already has the destination in its slice and can commit it immediately.
            try await display.follow(destination, from: diagram)
            try #require(display.reading?.anchor == destination)
        }
    }
    await earlier.value
    #expect(find.state == .ready)
    try await display.setMode(.reader)
    #expect(try owner.perform(.read).anchor == destination)
    #expect(display.reading?.anchor == destination && display.focus?.selectionLength == 0)
    try #require(await display.progress.flush() == .saved)
    let saved = try await store.localFile(opened.document, permit: owner.permit())
    #expect(saved.history.windows[owner.id]?.passage.position == destination)
    #expect(saved.history.focused[opened.revision]?.passage.position == destination)
    try await find.search().value
    #expect(find.state == .found(page: 2, wrapped: true))
}

@Test @MainActor
func findSubmittedDuringAnOriginalTurnWrapsFromTheNewPage() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    try await display.inspectOriginal(on: 2, from: #require(display.focus))
    let diagram = try #require(display.focus)
    let find = WindowFind(display: display)
    try find.begin()
    try find.edit("painted scale")
    let search: Task<Void, Never>
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        display.observeOriginalPage(SourcePosition(page: 3, offset: 0), from: diagram) {
            Issue.record("Unexpected page failure")
        }
        try #require(display.hasPendingOriginalPosition && display.reading?.anchor == diagram.position)
        search = try find.search()
        #expect(find.isSearching)
    }
    await search.value
    await display.waitForOriginalPosition()
    #expect(find.state == .found(page: 2, wrapped: true))
    #expect(try owner.perform(.read).anchor.page == 2)
    #expect(display.focus?.position == display.reading?.anchor)
    #expect(display.focus?.selectionLength == "painted scale".utf16.count)
}

@Test(arguments: [SearchDirection.forward, .backward]) @MainActor
func findUsesThePendingOriginalPageToChooseBetweenRepeatedPassages(direction: SearchDirection) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.duplicated), mode: .original))
    try await display.presentCurrent()
    let find = WindowFind(display: display)
    try find.begin()
    try find.edit("Compare the two readings")
    let origin = try #require(display.focus)
    display.observeOriginalPage(SourcePosition(page: 2, offset: 0), from: origin) {
        Issue.record("Unexpected page failure")
    }
    try await find.search(direction).value
    let page = direction == .forward ? 2 : 1
    #expect(find.state == .found(page: page, wrapped: false))
    #expect(display.reading?.anchor.page == page && display.focus?.selectionLength == 24)
}

private enum FindInterruption: CaseIterable, Sendable {
    case turn, returnToPage, go, cancel, dismiss, lock, replaceView
}

@Test(arguments: FindInterruption.allCases) @MainActor
private func findWaitingForAnOriginalTurnYieldsToLaterInput(_ change: FindInterruption) async throws {
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { owner.close() }
    try await owner.unlock()
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original), mode: .original))
    try await display.presentCurrent()
    let origin = try #require(display.focus)
    let find = WindowFind(display: display)
    try find.begin()
    try find.edit("painted scale")
    let page = SourcePosition(page: 3, offset: 0)
    let later = SourcePosition(page: 1, offset: 0)
    func turn(to position: SourcePosition) {
        display.observeOriginalPage(position, from: origin) { Issue.record("Unexpected page failure") }
    }
    let search: Task<Void, Never>
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        turn(to: page)
        search = try find.search()
        // Let Find start while the first page is still waiting for extraction.
        try await Task {
            try #require(find.isSearching && display.hasPendingOriginalPosition)
            switch change {
            case .turn: turn(to: later)
            case .returnToPage:
                turn(to: later)
                turn(to: page)
            case .go: break
            case .cancel: find.cancel()
            case .dismiss: find.dismiss()
            case .lock: owner.lock()
            case .replaceView: try await display.presentCurrent()
            }
        }.value
    }
    if change == .go { try await display.go(to: page.page) }
    await search.value
    await display.waitForOriginalPosition()
    #expect(find.state == .ready)
    if change == .dismiss || change == .lock { #expect(find.focus == nil && find.query.isEmpty) }
    if change == .lock {
        #expect(display.reading == nil && display.focus == nil)
        return
    }
    let expected = change == .turn ? later : change == .replaceView ? origin.position : page
    #expect(display.reading?.anchor.page == expected.page && display.focus?.selectionLength == 0)
    #expect(try owner.perform(.read).anchor == display.reading?.anchor)
}

@Test @MainActor
func newFindInputAndLockCancelWorkBeforeAnyLateMatchCanNavigate() async throws {
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let find = WindowFind(display: display)
    #expect(throws: ReadingError.locked) { try find.begin() }
    try await owner.unlock()
    let start = try await owner.open(OpenPDF(data: ScaleManual.text()))
    try await display.presentCurrent()
    try find.begin()
    try find.edit("Station 300")
    let old = try find.search()
    #expect(find.isSearching)
    try find.edit("Station 4")
    await old.value
    #expect(find.state == .ready && display.reading?.anchor == start.anchor)
    let cancelled = try find.search()
    find.cancel()
    await cancelled.value
    #expect(find.state == .ready && display.reading?.anchor == start.anchor)
    let moving = try find.search()
    try await display.go(to: 30)
    await moving.value
    #expect(display.reading?.anchor.page == 30)
    try find.edit("Station 300")
    let pending = try find.search()
    owner.lock()
    #expect(find.focus == nil && find.query.isEmpty && !find.isSearching)
    #expect(throws: ReadingError.locked) { try find.edit("ignored") }
    #expect(throws: ReadingError.locked) { _ = try find.search() }
    try await owner.unlock()
    let fresh = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    await pending.value
    #expect(display.reading?.anchor == fresh.anchor)
    #expect(find.state == .ready && find.query.isEmpty)
    try find.begin()
    try find.edit("Another input")
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.deleted)))
    #expect(find.query.isEmpty && find.focus == nil)
}
