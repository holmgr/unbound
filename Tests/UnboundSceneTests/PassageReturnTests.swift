import AppKit
import PDFKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@Test(.hostedScene, arguments: [false, true]) @MainActor
func passageReturnRestoresFocusAndShowsTheExactLineInEitherView(dark: Bool) async throws {
    let scene = OrdinaryScene(dark: dark, width: 580, height: 480)
    defer { scene.close() }
    let reader = scene.reader
    let display = reader.display
    func navigate(_ direction: HistoryDirection) async throws {
        let action = try #require(reader.historyAction(direction))
        try await action()
    }
    let request = OpenPDF(data: ReferenceManual.pdf(.original))
    try await reader.session.open(request)
    try await display.presentCurrent()
    let hit = try #require(try await reader.session.find("the two readings"))
    try await display.visit(hit)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart == hit.position }
    let chapter = try #require(
        try await reader.session.contents().chapters.first { $0.title == "A second observation" })
    try await display.visit(chapter)
    let heading = try #require(display.reading?.anchor)
    try #require(heading != hit.position && heading.page == hit.position.page)
    var style = ReaderStyle()
    style.pointSize = 25
    try reader.setStyle(style)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart == heading }
    try await navigate(.back)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart == hit.position }
    try reader.finder.begin()
    try await scene.settle { (scene.window.firstResponder as? NSTextView)?.isFieldEditor == true }
    try reader.finder.edit("station log")
    try await reader.finder.search().value
    try #require(display.reading?.anchor.page == 3)
    try await navigate(.back)
    try await scene.settle {
        scene.child(NativeReader.self)?.selectionStart == hit.position
            && scene.window.firstResponder === scene.child(NSTextView.self)
    }
    #expect(reader.finder.focus == nil)
    try await display.setMode(.original)
    try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 1 }
    reader.zoom.perform(.zoomIn)
    let pdf = try #require(scene.child(PDFView.self))
    let scale = pdf.scaleFactor
    try await navigate(.forward)
    try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 3 }
    try await navigate(.back)
    try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 1 }
    let page = try #require(pdf.document?.page(at: 1))
    let line = try #require(page.selection(for: NSRange(location: hit.position.offset, length: 1)))
    #expect(pdf.visibleRect.contains(pdf.convert(line.bounds(for: page), from: page)))
    #expect(pdf.scaleFactor == scale && display.reading?.anchor == hit.position)
    #expect(!pdf.canGoBack && !pdf.canGoForward)
    let late = try #require(reader.historyAction(.forward))
    try await reader.session.open(request)
    try await display.presentCurrent()
    try await display.go(to: 2)
    try await display.navigate(.back)
    await #expect(throws: ReadingError.stale) { try await late() }
    #expect(display.reading?.anchor.page == 0 && display.canNavigate(.forward))
}
