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
