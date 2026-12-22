import AppKit
import Testing
import UnboundCore
import UnboundRendering

@testable import UnboundFixtures

@Test(.hostedScene) @MainActor
func sparseManualFillsTheReadingWindowAndContinuesAcrossShortPages() async throws {
    let pages = (1...72).map { index in
        var page = ProofPage()
        page.line("Note \(index). Return the gauge before sunset.", y: 625)
        return page
    }
    let scene = OrdinaryScene(dark: false, width: 820, height: 750)
    defer { scene.close() }
    let display = scene.reader.display
    let reading = try await display.session.open(OpenPDF(data: SyntheticPDF.render(pages)))
    try await display.presentCurrent()
    try await scene.settle { scene.child(NSTextView.self)?.string.contains("Note 15.") == true }
    #expect(display.reading?.anchor == reading.anchor)
    let reader = try #require(scene.child(NativeReader.self))
    let text = try #require(scene.child(NSTextView.self))
    for _ in 0..<18 {
        let start = try #require(display.slice?.pages)
        #expect(start.count <= 32)
        guard start.upperBound < 72 else { break }
        let bottom = max(0, text.bounds.height - reader.contentSize.height)
        #expect(bottom > 0)
        reader.contentView.scroll(to: NSPoint(x: 0, y: bottom))
        let visible = try #require(reader.visiblePosition)
        try await scene.settle {
            display.reading?.anchor == visible && text.string.contains("Note \(start.upperBound + 1).")
        }
        #expect(reader.visiblePosition == visible)
        #expect(scene.reader.problem == nil)
    }
    #expect(text.string.contains("Note 72."))
    #expect(display.slice?.pages.upperBound == 72)
    #expect(display.reading?.revision == reading.revision)
}
