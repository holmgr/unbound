import SwiftUI
import UnboundCore
import UnboundRendering

struct SavedLinkPanel: View {
    let reader: ReaderWindow
    let update: SavedUpdate
    let notice: SavedChangeNotice

    private var requiresConnection: Bool { update.reuse == .connectionRequired }

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: requiresConnection ? "network" : "doc.on.doc")
                .font(.system(size: 36, weight: .light))
                .accessibilityHidden(true)
                .padding(.bottom, 16)
            Text(title)
                .font(.system(size: 24, weight: .semibold, design: .serif))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(update.isDeferred ? "saved.deferred" : "saved.title")
            if let host = reader.reconnectHost {
                Text(verbatim: host)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.top, 6)
                    .accessibilityLabel("Publisher")
                    .accessibilityValue(Text(verbatim: host))
                    .accessibilityIdentifier("saved.publisher")
            }
            Text(explanation)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
                .accessibilityIdentifier(
                    reader.savedPageUnavailable ? "saved.missingPage" : "saved.explanation")
            if reader.savedLaterFailed {
                Text("Couldn’t save Later. Check your storage, then try again.")
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
                    .accessibilityIdentifier("saved.retryReason")
            } else {
                choices.padding(.top, 22)
            }
            HStack(spacing: 12) {
                Button("Cancel") { reader.cancelSavedUpdate(update) }
                    .keyboardShortcut(.cancelAction)
                    .help("Close without saving a decision")
                    .accessibilityIdentifier("saved.cancel")
                if !update.isDeferred {
                    Button(reader.savedLaterFailed ? "Try Again" : "Later") {
                        reader.postponeSavedUpdate(update)
                    }
                    .help("Remember Later for this window without connecting to the publisher")
                    .accessibilityHint("Save this choice for this window. No connection is needed.")
                    .accessibilityIdentifier("saved.later")
                }
            }
            .padding(.top, 12)
        }
        .disabled(reader.isPostponing)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 384)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }

    @ViewBuilder private var choices: some View {
        if case .choose(let match) = notice {
            HStack(spacing: 8) {
                if !reader.savedPageUnavailable, !update.hasTextContext, let page = update.savedPage {
                    Button("Page \(page+1)") { reader.acceptSavedUpdate(update, resolution: .samePage) }
                        .accessibilityIdentifier("saved.samePage")
                }
                PassageButtons(match: match) { reader.acceptSavedUpdate(update, resolution: $0) }
            }
        } else {
            Button(requiresConnection ? "Verify and View Update" : "View Update") {
                reader.acceptSavedUpdate(update)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityIdentifier("saved.viewUpdate")
        }
    }

    private var title: LocalizedStringKey {
        switch notice {
        case .available where update.isDeferred: "Your deferred update"
        case .available: "An update is available"
        case .superseded: "Review the latest change"
        case .choose: "Choose where to continue"
        }
    }

    private var explanation: LocalizedStringKey {
        switch notice {
        case .choose where reader.savedPageUnavailable:
            return requiresConnection
                ? "The update ends before your saved page. Reconnect to start at the beginning, or cancel to keep your place."
                : "The update ends before your saved page. You can start at the beginning or cancel to keep your place."
        case .choose where !update.hasTextContext && update.savedPage != nil:
            if requiresConnection {
                return
                    "Your place was saved without the passage text. The page may have changed. Choose where to start when you reconnect."
            }
            return
                "Your place was saved without the passage text. The same page may show a different passage in this version."
        case .choose(let match): return match.explanation
        case .superseded:
            return requiresConnection
                ? "The PDF or your saved position changed. Connect to verify the latest update before opening it."
                : "The PDF or your saved position changed. A new copy is available on this Mac. Opening it sets the version for new windows."
        case .available:
            return requiresConnection
                ? "Unbound can’t open the previous version. Connect to verify the update. If you open it, new windows will use it too."
                : "Unbound can’t open the previous version. The update is saved on this Mac. If you open it, new windows will use it too."
        }
    }
}
