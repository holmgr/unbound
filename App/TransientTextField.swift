import AppKit
import UnboundCore

/// Control the native field editor as well as SwiftUI's model. AppKit
/// shares this editor across text fields and may keep it after dismissal.
class TransientTextField: NSTextField, ReadingSurface {
    func configure(identifier: String, label: String, placeholder: String) {
        usesSingleLineMode = true
        bezelStyle = .roundedBezel
        isAutomaticTextCompletionEnabled = false
        font = .systemFont(ofSize: NSFont.systemFontSize)
        placeholderString = placeholder
        setAccessibilityIdentifier(identifier)
        setAccessibilityLabel(label)
        cell?.setAccessibilityIdentifier(identifier)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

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

    func clearReading() {
        let editor = currentEditor() as? NSTextView
        let undo = editor?.undoManager
        abortEditing()
        editor?.string = ""
        stringValue = ""
        undo?.removeAllActions()
    }
}
