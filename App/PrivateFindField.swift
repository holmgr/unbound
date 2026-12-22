import SwiftUI
import UnboundCore

/// Own the native control as well as the model. SwiftUI can retain a field's
/// last value until after the next update, even once the window is covered.
struct PrivateFindField: NSViewRepresentable {
    let finder: WindowFind

    func makeNSView(context: Context) -> Field {
        let field = Field(frame: .zero)
        field.delegate = field
        field.usesSingleLineMode = true
        field.bezelStyle = .roundedBezel
        field.isAutomaticTextCompletionEnabled = false
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.placeholderString = String(localized: "Find in document")
        field.setAccessibilityIdentifier("find.query")
        field.setAccessibilityLabel(String(localized: "Find in document"))
        field.cell?.setAccessibilityIdentifier("find.query")
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        guard let focus = finder.focus, (try? finder.bindEditor(field)) != nil else {
            field.clearReading()
            return
        }
        field.finder = finder
        if field.stringValue != finder.query { field.stringValue = finder.query }
        if field.request != focus {
            field.request = focus
            Task { @MainActor [weak field] in
                guard let field, field.request == focus, field.finder?.focus == focus else { return }
                field.window?.makeFirstResponder(field)
            }
        }
    }

    static func dismantleNSView(_ field: Field, coordinator: ()) { field.clearReading() }

    final class Field: NSTextField, NSTextFieldDelegate, ReadingSurface {
        weak var finder: WindowFind?
        var request: UUID?

        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            if let editor = currentEditor() as? NSTextView {
                editor.isContinuousSpellCheckingEnabled = false
                editor.isAutomaticSpellingCorrectionEnabled = false
                editor.isAutomaticTextCompletionEnabled = false
                editor.isAutomaticTextReplacementEnabled = false
                editor.isAutomaticDashSubstitutionEnabled = false
                editor.isAutomaticQuoteSubstitutionEnabled = false
                if #available(macOS 15, *) { editor.writingToolsBehavior = .none }
            }
            return accepted
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let finder else {
                clearReading()
                return
            }
            try? finder.edit(stringValue)
            if finder.query != stringValue { stringValue = finder.query }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                _ = try? finder?.search()
            case #selector(NSResponder.cancelOperation(_:)):
                finder?.dismiss()
            default: return false
            }
            return true
        }

        func clearReading() {
            request = nil
            finder = nil
            let editor = currentEditor() as? NSTextView
            let undo = editor?.undoManager
            abortEditing()
            editor?.string = ""
            stringValue = ""
            undo?.removeAllActions()
        }
    }
}
