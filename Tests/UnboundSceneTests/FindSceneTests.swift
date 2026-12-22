import AppKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@Test @MainActor
func ordinarySceneFindNavigatesTheWholeManualInANarrowWindow() async throws {
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420)
        defer { scene.close() }
        let display = scene.reader.display
        let find = scene.reader.finder
        try await display.session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
        try await display.presentCurrent()
        try await scene.settle { scene.child(NativeReader.self)?.selectionStart != nil }
        let native = try #require(scene.child(NativeReader.self))
        let height = native.frame.height
        #expect(height > 0)
        try find.begin()
        try find.edit("Compare the two readings")
        try await find.search().value
        #expect(find.focus != nil && find.query.utf16.count == 24)
        #expect(find.state == .found(page: 1, wrapped: false))
        try await scene.settle { native.frame.height < height }
        try await scene.settle { native.selectionStart?.page == 1 }
        let match = try #require(native.selectionStart)
        #expect(display.reading?.anchor == match)
        try await find.search(.backward).value
        #expect(find.state == .found(page: 1, wrapped: true))
        try await scene.settle { scene.view.bounds.width == 480 }
        try scene.snapshot("find")
        try find.edit("No tide here")
        try await find.search().value
        #expect(find.state == .noMatches && native.selectionStart == match)
        find.dismiss()
        try await scene.settle { native.frame.height == height }
        #expect(display.reading?.anchor == match)
    }
}

@Test @MainActor
func keyboardFindTakesTheFieldEditorAndRepeatedFindRestoresIt() async throws {
    let scene = OrdinaryScene(dark: false)
    defer { scene.close() }
    let display = scene.reader.display
    let find = scene.reader.finder
    try await display.session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart != nil }
    let passage = try #require(scene.child(NSTextView.self))
    #expect(scene.window.makeFirstResponder(passage))
    try find.begin()
    try await scene.settle { (scene.window.firstResponder as? NSTextView)?.isFieldEditor == true }
    let editor = try #require(scene.window.firstResponder as? NSTextView)
    editor.insertText("the two readings", replacementRange: NSRange(location: 0, length: 0))
    try await scene.settle { find.query == "the two readings" }
    #expect(scene.window.makeFirstResponder(passage))
    try find.begin()
    try await scene.settle { (scene.window.firstResponder as? NSTextView)?.isFieldEditor == true }
}
