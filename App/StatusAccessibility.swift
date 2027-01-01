import SwiftUI
import UnboundRendering

extension View {
    /// SwiftUI's static text can keep answering after the window is covered.
    /// Leave layout to Text, but publish only a live value for a private reader.
    @MainActor @ViewBuilder func statusAccessibility(
        _ identifier: String, in reader: ReaderWindow?, publisher: String? = nil,
        read: @escaping @MainActor (ReaderWindow) -> String?
    ) -> some View {
        if let reader, reader.session.scope == .protected {
            accessibilityHidden(true).overlay {
                PrivateStatusValue(
                    identifier: identifier, name: publisher == nil ? nil : String(localized: "Publisher")
                ) { [weak reader] in
                    guard let reader else { return nil }
                    return read(reader)
                }
            }
        } else if let publisher {
            accessibilityLabel("Publisher")
                .accessibilityValue(Text(verbatim: publisher))
                .accessibilityIdentifier(identifier)
        } else {
            accessibilityIdentifier(identifier)
        }
    }
}

struct PrivateStatusValue: NSViewRepresentable {
    let identifier: String
    let name: String?
    let read: @MainActor () -> String?

    final class Label: NSView {
        var read: (@MainActor () -> String?)?

        override func accessibilityValue() -> Any? {
            guard window != nil, !isHiddenOrHasHiddenAncestor else { return nil }
            return read?()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Label {
        let label = Label()
        label.setAccessibilityElement(true)
        label.setAccessibilityRole(.staticText)
        label.setAccessibilityIdentifier(identifier)
        if let name { label.setAccessibilityLabel(name) }
        label.read = read
        return label
    }

    // The parent is keyed to the decision. Never rebind a retained element.
    func updateNSView(_ label: Label, context: Context) {}

    static func dismantleNSView(_ label: Label, coordinator: ()) { label.read = nil }
}
