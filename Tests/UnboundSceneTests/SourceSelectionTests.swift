import AppKit
import PDFKit
import Testing
import UnboundCore
import UnboundRendering

@testable import UnboundFixtures

@Test(.hostedScene) @MainActor
func originalHighlightsTheSourceExtentOfAReflowedMatchAndReaderReselectsIt() async throws {
    let scene = OrdinaryScene(dark: true)
    defer { scene.close() }
    let display = scene.reader.display
    var first = ProofPage()
    first.paragraph(["Follow the low-", "water line into the harbor."], y: 545)
    var second = ProofPage()
    second.line("Walk carefully.", y: 610)
    try await display.session.open(OpenPDF(data: SyntheticPDF.render([first, second])))
    try await display.presentCurrent()
    let hit = try #require(try await display.session.find("low-water line"))
    try await display.visit(hit)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart == hit.position }
    #expect(scene.child(NSTextView.self)?.selectedRange().length == hit.utf16Count)
    try await display.setMode(.original)
    try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 0 }
    let pdf = try #require(scene.child(PDFView.self))
    let selected = try #require(pdf.currentSelection?.string)
    #expect(selected == "low-\nwater line")
    #expect(selected.utf16.count > hit.utf16Count)
    try await display.setMode(.reader)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart == hit.position }
    let text = try #require(scene.child(NSTextView.self))
    #expect((text.string as NSString).substring(with: text.selectedRange()) == "low-water line")
    try await display.setMode(.original)
    let other = try #require(try await display.session.find("carefully"))
    try await display.visit(other)
    try await scene.settle { scene.child(PDFView.self)?.currentSelection?.string == "carefully" }
    try await display.go(to: 0)
    try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 0 }
    #expect(scene.child(PDFView.self)?.currentSelection == nil)
    #expect(scene.reader.problem == nil)
}
