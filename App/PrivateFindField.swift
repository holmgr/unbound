import SwiftUI
import UnboundCore

/// Own the native control as well as the model. SwiftUI can retain a field's
/// last value until after the next update, even once the window is covered.
struct PrivateFindField: NSViewRepresentable {
    let finder: WindowFind

    func makeNSView(context: Context) -> Field {
        let field = Field(frame: .zero)
        field.delegate = field
        let label = String(localized: "Find in document")
        field.configure(identifier: "find.query", label: label, placeholder: label)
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

    // AppKit publishes the cell as the accessible text field. Retained
    // cells can answer both full-value and range queries until the alarm.
    private final class Cell: NSTextFieldCell {
        private var authorized: Bool {
            guard let field = controlView as? Field, let request = field.request else { return false }
            return field.finder?.focus == request
        }

        override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
            authorized && super.isAccessibilitySelectorAllowed(selector)
        }

        override func accessibilityValue() -> Any? {
            authorized ? super.accessibilityValue() : nil
        }

        override func accessibilityString(for range: NSRange) -> String? {
            authorized ? super.accessibilityString(for: range) : nil
        }

        override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
            authorized ? super.accessibilityAttributedString(for: range) : nil
        }

        override func accessibilityRTF(for range: NSRange) -> Data? {
            authorized ? super.accessibilityRTF(for: range) : nil
        }

        override func accessibilitySelectedText() -> String? {
            authorized ? super.accessibilitySelectedText() : nil
        }

        override func accessibilityNumberOfCharacters() -> Int {
            authorized ? super.accessibilityNumberOfCharacters() : 0
        }
    }

    final class Field: TransientTextField, NSTextFieldDelegate {
        override class var cellClass: AnyClass? {
            get { Cell.self }
            set {}
        }

        weak var finder: WindowFind?
        var request: UUID?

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

        override func clearReading() {
            request = nil
            finder = nil
            super.clearReading()
        }
    }
}
