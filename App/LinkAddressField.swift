import SwiftUI
import UnboundCore
import UnboundRendering

struct LinkAddressField: NSViewRepresentable {
    let reader: ReaderWindow
    let draft: LinkDraft

    func makeNSView(context: Context) -> Field {
        let field = Field(frame: .zero)
        field.delegate = field
        field.configure(
            identifier: "link.address", label: String(localized: "PDF address"),
            placeholder: "https://example.com/document.pdf")
        field.baseWritingDirection = .leftToRight
        field.alignment = .left
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        guard reader.linkDraft === draft, (try? draft.bindEditor(field)) != nil else {
            field.clearReading()
            return
        }
        let needsFocus = field.draft !== draft || (draft.failure != nil && field.failure != draft.failure)
        field.draft = draft
        field.reader = reader
        field.failure = draft.failure
        if field.stringValue != draft.text { field.stringValue = draft.text }
        if needsFocus {
            Task { @MainActor [weak field, weak draft] in
                guard let field, let draft, field.reader?.linkDraft === draft, field.draft === draft else {
                    return
                }
                field.window?.makeFirstResponder(field)
                if draft.failure != nil { field.selectText(nil) }
            }
        }
    }

    static func dismantleNSView(_ field: Field, coordinator: ()) { field.clearReading() }

    final class Field: TransientTextField, NSTextFieldDelegate {
        weak var reader: ReaderWindow?
        weak var draft: LinkDraft?
        var failure: LinkFailure?

        // AppKit already exposes an editable AXTextField, including its
        // selection. SwiftUI can also expose the window's field editor as a
        // second, unparented AXTextArea. Restore it for the next control.
        private weak var sharedEditor: NSTextView?

        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            if accepted, let editor = currentEditor() as? NSTextView, editor.isAccessibilityElement() {
                sharedEditor = editor
                editor.setAccessibilityElement(false)
            }
            return accepted
        }

        private func restoreEditor() {
            sharedEditor?.setAccessibilityElement(true)
            sharedEditor = nil
        }

        override func textDidEndEditing(_ notification: Notification) {
            restoreEditor()
            super.textDidEndEditing(notification)
        }

        override func abortEditing() -> Bool {
            restoreEditor()
            return super.abortEditing()
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let draft, reader?.linkDraft === draft, (try? draft.edit(stringValue)) != nil else {
                clearReading()
                return
            }
            if draft.text != stringValue {
                stringValue = draft.text
                currentEditor()?.string = draft.text
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard let draft, let reader, reader.linkDraft === draft else { return false }
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                if !draft.text.isEmpty { reader.submitLink(draft) }
            case #selector(NSResponder.cancelOperation(_:)):
                reader.dismissLink(draft)
            default: return false
            }
            return true
        }

        override func clearReading() {
            draft = nil
            reader = nil
            failure = nil
            super.clearReading()
        }
    }
}
