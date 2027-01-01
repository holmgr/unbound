import AppKit
import PDFKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering
import os

@Test(.hostedScene) @MainActor
func scrollingIntoNewPagesKeepsTheVisibleLineAndPreparesMoreText() async throws {
    let scene = OrdinaryScene(dark: true, width: 690, height: 500)
    defer { scene.close() }
    let display = scene.reader.display
    try await display.session.open(OpenPDF(data: ScaleManual.text()))
    try await display.presentCurrent()
    try await scene.settle { scene.child(NSTextView.self)?.string.contains("Station 4") == true }
    let reader = try #require(scene.child(NativeReader.self))
    let origin = try #require(display.focus)
    let text = try #require(scene.child(NSTextView.self))
    for page in [3, 6, 9, 6, 3] {
        let start = SourcePosition(page: page, offset: 0)
        try reader.reveal(start, distanceFromTop: 0)
        let actual = try #require(reader.visiblePosition)
        #expect(actual.page == page)
        try await scene.settle {
            display.reading?.anchor == actual && !display.isExpanding
                && text.string.contains("Station \(page + 4)")
                && text.string.contains("Station \(page - 2)")
        }
        #expect(reader.visiblePosition == actual)
        #expect(display.focus?.id == origin.id)
        #expect(display.slice?.pages == (page - 3)..<(page + 4))
        #expect(scene.reader.problem == nil)
    }
    let range = (text.string as NSString).range(of: "Record 24")
    let slice = try #require(display.slice)
    let passage = try #require(try display.session.read(slice).position(at: range.location))
    text.setSelectedRange(range)
    try await scene.settle { display.reading?.anchor == passage }
    try await display.setMode(.original)
    try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == passage.page }
    #expect(display.reading?.anchor == passage)
    try await display.setMode(.reader)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart == passage }
    #expect(display.reading?.anchor == passage)
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func manualPDFKitNavigationFollowsTheChosenPageBackIntoReader(immediate: Bool) async throws {
    let scene = OrdinaryScene(dark: false)
    defer { scene.close() }
    let display = scene.reader.display
    try await display.session.open(OpenPDF(data: ReferenceManual.pdf(.original), mode: .original))
    try await display.presentCurrent()
    try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 0 }
    let pdf = try #require(scene.child(PDFView.self))
    let diagram = try #require(pdf.document?.page(at: 2))
    pdf.go(to: diagram)
    if !immediate { try await scene.settle { display.reading?.anchor.page == 2 } }
    #expect(display.reading?.mode == .original)
    try await display.setMode(.reader)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart != nil }
    #expect(scene.child(NativeReader.self)?.selectionStart?.page == 2)
    #expect(display.reading?.anchor.page == 2)
    #expect(scene.reader.problem == nil)
}

enum ReservedMove: CaseIterable {
    case readerSelection, originalPage, originalSelection
}

@Test(.hostedScene, arguments: ReservedMove.allCases) @MainActor
func nativeMovementDuringForgetCannotLeaveTheWindowAheadOfItsSavedPosition(move: ReservedMove)
    async throws
{
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Tides.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let gate = DispatchSemaphore(value: 0)
    let reserved = OSAllocatedUnfairLock(initialState: false)
    let store = LibraryStore(
        root: directory.appending(component: "store"), scope: .ordinary, now: { Date() },
        checkpoint: { step in
            if step == .willCommitRemoval {
                reserved.withLock { $0 = true }
                _ = gate.wait(timeout: .now() + 6)
            }
        })
    let scene = OrdinaryScene(dark: move == .originalPage, store: store)
    defer { scene.close() }
    let reader = scene.reader
    await reader.openFile(file).value
    await reader.remember()?.value
    let document = try #require(reader.rememberedDocument)
    let match = try #require(try await reader.session.find("the two readings"))
    try await reader.display.visit(match)
    let original = move != .readerSelection
    if original { try await reader.display.setMode(.original) }
    func atMatch() -> Bool {
        if original {
            return scene.child(OriginalReader.self)?.pageIndex == match.position.page
                && scene.child(PDFView.self)?.currentSelection?.string == "the two readings"
        }
        return scene.child(NativeReader.self)?.selectionStart == match.position
    }
    try await scene.settle { atMatch() }
    try #require(await reader.finishWrites())
    let manager = WindowSession(scope: .ordinary)
    defer { manager.close() }
    let review = try await manager.reviewLocalRemoval(document, in: store)
    let removal = Task { try await manager.confirmRemoval(review) }
    defer {
        removal.cancel()
        gate.signal()
    }
    try await scene.settle { reserved.withLock { $0 } }
    func navigate() throws {
        switch move {
        case .readerSelection:
            let text = try #require(scene.child(NSTextView.self))
            let range = (text.string as NSString).range(of: "upward arrow")
            try #require(range.location != NSNotFound)
            text.setSelectedRange(range)
        case .originalSelection:
            let pdf = try #require(scene.child(PDFView.self))
            let page = try #require(pdf.currentPage)
            let range = (try #require(page.string) as NSString).range(of: "upward arrow")
            try #require(range.location != NSNotFound)
            let selection = try #require(page.selection(for: range))
            pdf.currentSelection = selection
        case .originalPage:
            let pdf = try #require(scene.child(PDFView.self))
            pdf.go(to: try #require(pdf.document?.page(at: 2)))
        }
    }
    try navigate()
    try #require(!atMatch())
    try await scene.settle { atMatch() }
    removal.cancel()
    gate.signal()
    await #expect(throws: CancellationError.self) { try await removal.value }
    #expect(
        reader.display.reading?.anchor == match.position
            && reader.display.focus?.selectionLength == match.utf16Count)
    #expect(atMatch() && reader.problem == nil && !reader.hasPendingWrites)
    try navigate()
    try await scene.settle { reader.display.reading?.anchor != match.position }
    #expect(await reader.finishWrites())
    #expect(reader.display.reading?.document == document && reader.problem == nil)
}

@Test(.hostedScene) @MainActor
func movingPDFKitBackToTheCurrentPageSupersedesAPendingObservation() async throws {
    let scene = OrdinaryScene(dark: true)
    defer { scene.close() }
    let display = scene.reader.display
    let reading = try await display.session.open(
        OpenPDF(data: ReferenceManual.pdf(.original), mode: .original))
    try await display.presentCurrent()
    try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 0 }
    let pdf = try #require(scene.child(PDFView.self))
    let start = try #require(pdf.document?.page(at: 0))
    let other = try #require(pdf.document?.page(at: 2))
    pdf.go(to: other)
    pdf.go(to: start)
    #expect(scene.child(OriginalReader.self)?.pageIndex == 0)
    // Let the main actor consume both notifications, then drain the same PDF actor.
    await Task.yield()
    _ = try await display.session.slice(pages: 0..<4, for: reading.revision)
    await Task.yield()
    #expect(display.reading?.anchor == reading.anchor)
    #expect(try display.session.perform(.read).anchor == reading.anchor)
}

@Test(.hostedScene) @MainActor
func restoringTheMiddleOfAPageKeepsTheSavedPassageDuringLayout() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Tides.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let store = LibraryStore(root: directory.appending(component: "store"), scope: .ordinary)
    let setup = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    await setup.openFile(file).value
    let hit = try #require(try await setup.session.find("Compare the two readings"))
    try await setup.display.visit(hit)
    var style = try setup.session.perform(.inspect).style
    style.pointSize = 18
    try setup.setStyle(style)
    await setup.remember()?.value
    let id = try #require(setup.display.progress.document)
    setup.close()
    let scene = OrdinaryScene(dark: true, width: 480, height: 420, store: store)
    defer { scene.close() }
    try await scene.settle { scene.reader.localItems.count == 1 }
    await scene.reader.reopenLocal(id).value
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart == hit.position }
    await Task.yield()
    try await scene.settle { !scene.reader.display.isExpanding }
    try #require(await scene.reader.finishWrites())
    let text = try #require(scene.child(NSTextView.self))
    let line = text.firstRect(
        forCharacterRange: NSRange(location: text.selectedRange().location, length: 1), actualRange: nil)
    #expect(text.visibleRect.intersects(text.convert(scene.window.convertFromScreen(line), from: nil)))
    #expect(scene.reader.display.focus?.position == hit.position)
    #expect(scene.reader.display.reading?.anchor == hit.position)
}
