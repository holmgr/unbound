import AppKit
import PDFKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@Test(.hostedScene, arguments: ["the two readings", "painted scale"]) @MainActor
func returningFromAGraphicsWarningRestoresTheExactFindSelection(phrase: String) async throws {
    let scene = OrdinaryScene(dark: phrase == "painted scale", width: 580, toolbar: true)
    defer { scene.close() }
    let display = scene.reader.display
    try await display.session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    let finder = scene.reader.finder
    try finder.begin()
    try finder.edit(phrase)
    try await finder.search().value
    finder.dismiss()
    let source = try #require(display.reading?.anchor)
    try #require(source.page == (phrase == "painted scale" ? 2 : 1) && source.offset > 0)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart == source }
    let text = try #require(scene.child(NSTextView.self))
    try #require((text.string as NSString).substring(with: text.selectedRange()) == phrase)
    let slice = try #require(display.slice)
    let flow = try display.session.read(slice)
    let warning = try #require(flow.items.first { $0.warning == .graphics })
    let index = warning.range.location
    try #require(index < text.string.utf16.count)
    let link = try #require(text.textStorage?.attribute(.link, at: index, effectiveRange: nil))
    text.clicked(onLink: link, at: index)
    try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 2 }
    #expect(display.reading?.anchor.page == 2)
    #expect(scene.child(PDFView.self)?.currentSelection == nil)

    let picker = try #require(scene.child(NSSegmentedControl.self))
    try #require(picker.selectedSegment == 1 && picker.isEnabled(forSegment: 0))
    picker.selectedSegment = 0
    try #require(picker.sendAction(picker.action, to: picker.target))
    try await scene.settle { display.reading?.mode == .reader && !display.isExpanding }
    #expect(try display.session.perform(.read).anchor == source)
    #expect(display.reading?.anchor == source)
    #expect(display.focus?.position == source)
    #expect(display.focus?.selectionLength == phrase.utf16.count)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart == source }
    let restored = try #require(scene.child(NSTextView.self))
    try await scene.settle { scene.window.firstResponder === restored }
    #expect((restored.string as NSString).substring(with: restored.selectedRange()) == phrase)
    let line = restored.firstRect(forCharacterRange: restored.selectedRange(), actualRange: nil)
    let local = restored.convert(scene.window.convertFromScreen(line), from: nil)
    #expect(restored.visibleRect.intersects(local))
    #expect(scene.reader.problem == nil)
}
