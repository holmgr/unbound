import AppKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

// Only one window can own the app's active field editor at a time. Drive the
// keyboard in one scene at a time, including the two-window handoff below.
@Suite(.serialized) @MainActor
struct FieldEditorTests {
    @Test(.hostedScene)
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
            try await checkCoverage(in: scene, withText: true)
            try await checkCoverage(in: scene, withText: false)
        }
    }

    private func checkCoverage(in scene: OrdinaryScene, withText: Bool) async throws {
        let display = scene.reader.display
        let find = scene.reader.finder
        let opening = try await display.session.open(
            OpenPDF(data: FindManual.pdf(withText: withText), mode: .reader))
        try await display.presentCurrent()
        try find.begin()
        try await scene.settle { (scene.window.firstResponder as? NSTextView)?.isFieldEditor == true }
        let field = try #require(scene.window.firstResponder as? NSTextView)
        field.insertText("A second impression", replacementRange: NSRange(location: 0, length: 0))
        try await scene.settle { find.query == "A second impression" }
        try await find.search().value
        try await scene.settle { scene.element("find.inspect-original") != nil }
        #expect(display.reading?.anchor == opening.anchor)
        #expect(scene.window.firstResponder === field)
        let status = try #require(scene.element("find.status"))
        let value: Any? = status.accessibilityValue?()
        #expect(status.accessibilityLabel?() == "Find status")
        #expect(
            value as? String == (withText ? "No matches · 1 page not fully searchable" : "No searchable text")
        )
        let inspect = try #require(scene.element("find.inspect-original"))
        #expect(inspect.accessibilityRole?() == .button)
        let page = withText ? 1 : 0
        #expect(inspect.accessibilityLabel?() == "View page \(page + 1) in Original")
        let available = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
        for element in [status, inspect] {
            #expect(available.contains(try #require(element.accessibilityFrame?())))
        }
        try scene.snapshot(withText ? "find-incomplete" : "find-no-text")
        #expect(inspect.accessibilityPerformPress?() == true)
        try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == page && find.focus == nil }
        #expect(display.reading?.mode == .original)
    }

    @Test(.hostedScene)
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

    @Test(.hostedScene)
    func readerTakesFocusOnOpenAndRecoversTheSelectedMatchAfterFind() async throws {
        let scene = OrdinaryScene(dark: true)
        defer { scene.close() }
        let display = scene.reader.display
        let find = scene.reader.finder
        try await display.session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
        try await display.presentCurrent()
        try await scene.settle { scene.child(NativeReader.self)?.selectionStart != nil }
        let passage = try #require(scene.child(NSTextView.self))
        try await scene.settle { scene.window.firstResponder === passage }
        try find.begin()
        try await scene.settle { (scene.window.firstResponder as? NSTextView)?.isFieldEditor == true }
        let field = try #require(scene.window.firstResponder as? NSTextView)
        field.insertText("Compare the two readings", replacementRange: NSRange(location: 0, length: 0))
        try await scene.settle { find.query.utf16.count == 24 }
        #expect(scene.window.firstResponder === field)
        try await find.search().value
        try await scene.settle { passage.selectedRange().length == 24 }
        #expect(scene.window.firstResponder !== passage)
        #expect(scene.window.firstResponder === field)
        #expect((scene.window.firstResponder as? NSTextView)?.isFieldEditor == true)
        let selected = passage.selectedRange()
        find.dismiss()
        try await scene.settle { scene.window.firstResponder === passage }
        #expect(passage.selectedRange() == selected)
        try await display.setMode(.original)
        try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 1 }
        let original = try #require(scene.child(OriginalReader.self))
        try await scene.settle {
            (scene.window.firstResponder as? NSView)?.isDescendant(of: original) == true
        }
        try await display.setMode(.reader)
        try await scene.settle { scene.child(NativeReader.self)?.selectionStart?.page == 1 }
        let restored = try #require(scene.child(NSTextView.self))
        try await scene.settle { scene.window.firstResponder === restored }
        #expect(restored.selectedRange().length == 24)
    }

    @Test(.hostedScene)
    func switchingWindowEditorsKeepsQueriesAndSelectionsIndependent() async throws {
        let first = OrdinaryScene(dark: true)
        let second = OrdinaryScene(dark: false)
        defer {
            first.close()
            second.close()
        }
        for (scene, phrase) in [(first, "two readings"), (second, "keeping a notebook")] {
            let display = scene.reader.display
            let find = scene.reader.finder
            try await display.session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
            try await display.presentCurrent()
            try await scene.settle { scene.child(NativeReader.self)?.selectionStart != nil }
            try find.begin()
            try await scene.settle { (scene.window.firstResponder as? NSTextView)?.isFieldEditor == true }
            let field = try #require(scene.window.firstResponder as? NSTextView)
            #expect(field.string.isEmpty)
            field.insertText(phrase, replacementRange: NSRange(location: 0, length: 0))
            try await scene.settle { find.query == phrase }
            try await find.search().value
            try await scene.settle {
                (scene.child(NativeReader.self)?.selectionStart?.page ?? 0) > 0
            }
        }
        #expect(first.reader.display.reading?.anchor.page == 1)
        #expect(second.reader.display.reading?.anchor.page == 3)
        try first.reader.finder.begin()
        try await first.settle { (first.window.firstResponder as? NSTextView)?.isFieldEditor == true }
        #expect((first.window.firstResponder as? NSTextView)?.string == "two readings")
        #expect(second.reader.finder.query == "keeping a notebook")
        first.reader.finder.dismiss()
        try await first.settle { first.window.firstResponder === first.child(NSTextView.self) }
        #expect(second.reader.display.reading?.anchor.page == 3)
    }
}
