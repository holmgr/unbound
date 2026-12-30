import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(arguments: [false, true]) @MainActor
func goWaitingForAnOriginalTurnYieldsToALaterSelection(adjacent: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original), mode: .original))
    try await display.presentCurrent()
    try await display.go(to: 2)
    let diagram = try #require(display.focus)
    let text = try #require(try await owner.find(adjacent ? "station log" : "painted scale")).position
    try #require(text.page == (adjacent ? 3 : 2) && text.offset > 0)

    SourcePDF.workQueue.suspend()
    display.observeOriginalPage(SourcePosition(page: 3, offset: 0), from: diagram) {
        Issue.record("Unexpected page failure")
    }
    // The selection runs on the main actor only after Go suspends on the turn.
    var selected: ReadingFocus?
    let selection = Task {
        defer { SourcePDF.workQueue.resume() }
        try #require(display.hasPendingOriginalPosition && display.visiblePage == 3)
        try display.selectInOriginal(text, from: diagram) { selected = $0 }
    }
    await #expect(throws: ReadingError.stale) { try await display.go(to: 1) }
    try await selection.value
    await display.waitForOriginalPosition()
    try #require(selected?.position == text)
    #expect(try owner.perform(.read).anchor == text)
    #expect(display.reading?.anchor == text && display.focus?.id == selected?.id)
}

@Test @MainActor
func goSubmittedAfterAnAdjacentSelectionStartsFromItsAcceptedPosition() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original), mode: .original))
    try await display.presentCurrent()
    try await display.go(to: 2)
    let diagram = try #require(display.focus)
    let text = try #require(try await owner.find("station log")).position
    var selected: ReadingFocus?
    try display.selectInOriginal(text, from: diagram) { selected = $0 }
    try #require(display.hasPendingOriginalPosition)
    try await display.go(to: 1)
    #expect(selected?.position == text)
    #expect(display.reading?.anchor.page == 1 && display.focus?.position.page == 1)
}

@Test(arguments: [false, true], [SearchDirection.forward, .backward]) @MainActor
func findStartsAtTheAdjacentSelectionSubmittedBeforeIt(turnFirst: Bool, direction: SearchDirection)
    async throws
{
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original), mode: .original))
    try await display.presentCurrent()
    try await display.go(to: 2)
    let diagram = try #require(display.focus)
    let text = try #require(try await owner.find("station log")).position
    try #require(text.page == 3 && text.offset > 0)
    // The heading precedes the selected text on the same page. Searching
    // backward from the page start would have to wrap to reach it.
    let phrase = direction == .forward ? "painted scale" : "Keeping a notebook"
    let expected = try #require(try await owner.find(phrase)).position
    let find = WindowFind(display: display)
    try find.begin()
    try find.edit(phrase)
    if turnFirst {
        display.observeOriginalPage(SourcePosition(page: 3, offset: 0), from: diagram) {
            Issue.record("Unexpected page failure")
        }
    }
    var selected: ReadingFocus?
    try display.selectInOriginal(text, from: diagram) { selected = $0 }
    try #require(display.hasPendingOriginalPosition && display.focus?.id == diagram.id)
    let search = try find.search(direction)
    try #require(find.isSearching)
    await search.value
    await display.waitForOriginalPosition()
    try #require(selected?.position == text)
    #expect(find.state == .found(page: direction == .forward ? 2 : 3, wrapped: direction == .forward))
    #expect(try owner.perform(.read).anchor == expected)
    #expect(display.focus?.position == expected && display.focus?.selectionLength == phrase.utf16.count)
}

@Test(arguments: [false, true]) @MainActor
func findWaitingForOriginalYieldsToANewerSelectionEvenAtTheSameOffset(reselecting: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original), mode: .original))
    try await display.presentCurrent()
    try await display.go(to: 2)
    let diagram = try #require(display.focus)
    let text = try #require(try await owner.find("station log")).position
    let find = WindowFind(display: display)
    try find.begin()
    try find.edit("painted scale")
    let search: Task<Void, Never>
    var selected: ReadingFocus?
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        display.observeOriginalPage(SourcePosition(page: 3, offset: 0), from: diagram) {
            Issue.record("Unexpected page failure")
        }
        if reselecting {
            try display.selectInOriginal(text, from: diagram) { _ in Issue.record("Stale selection") }
        }
        search = try find.search()
        try await Task {
            try #require(display.hasPendingOriginalPosition && find.isSearching)
            try display.selectInOriginal(text, from: diagram) { selected = $0 }
        }.value
    }
    await search.value
    await display.waitForOriginalPosition()
    try #require(selected?.position == text)
    #expect(find.state == .ready)
    #expect(display.reading?.anchor == text && display.focus?.id == selected?.id)
}

private enum OriginalCenter: CaseIterable {
    case beforeFind, afterFind, both, confirmsSelection
}

@Test(arguments: OriginalCenter.allCases) @MainActor
private func findOnlyFollowsAnOmittedLineFallbackThatPrecedesIt(_ center: OriginalCenter) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original), mode: .original))
    try await display.presentCurrent()
    try await display.go(to: 2)
    let diagram = try #require(display.focus)
    let heading = SourcePosition(page: 3, offset: 0)
    let passage = try #require(try await owner.find("station log")).position
    let expected = try #require(try await owner.find("painted scale")).position
    let find = WindowFind(display: display)
    try find.begin()
    try find.edit("painted scale")
    let search: Task<Void, Never>
    var selected: ReadingFocus?
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        func turn() {
            display.observeOriginalPage(heading, from: diagram) { Issue.record("Unexpected turn failure") }
        }
        // The running header has no Reader range. Centering its page can
        // supply a fallback, even when the selection task hasn't changed.
        try display.selectInOriginal(center == .confirmsSelection ? passage : heading, from: diagram) {
            selected = $0
        }
        if center == .beforeFind || center == .both { turn() }
        search = try find.search()
        try await Task {
            try #require(display.hasPendingOriginalPosition && find.isSearching)
            if center != .beforeFind { turn() }
        }.value
    }
    await search.value
    await display.waitForOriginalPosition()
    #expect(selected?.position == (center == .confirmsSelection ? passage : nil))
    if center == .beforeFind || center == .confirmsSelection {
        #expect(find.state == .found(page: 2, wrapped: true))
        #expect(display.reading?.anchor == expected)
    } else {
        #expect(find.state == .ready)
        #expect(display.focus?.selectionLength == 0)
        #expect(display.reading?.anchor == heading)
    }
    #expect(try owner.perform(.read).anchor == display.reading?.anchor)
}

@Test(arguments: [false, true]) @MainActor
func cancellingFindDuringAnAdjacentSelectionDoesNotWaitForExtraction(lock: Bool) async throws {
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { owner.close() }
    try await owner.unlock()
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original), mode: .original))
    try await display.presentCurrent()
    try await display.go(to: 2)
    let diagram = try #require(display.focus)
    let text = try #require(try await owner.find("station log")).position
    let find = WindowFind(display: display)
    try find.begin()
    try find.edit("painted scale")
    var selected: ReadingFocus?
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        try display.selectInOriginal(text, from: diagram) { selected = $0 }
        let search = try find.search()
        var finished = false
        let completion = Task {
            await search.value
            finished = true
        }
        try await Task {
            try #require(display.hasPendingOriginalPosition && find.isSearching)
            if lock { owner.lock() } else { find.cancel() }
        }.value
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !finished {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        await completion.value
        #expect(find.state == .ready && selected == nil)
    }
    await display.waitForOriginalPosition()
    if lock {
        #expect(find.focus == nil && find.query.isEmpty)
        #expect(display.reading == nil && display.focus == nil && selected == nil)
    } else {
        #expect(selected?.position == text && display.reading?.anchor == text)
    }
}
