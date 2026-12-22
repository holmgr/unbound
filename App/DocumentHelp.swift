import SwiftUI

// A system help tag is a separate window. Keep document-derived text
// inside the authorized view unless this is an ordinary reader.
extension EnvironmentValues {
    @Entry var showsDocumentTooltips = false
}

private struct DocumentHelp: ViewModifier {
    @Environment(\.showsDocumentTooltips) private var enabled
    let text: String

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            content.help(Text(verbatim: text))
        } else {
            content
        }
    }
}

extension View {
    func documentHelp(_ text: String) -> some View {
        modifier(DocumentHelp(text: text))
    }
}
