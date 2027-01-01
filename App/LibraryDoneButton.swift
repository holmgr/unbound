import SwiftUI
import UnboundRendering

/// SwiftUI focus targets in the window content do not reach toolbar items.
/// Request focus when the native action joins the window's responder chain.
struct LibraryDoneButton: NSViewRepresentable {
    let reader: ReaderWindow
    let token: UUID
    let shouldFocus: () -> Bool
    let focusSearch: () -> Void

    func makeNSView(context: Context) -> Button {
        let button = Button(title: String(localized: "Done"), target: nil, action: #selector(Button.dismiss))
        button.target = button
        button.keyEquivalent = "\u{1b}"
        button.keyEquivalentModifierMask = []
        button.setAccessibilityIdentifier("library.done")
        button.reader = reader
        button.token = token
        return button
    }

    func updateNSView(_ button: Button, context: Context) {
        button.shouldFocus = shouldFocus
        button.focusSearch = focusSearch
    }

    final class Button: NSButton {
        weak var reader: ReaderWindow?
        var token: UUID?
        var shouldFocus: (() -> Bool)?
        var focusSearch: (() -> Void)?
        private var appeared = false

        override var acceptsFirstResponder: Bool { true }

        override func keyDown(with event: NSEvent) {
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.characters == "\t", modifiers.isEmpty, let token, reader?.libraryID == token {
                focusSearch?()
            } else if event.characters == " ", modifiers.isEmpty {
                performClick(nil)
            } else {
                super.keyDown(with: event)
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, !appeared else { return }
            appeared = true
            Task { @MainActor [weak self] in
                guard let self, let reader, let token, reader.libraryID == token,
                    !reader.library.hasSelection, reader.management.id == nil, reader.storage.id == nil,
                    shouldFocus?() == true
                else { return }
                window?.makeFirstResponder(self)
            }
        }

        @objc func dismiss() {
            if let token { reader?.dismissLibrary(token) }
        }
    }
}
