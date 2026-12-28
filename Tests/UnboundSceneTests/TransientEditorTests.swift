import AppKit
import SwiftUI
import Testing

@testable import UnboundViews

extension FieldEditorTests {
    @Test(.hostedScene)
    func clearingAnInactiveFieldDoesNotEraseTheNextEditorsInput() throws {
        let host = ShieldedHost(dark: false) { Color.clear }
        defer { host.window.close() }
        func addField(_ id: String, y: CGFloat) -> TransientTextField {
            let field = TransientTextField(frame: NSRect(x: 10, y: y, width: 230, height: 24))
            field.configure(identifier: id, label: id, placeholder: id)
            host.view.addSubview(field)
            return field
        }
        let first = addField("first", y: 30)
        let next = addField("next", y: 80)
        for field in [first, next] {
            try #require(host.window.makeFirstResponder(field))
            let editor = try #require(field.currentEditor() as? NSTextView)
            #expect(editor.isFieldEditor && !editor.isAutomaticTextCompletionEnabled)
            #expect(!editor.isAutomaticSpellingCorrectionEnabled && !editor.isAutomaticTextReplacementEnabled)
            editor.insertText(
                field === first ? "previous" : "current", replacementRange: NSRange(location: 0, length: 0))
        }
        let editor = try #require(next.currentEditor() as? NSTextView)
        #expect(first.stringValue == "previous" && editor.string == "current")
        first.clearReading()
        #expect(first.stringValue.isEmpty && editor.string == "current")
        #expect(next.currentEditor() === editor)
        next.clearReading()
        #expect(editor.string.isEmpty && next.stringValue.isEmpty && editor.undoManager?.canUndo != true)
    }
}
