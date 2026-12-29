import SwiftUI
import UnboundCore
import UnboundRendering

struct SavedLinkPanel: View {
    let reader: ReaderWindow
    let update: SavedUpdate
    let notice: SavedChangeNotice
    private struct Availability: Equatable {
        let revision: UUID
        let reuse: Reuse
        let previous: Reuse?
    }

    private var requiresConnection: Bool { update.reuse == .connectionRequired }
    private var offlineCopy: SavedUpdate? {
        if update.isPreviousVersion { return update }
        if case .choose = notice { return nil }
        return update.previousVersion
    }

    var body: some View {
        Group {
            // Either copy can lose offline access while the write still needs its review ticket.
            if reader.isPostponing {
                ProgressView {
                    Text("Saving your choice for this window…")
                        .font(.headline)
                        .foregroundStyle(.primary)
                }
                .accessibilityIdentifier("saved.savingLater")
            } else {
                review
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 384)
        .padding(24)
        .scrollablePrompt()
        .task(id: Availability(revision: update.id, reuse: update.reuse, previous: offlineCopy?.reuse)) {
            await reader.monitorSavedAvailability()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) {
            _ in reader.reinspectSavedAvailability()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in
            reader.reinspectSavedAvailability()
        }
    }

    private var review: some View {
        VStack(spacing: 0) {
            Image(systemName: symbol)
                .font(.system(size: 36, weight: .light))
                .accessibilityHidden(true)
                .padding(.bottom, 16)
            Text(reader.savedLaterFailed ? "Couldn’t save Later" : title)
                .font(.title2.weight(.semibold))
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
            if !reader.savedLaterFailed {
                if let offlineCopy {
                    offlineStatus(offlineCopy)
                } else if case .offlineUntil = update.reuse {
                    offlineStatus(update)
                }
            }
            if offlineCopy != nil, case .publisher(let failure) = reader.problem,
                failure != .restricted && failure != .changed
            {
                Text(failure.message)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                    .accessibilityIdentifier("saved.publisherFailure")
            }
            if reader.savedLaterFailed {
                Text("Check your storage, then try saving your choice again.")
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
                    .accessibilityIdentifier("saved.retryReason")
            } else {
                Text(explanation)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
                    .accessibilityIdentifier(
                        reader.savedPageUnavailable ? "saved.missingPage" : "saved.explanation")
                VStack(spacing: 8) {
                    choices
                    if let offlineCopy, offlineCopy.hasPreviousPosition {
                        Button("Return to Last Position in Previous Version") {
                            reader.acceptSavedUpdate(offlineCopy, resolution: .previousPosition)
                        }
                        .accessibilityHint(
                            "Resume where you left this version in this window. Use it for future opens."
                        )
                        .accessibilityIdentifier("saved.resume")
                    }
                }
                .padding(.top, 16)
            }
            if !update.isDeferred && !update.isPreviousVersion && !reader.savedLaterFailed {
                Text("Later saves your choice for this window. Cancel leaves it undecided.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
                    .accessibilityIdentifier("saved.laterHint")
            }
            HStack(spacing: 12) {
                Button("Cancel") { reader.cancelSavedUpdate(update) }
                    .keyboardShortcut(.cancelAction)
                    .help("Close without saving a decision")
                    .accessibilityIdentifier("saved.cancel")
                if !update.isDeferred && !update.isPreviousVersion {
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
    }

    private func offlineStatus(_ copy: SavedUpdate) -> some View {
        offlineDescription(copy)
            .font(.callout)
            .padding(.top, 4)
            .accessibilityIdentifier("saved.verified")
    }

    private func offlineDescription(_ copy: SavedUpdate) -> Text {
        if case .offlineUntil(let date) = copy.reuse {
            return Text("Offline until \(date.formatted(date: .abbreviated, time: .standard))")
        }
        let verified = copy.verifiedAt.formatted(date: .abbreviated, time: .standard)
        return Text("Offline copy · Verified \(verified)")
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
        } else if let offlineCopy {
            HStack(spacing: 12) {
                Button("Open Previous Version") { reader.acceptSavedUpdate(offlineCopy) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityHint("Use this version offline and for future opens.")
                    .accessibilityIdentifier("saved.previous")
                if !update.isPreviousVersion {
                    Button("Verify and View Update") { reader.acceptSavedUpdate(update) }
                        .accessibilityHint("Contact the publisher to verify the update before opening it.")
                        .accessibilityIdentifier("saved.viewUpdate")
                } else if let online = reader.savedOnline {
                    Button("Open Online") { reader.acceptOnline(online) }
                        .accessibilityHint("Fetch a new copy without saving your place.")
                        .accessibilityIdentifier("open.online")
                } else {
                    Button("Reconnect") { reader.reconnectInstead(of: update) }
                        .accessibilityHint("Contact the publisher to check the current version.")
                        .accessibilityIdentifier("open.retry")
                }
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

    private var symbol: String {
        if reader.savedLaterFailed { return "exclamationmark.triangle" }
        return requiresConnection ? "network" : "doc.on.doc"
    }

    private var title: LocalizedStringKey {
        switch notice {
        case .available where update.isPreviousVersion: "Read a previous version?"
        case .available where update.isDeferred: "Your deferred update"
        case .available: "An update is available"
        case .superseded: "Review the latest change"
        case .choose: "Choose where to continue"
        }
    }

    private var explanation: LocalizedStringKey {
        switch notice {
        case .available where update.previousVersion != nil, .superseded where update.previousVersion != nil:
            return
                "Open the previous version offline or connect to verify the update. New windows will use the version you open."
        case .available where update.isPreviousVersion:
            if reader.savedOnline != nil {
                return
                    "The latest version is online only. Open the previous version to use it in new windows too, or read online without saving your place."
            }
            return
                "Reconnect to check the current version. If you open the previous version, new windows will use it too."
        case .choose where reader.savedPageUnavailable && update.isPreviousVersion:
            return
                "This version ends before your saved page. Start at the beginning or cancel to keep your place."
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
        case .choose(.missing(nil)):
            return requiresConnection
                ? "Unbound couldn’t match your saved passage. Reconnect to start at the beginning or cancel to keep your place."
                : "Unbound couldn’t match your saved passage. Start at the beginning or cancel to keep your place."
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
