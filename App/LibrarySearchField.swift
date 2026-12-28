import SwiftUI
import UnboundCore
import UnboundRendering

/// Use the system search field, with no recent searches or persisted query.
struct LibrarySearchField: NSViewRepresentable {
    let reader: ReaderWindow
    let token: UUID
    let focusList: () -> Void
    let focusFilters: () -> Bool

    func makeNSView(context: Context) -> Field {
        let field = Field(frame: .zero)
        let label = String(localized: "Search PDFs")
        field.setAccessibilityIdentifier("library.search")
        field.cell?.setAccessibilityIdentifier("library.search")
        field.setAccessibilityLabel(label)
        field.recentsAutosaveName = nil
        field.maximumRecents = 0
        field.searchMenuTemplate = nil
        field.isAutomaticTextCompletionEnabled = false
        field.sendsSearchStringImmediately = true
        field.delegate = field
        field.target = field
        field.action = #selector(Field.changed)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        guard reader.bindLibraryEditor(field, from: token) else {
            field.clearReading()
            return
        }
        field.reader = reader
        field.token = token
        field.focusList = focusList
        field.focusFilters = focusFilters
        let increased = context.environment.colorSchemeContrast == .increased
        if field.increasedContrast != increased {
            field.increasedContrast = increased
            let ink = increased ? NSColor.labelColor : NSColor(Color.librarySecondary)
            field.placeholderAttributedString = NSAttributedString(
                string: String(localized: "Search PDFs"), attributes: [.foregroundColor: ink])
        }
        if field.stringValue != reader.library.query { field.stringValue = reader.library.query }
    }

    static func dismantleNSView(_ field: Field, coordinator: ()) { field.clearReading() }

    final class Field: NSSearchField, NSSearchFieldDelegate, ReadingSurface {
        weak var reader: ReaderWindow?
        var token: UUID?
        var focusList: (() -> Void)?
        var focusFilters: (() -> Bool)?
        var increasedContrast: Bool?

        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            prepareTransientEditor()
            return accepted
        }

        func controlTextDidChange(_ notification: Notification) { changed() }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard let reader, let token, reader.libraryID == token, !textView.hasMarkedText() else {
                return false
            }
            switch command {
            case #selector(NSResponder.insertTab(_:)):
                return focusFilters?() == true
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
                let down = command == #selector(NSResponder.moveDown(_:))
                if reader.browse(down ? .next : .previous, from: token) { focusList?() }
            case #selector(NSResponder.insertNewline(_:)):
                let rows = reader.library.results
                let selected = reader.library.selected(in: rows)
                if let row = rows.first(where: { $0.id == selected }) ?? rows.first {
                    reader.activateLibraryDocument(row, from: token)
                }
            case #selector(NSResponder.cancelOperation(_:)):
                reader.dismissLibrary(token)
            default: return false
            }
            return true
        }

        @objc func changed() {
            guard let token, let reader, reader.browse(.search(stringValue), from: token) else {
                clearReading()
                return
            }
        }

        func clearReading() {
            token = nil
            reader = nil
            focusList = nil
            focusFilters = nil
            clearTransientEditor()
            recentSearches = []
        }
    }
}
