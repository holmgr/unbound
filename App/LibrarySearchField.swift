import SwiftUI
import UnboundCore
import UnboundRendering

/// Use the system search field, with no recent searches or persisted query.
struct LibrarySearchField: NSViewRepresentable {
    let reader: ReaderWindow
    let token: UUID

    func makeNSView(context: Context) -> Field {
        let field = Field(frame: .zero)
        let label = String(localized: "Search PDFs")
        field.setAccessibilityIdentifier("library.search")
        field.cell?.setAccessibilityIdentifier("library.search")
        field.setAccessibilityLabel(label)
        field.placeholderString = label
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
        if field.stringValue != reader.library.query { field.stringValue = reader.library.query }
    }

    static func dismantleNSView(_ field: Field, coordinator: ()) { field.clearReading() }

    final class Field: NSSearchField, NSSearchFieldDelegate, ReadingSurface {
        weak var reader: ReaderWindow?
        var token: UUID?

        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            prepareTransientEditor()
            return accepted
        }

        func controlTextDidChange(_ notification: Notification) { changed() }

        @objc func changed() {
            guard let token, let reader, reader.browse(.search(stringValue), from: token) else {
                clearReading()
                return
            }
        }

        func clearReading() {
            token = nil
            reader = nil
            clearTransientEditor()
            recentSearches = []
        }
    }
}
