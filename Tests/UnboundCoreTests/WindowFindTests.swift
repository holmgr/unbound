import Foundation
import Testing
import UnboundCore
import UnboundFixtures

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
