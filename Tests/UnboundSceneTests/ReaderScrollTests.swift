import AppKit
import PDFKit
import Testing
import UnboundFixtures

@testable import UnboundCore
@testable import UnboundRendering
@testable import UnboundViews

@MainActor private struct ScrollingReader {
    private let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let store: LibraryStore
    let scene: OrdinaryScene
    var reader: ReaderWindow { scene.reader }

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        store = LibraryStore(root: directory.appending(component: "library"), scope: .ordinary)
        scene = OrdinaryScene(dark: false, width: 690, height: 500, store: store)
    }

    func close() {
        scene.close()
        try? FileManager.default.removeItem(at: directory)
    }

    func duringExpansion<Result>(
        _ command: @MainActor (NativeReader, SourcePosition) async throws -> Result
    ) async throws -> Result {
        let file = directory.appending(component: "Stations.pdf")
        try ScaleManual.text().write(to: file)
        await reader.openFile(file).value
        await reader.remember()?.value
        try await scene.settle {
            reader.rememberedDocument != nil && !reader.display.isExpanding
                && scene.child(NSTextView.self)?.string.contains("Station 4") == true
        }
        reader.checkFocus { true }
        let canvas = try #require(scene.child(NativeReader.self))
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        try canvas.reveal(SourcePosition(page: 2, offset: 0), distanceFromTop: 0)
        let first = try #require(canvas.visiblePosition)
        try #require(first.page == 2)
        try await scene.settle {
            reader.display.isExpanding && reader.display.reading?.anchor == first
                && reader.display.progress.status == .saved && !reader.hasPendingWrites
        }
        // TextKit already has this next page. Issue the command before the
        // neighboring pages can finish extracting or another redraw can run.
        try canvas.reveal(SourcePosition(page: 3, offset: 0), distanceFromTop: 0)
        let visible = try #require(canvas.visiblePosition)
        try #require(visible.page == 3 && visible.offset > 0)
        return try await command(canvas, visible)
    }
}

@Test(.hostedScene) @MainActor
func quickBookmarkCapturesTheVisibleReaderScrollDuringExpansion() async throws {
    let fixture = try ScrollingReader()
    defer { fixture.close() }
    let reader = fixture.reader
    let (visible, saving) = try await fixture.duringExpansion { _, visible in
        (visible, try #require(reader.addBookmark()))
    }
    await saving.value
    let entries = try await reader.session.bookmarks(in: fixture.store)
    try #require(entries.count == 1)
    #expect(entries.first?.position == visible)
    try await fixture.scene.settle {
        !reader.display.isExpanding && reader.display.reading?.anchor == visible
            && fixture.scene.child(NSTextView.self)?.string.contains("Station 5") == true
    }
    #expect(await reader.finishWrites())
    #expect(fixture.scene.child(NativeReader.self)?.visiblePosition == visible)
    #expect(reader.problem == nil)
}

@Test(.hostedScene) @MainActor
func readerClosingKeepsTheVisibleReaderScrollDuringExpansion() async throws {
    let fixture = try ScrollingReader()
    defer { fixture.close() }
    let reader = fixture.reader
    let windows = ReaderWindows {
        Issue.record("Unexpected save failure")
        return false
    }
    windows.attach(reader)
    let (document, visible) = try await fixture.duringExpansion { _, visible in
        let document = try #require(reader.rememberedDocument)
        reader.checkFocus { false }
        windows.close(reader)
        return (document, visible)
    }
    try #require(await windows.finishWrites() && reader.session.isClosed)
    let store = LibraryStore(root: fixture.store.root, scope: .ordinary)
    for restoring in [false, true] {
        let session = WindowSession(scope: .ordinary, id: restoring ? reader.session.id : UUID())
        defer { session.close() }
        let opened = try await session.reopenLocal(
            document, from: store, using: LocalFiles(), restoring: restoring)
        #expect(opened.anchor == visible)
    }
}

@Test(.hostedScene) @MainActor
func switchingToOriginalKeepsTheVisibleReaderScrollDuringExpansion() async throws {
    let fixture = try ScrollingReader()
    defer { fixture.close() }
    let display = fixture.reader.display
    let (visible, switching) = try await fixture.duringExpansion { _, visible in
        let switching = Task { try await display.setMode(.original) }
        try await fixture.scene.settle { display.reading?.mode == .original }
        return (visible, switching)
    }
    try await switching.value
    try await fixture.scene.settle { fixture.scene.child(OriginalReader.self)?.pageIndex != nil }
    #expect(await fixture.reader.finishWrites())
    #expect(display.reading?.anchor == visible)
    #expect(fixture.scene.child(OriginalReader.self)?.pageIndex == visible.page)
    #expect(fixture.reader.problem == nil)
}

@Test(.hostedScene) @MainActor
func aLaterSelectionSupersedesTheVisibleReaderScrollDuringExpansion() async throws {
    let fixture = try ScrollingReader()
    defer { fixture.close() }
    let reader = fixture.reader
    let selected = try await fixture.duringExpansion { canvas, visible in
        let text = try #require(fixture.scene.child(NSTextView.self))
        let range = (text.string as NSString).range(of: "Record 23.")
        try #require(range.location != NSNotFound)
        text.setSelectedRange(range)
        let selection = try #require(canvas.selectionStart)
        try #require(selection.page == visible.page && selection != visible)
        return selection
    }
    try await fixture.scene.settle { !reader.display.isExpanding && !reader.hasPendingWrites }
    #expect(reader.display.reading?.anchor == selected)
    #expect(fixture.scene.child(NativeReader.self)?.selectionStart == selected)
    #expect(reader.problem == nil)
    // The selection supersedes the clip's anchor, but the next pages are still needed.
    try await fixture.scene.settle {
        fixture.scene.child(NSTextView.self)?.string.contains("Station 7") == true
    }
    #expect(reader.display.reading?.anchor == selected)
    #expect(fixture.scene.child(NativeReader.self)?.selectionStart == selected)
}

@Test(.hostedScene) @MainActor
func aPendingGoSurvivesAnotherReaderScrollDuringExpansion() async throws {
    let fixture = try ScrollingReader()
    defer { fixture.close() }
    let reader = fixture.reader
    let jump = try await fixture.duringExpansion { canvas, _ in
        let ticket = reader.session.navigation
        let jump = Task { try await reader.display.go(to: 12) }
        try await fixture.scene.settle { reader.session.navigation != ticket }
        // A clip change is a passive observation, even while Go is waiting.
        try canvas.reveal(SourcePosition(page: 1, offset: 0), distanceFromTop: 0)
        try #require(canvas.visiblePosition?.page == 1)
        return jump
    }
    try await jump.value
    try await fixture.scene.settle { fixture.scene.child(NativeReader.self)?.selectionStart?.page == 12 }
    #expect(await reader.finishWrites())
    #expect(reader.display.reading?.anchor.page == 12)
    #expect(reader.problem == nil)
}

@Test(.hostedScene) @MainActor
func keyboardScrollingCommitsTheLastVisibleLineWithoutMovingTheSelection() async throws {
    let fixture = try ScrollingReader()
    defer { fixture.close() }
    let reader = fixture.reader
    let visible = try await fixture.duringExpansion { canvas, _ in
        let text = try #require(fixture.scene.child(NSTextView.self))
        let selected = text.selectedRange()
        let focus = try #require(reader.display.focus)
        let ticket = reader.session.navigation
        text.scrollToBeginningOfDocument(nil)
        let top = try #require(canvas.visiblePosition)
        try #require(top.page == 0)
        #expect(reader.display.reading?.anchor == top)
        #expect(try reader.session.perform(.read).anchor == top)
        #expect(reader.session.navigation == ticket && reader.display.focus?.id == focus.id)
        #expect(text.selectedRange() == selected)
        return top
    }
    try await fixture.scene.settle { !reader.display.isExpanding && !reader.hasPendingWrites }
    #expect(reader.display.reading?.anchor == visible && reader.problem == nil)
}

@Test(.hostedScene) @MainActor
func scrollingBackToTheFirstDrawnPageQueuesItsNeighborsImmediately() async throws {
    let scene = OrdinaryScene(dark: false, width: 690, height: 500)
    defer { scene.close() }
    let display = scene.reader.display
    try await display.session.open(OpenPDF(data: ScaleManual.text()))
    try await display.presentCurrent()
    try await display.go(to: 6)
    try await scene.settle {
        scene.child(NativeReader.self)?.selectionStart?.page == 6 && display.slice?.pages == 3..<10
    }
    let canvas = try #require(scene.child(NativeReader.self))
    try canvas.reveal(SourcePosition(page: 3, offset: 0), distanceFromTop: 0)
    let visible = try #require(canvas.visiblePosition)
    try #require(visible.page == 3)
    #expect(display.reading?.anchor == visible)
    #expect(display.isExpanding)
    try await scene.settle { !display.isExpanding && display.slice?.pages == 0..<7 }
    #expect(canvas.visiblePosition == visible && display.reading?.anchor == visible)
    #expect(scene.reader.problem == nil)
}

@Test(.hostedScene) @MainActor
func scrollingWhileFindHasFocusPreservesItsEditorAndHighlightDuringExpansion() async throws {
    let scene = OrdinaryScene(dark: true, width: 690, height: 500)
    defer { scene.close() }
    let display = scene.reader.display
    let finder = scene.reader.finder
    try await display.session.open(OpenPDF(data: ScaleManual.text()))
    try await display.presentCurrent()
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart != nil }
    let canvas = try #require(scene.child(NativeReader.self))
    let text = try #require(scene.child(NSTextView.self))
    try finder.begin()
    try await scene.settle { (scene.window.firstResponder as? NSTextView)?.isFieldEditor == true }
    let editor = try #require(scene.window.firstResponder as? NSTextView)
    let query = "Record 1."
    editor.insertText(query, replacementRange: NSRange(location: 0, length: 0))
    try await scene.settle { finder.query == query }
    try await finder.search().value
    let hit = try #require(display.focus)
    try await scene.settle {
        canvas.selectionStart == hit.position && text.selectedRange().length == query.utf16.count
    }
    let range = text.selectedRange()
    try canvas.reveal(SourcePosition(page: 3, offset: 0), distanceFromTop: 0)
    let visible = try #require(canvas.visiblePosition)
    try #require(visible.page == 3)
    #expect(display.reading?.anchor == visible)
    try await scene.settle { !display.isExpanding && text.string.contains("Station 7") }
    #expect(scene.window.firstResponder === editor)
    #expect(display.focus?.id == hit.id && display.focus?.selectionLength == query.utf16.count)
    #expect(text.selectedRange() == range && canvas.selectionStart == hit.position)
    #expect(canvas.visiblePosition == visible && display.reading?.anchor == visible)
    #expect(scene.reader.problem == nil)
}

@Test(.hostedScene) @MainActor
func coveringAShortFinalPageDoesNotPromoteTheLineAboveTheDestination() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    let file = root.appending(component: "Guide.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let store = LibraryStore(root: root.appending(component: "library"), scope: .ordinary)
    let scene = OrdinaryScene(dark: false, width: 1200, store: store, toolbar: true)
    defer { scene.close() }
    let reader = scene.reader
    func control(_ id: String) -> AnyObject? { scene.element(id, windowRoot: true) }
    await reader.openFile(file).value
    try await scene.settle { control("page.current") != nil }
    try await reader.display.go(to: 3)
    try await scene.settle { control("page.next")?.isAccessibilityEnabled?() == false }
    let canvas = try #require(scene.child(NativeReader.self))
    let focus = try #require(reader.display.focus)
    try #require(focus.position.page == 3)
    #expect(reader.display.reading?.anchor == focus.position)
    _ = control("toolbar.bookmarks")?.accessibilityPerformPress?()
    #expect(reader.display.reading?.anchor == focus.position)
    try await scene.settle { scene.element("bookmarks.done") != nil && control("page.current") == nil }
    #expect(canvas.isHiddenOrHasHiddenAncestor)
    #expect(reader.display.reading?.anchor == focus.position)
    try #require(scene.element("bookmarks.done")?.accessibilityPerformPress?() == true)
    #expect(!canvas.isHiddenOrHasHiddenAncestor)
    #expect(reader.display.reading?.anchor == focus.position)
    try await scene.settle { control("toolbar.find") != nil }
    #expect(reader.display.reading?.anchor == focus.position)
    #expect(canvas.selectionStart == focus.position && reader.display.focus?.id == focus.id)
    // The first real scroll after uncovering the page must still take effect.
    try canvas.reveal(SourcePosition(page: 0, offset: 0), distanceFromTop: 0)
    let visible = try #require(canvas.visiblePosition)
    try #require(visible.page == 0)
    #expect(reader.display.reading?.anchor == visible && reader.problem == nil)
}

@Test(.hostedScene) @MainActor
func aCoveredReaderDoesNotReportClipChangesToTheWindow() async throws {
    let fixture = try ScrollingReader()
    defer { fixture.close() }
    let reader = fixture.reader
    let visible = try await fixture.duringExpansion { canvas, visible in
        let report = try #require(canvas.onPosition)
        let select = try #require(canvas.onSelection)
        let ticket = reader.session.navigation
        reader.showLibrary()
        try await fixture.scene.settle { canvas.isHiddenOrHasHiddenAncestor }
        // Callbacks from the previous layout arrive after Library covers Reader.
        report(SourcePosition(page: 1, offset: 0))
        select(SourcePosition(page: 2, offset: 0))
        #expect(reader.session.navigation == ticket)
        return visible
    }
    try await fixture.scene.settle { !reader.display.isExpanding && !reader.hasPendingWrites }
    #expect(reader.display.reading?.anchor == visible)
    #expect(try reader.session.perform(.read).anchor == visible)
    #expect(reader.problem == nil)
}

@Test @MainActor
func readerScrollingRequiresAnAuthorizedPositionInTheCurrentOpening() async throws {
    let session = WindowSession(scope: .protected, authenticator: SceneOwner())
    defer { session.close() }
    try await session.unlock()
    let request = OpenPDF(data: ReferenceManual.pdf(.original))
    let first = try await session.open(request)
    let slice = try await session.slice(pages: 0..<2, for: first.revision)
    let line = SourcePosition(page: 1, offset: 0)
    let ticket = session.navigation
    #expect(throws: ReadingError.stale) {
        try session.observeReaderViewport(SourcePosition(page: 2, offset: 0), within: slice)
    }
    #expect(throws: ReadingError.invalidPosition) {
        try session.observeReaderViewport(SourcePosition(page: 1, offset: Int.max), within: slice)
    }
    #expect(try session.perform(.read).anchor == first.anchor)
    try session.perform(.mode(.original))
    #expect(throws: ReadingError.stale) { try session.observeReaderViewport(line, within: slice) }
    #expect(session.navigation == ticket)
    session.lock()
    #expect(throws: ReadingError.locked) { try session.observeReaderViewport(line, within: slice) }
    #expect(throws: ReadingError.locked) { try session.selectInReader(line, within: slice) }
    try await session.unlock()
    let reopened = try await session.open(request)
    #expect(throws: ReadingError.stale) { try session.observeReaderViewport(line, within: slice) }
    #expect(try session.perform(.read).anchor == reopened.anchor)
}

@Test(.hostedScene) @MainActor
func scrollingDuringForgetRealignsTheReaderWithoutLeavingAnExpansionPending() async throws {
    let fixture = try ScrollingReader()
    defer { fixture.close() }
    let reader = fixture.reader
    let visible = try await fixture.duringExpansion { canvas, visible in
        let document = try #require(reader.rememberedDocument)
        try #require(await reader.finishWrites())
        try fixture.store.changes.beginLocalRemoval(document, in: fixture.store)
        defer { fixture.store.changes.endLocalRemoval(document) }
        let ticket = reader.session.navigation
        try canvas.reveal(SourcePosition(page: 1, offset: 0), distanceFromTop: 0)
        try #require(canvas.visiblePosition?.page == 1)
        #expect(reader.display.reading?.anchor == visible)
        #expect(try reader.session.perform(.read).anchor == visible)
        #expect(reader.session.navigation == ticket)
        return visible
    }
    try await fixture.scene.settle { fixture.scene.child(NativeReader.self)?.selectionStart == visible }
    try await fixture.scene.settle {
        !reader.display.isExpanding
            && fixture.scene.child(NSTextView.self)?.string.contains("Station 7") == true
    }
    #expect(reader.display.reading?.anchor == visible && reader.problem == nil)
}

@Test @MainActor
func aReaderSelectionChecksCopyPermissionBeforeUsingTheDrawnPage() async throws {
    let source = try #require(PDFDocument(data: ReferenceManual.pdf(.original)))
    let restricted = try #require(
        source.dataRepresentation(options: [
            PDFDocumentWriteOption.ownerPasswordOption: UUID().uuidString,
            PDFDocumentWriteOption.userPasswordOption: "",
            PDFDocumentWriteOption.accessPermissionsOption: NSNumber(value: 0),
        ]))
    let session = WindowSession(scope: .ordinary)
    defer { session.close() }
    let reading = try await session.open(OpenPDF(data: restricted))
    try #require(!reading.summary.allowsCopy && reading.mode == .original)
    let slice = try await session.slice(pages: 0..<1, for: reading.revision)
    let ticket = session.navigation
    #expect(throws: ReadingError.restricted) { try session.selectInReader(reading.anchor, within: slice) }
    #expect(session.navigation == ticket)
}
