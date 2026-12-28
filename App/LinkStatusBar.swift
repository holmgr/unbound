import SwiftUI
import UnboundCore
import UnboundRendering

struct OfflineSummary {
    let title: String
    let icon: String
    let explanation: String

    @MainActor init(_ link: WindowLink) {
        switch link.status {
        case .inactive, .inspecting:
            title = String(localized: "Checking saved copy…")
            icon = "internaldrive"
            explanation = String(localized: "Confirming that this Mac can reopen the PDF.")
        case .unavailable:
            title = String(localized: "Can’t verify saved copy")
            icon = "exclamationmark.triangle"
            explanation = String(localized: "Check this Mac’s storage before you go offline.")
        case .ready, .temporary:
            guard let item = link.item else {
                self = .online
                return
            }
            self = OfflineSummary(item)
        }
    }

    private static let online = OfflineSummary(
        title: String(localized: "Online only"), icon: "globe",
        explanation: String(
            localized:
                "This publisher doesn’t allow a saved copy. Closing this window ends access to this PDF. Your position won’t be saved."
        ))

    private init(title: String, icon: String, explanation: String) {
        self.title = title
        self.icon = icon
        self.explanation = explanation
    }

    func compact(_ item: UnboundCore.LibraryItem?) -> String {
        guard let item else { return title }
        switch item.reuse {
        case .offline where !item.isFresh || item.lastFailure != nil:
            let date = item.verifiedAt.formatted(date: .numeric, time: .shortened)
            return String(localized: "Offline copy · Verified \(date)")
        case .offlineUntil(let deadline):
            let time = deadline.formatted(date: .numeric, time: .standard)
            return item.isPinned
                ? String(localized: "Pinned offline until \(time)")
                : String(localized: "Offline until \(time)")
        default: return title
        }
    }

    init(_ item: UnboundCore.LibraryItem) {
        switch item.reuse {
        case .offline:
            if item.isFresh && item.lastFailure == nil {
                title =
                    item.isPinned ? String(localized: "Pinned offline") : String(localized: "Offline ready")
            } else {
                let date = item.verifiedAt.formatted(date: .abbreviated, time: .shortened)
                title = String(localized: "Offline copy · Verified \(date)")
            }
            icon = item.isPinned ? "pin.fill" : "checkmark.circle"
            if item.revision != item.defaultRevision {
                explanation = String(
                    localized:
                        "This older copy is available on this Mac. Pinning applies to the revision that opens by default."
                )
                return
            }
            explanation =
                item.isPinned
                ? String(
                    localized:
                        "This Mac keeps your copy when freeing space. You can reopen it without a connection."
                )
                : String(
                    localized:
                        "You can reopen this copy without a connection. Pin it to keep it when Unbound frees space."
                )
        case .offlineUntil(let date):
            let time = date.formatted(date: .abbreviated, time: .standard)
            title =
                item.isPinned
                ? String(localized: "Pinned offline until \(time)")
                : String(localized: "Offline until \(time)")
            icon = item.isPinned ? "pin.fill" : "clock"
            explanation = String(
                localized:
                    "After this time, reconnect to the publisher to reopen the PDF, even if it’s pinned.")
        case .connectionRequired:
            title = String(localized: "Connection required")
            icon = "wifi"
            explanation =
                item.byteCount == 0
                ? String(
                    localized:
                        "This Mac has no usable download. Connect to the publisher to download the PDF again."
                )
                : String(
                    localized:
                        "You can keep reading. Reopening this copy requires a successful check with the publisher."
                )
        case .onlineOnly:
            self = .online
        }
    }
}

struct LinkStatusBar: View {
    let reader: ReaderWindow
    @State private var details = false
    @State private var hovered = false

    var body: some View {
        let link = reader.link
        let summary = OfflineSummary(link)
        let storage = reader.checkStorageAction
        if let storage, let failure = link.failure {
            Divider()
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: failure.summary)
                        .font(.callout.weight(.semibold))
                        .accessibilityLabel("Last check")
                        .accessibilityValue(Text(verbatim: failure.summary))
                        .accessibilityIdentifier("link.failure")
                    Text(verbatim: failure.explanation)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("link.storageReason")
                }
                Spacer(minLength: 0)
                Button("Storage…", action: storage)
                    .accessibilityLabel("Download Storage…")
                    .accessibilityIdentifier("link.storage")
                Button("Try Again", action: reader.checkForChanges)
                    .disabled(!reader.canCheckForChanges)
                    .accessibilityHint("Check the publisher again.")
                    .accessibilityIdentifier("link.tryAgain")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        Divider()
        HStack(spacing: 10) {
            Button {
                details.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: summary.icon)
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: summary.title).fixedSize()
                        if let item = link.item, item.reuse == .offline, item.lastFailure != nil {
                            Text(verbatim: summary.compact(item)).font(.caption).fixedSize()
                        }
                        Text(verbatim: summary.compact(link.item))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Image(systemName: "chevron.up").font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.primary)
                .frame(minHeight: 24)
                .padding(.horizontal, 6)
                .background(
                    .primary.opacity(hovered || details ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 5)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .accessibilityLabel("Link details")
            .accessibilityValue(Text(verbatim: summary.title))
            .accessibilityHint(Text(verbatim: summary.explanation))
            .accessibilityIdentifier("link.status")
            .popover(isPresented: $details) { LinkDetails(link: link) }
            Spacer(minLength: 0)
            if reader.display.progress.status == .failed {
                Button("Retry Saving Position") { reader.display.progress.retry() }
                    .accessibilityIdentifier("link.retrySave")
            } else if reader.needsLinkRetry {
                Button("Retry Saving Link Change") { reader.retryWrite() }
                    .accessibilityIdentifier("link.retrySetting")
            } else if link.status == .unavailable {
                Button("Try Again") { link.inspect() }
                    .accessibilityHint("Check the saved copy again.")
                    .accessibilityIdentifier("link.retryStatus")
            } else {
                if let online = link.onlineUpdate, online.isDeferred {
                    OpenOnlineButton(reader: reader, offer: online).controlSize(.small)
                } else if let choice = reader.versions.update, choice.isDeferred,
                    reader.versions.match == nil, reader.versions.problem == nil, !link.isChecking
                {
                    ViewLinkUpdate(reader: reader, choice: choice).controlSize(.small)
                }
                if !reader.versions.previous.isEmpty {
                    Button {
                        reader.showPreviousVersions()
                    } label: {
                        Label("Previous Versions…", systemImage: "clock.arrow.circlepath")
                            .labelStyle(.iconOnly)
                    }
                    .controlSize(.small)
                    .disabled(!reader.canShowPreviousVersions)
                    .help("Previous Versions (⌥⌘R)")
                    .accessibilityIdentifier("link.previous")
                }
                if storage == nil { PublisherCheckButton(reader: reader) }
            }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) {
            _ in link.inspect()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in
            link.inspect()
        }
    }
}

struct LinkDetails: View {
    let link: WindowLink

    var body: some View {
        let summary = OfflineSummary(link)
        VStack(alignment: .leading, spacing: 10) {
            if let host = link.host {
                Text(verbatim: host)
                    .font(.headline)
                    .lineLimit(1).truncationMode(.middle)
                    .accessibilityLabel("Publisher")
                    .accessibilityValue(Text(verbatim: host))
                    .accessibilityIdentifier("link.publisher")
            }
            Label {
                Text(verbatim: summary.title)
            } icon: {
                Image(systemName: summary.icon)
            }
            .font(.body.weight(.medium))
            .accessibilityIdentifier("link.eligibility")
            Text(verbatim: summary.explanation)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("link.reason")
            if let item = link.item {
                Divider()
                row("This copy verified", item.verifiedAt, "link.verified")
                row("Publisher verified", item.publisherVerifiedAt, "link.sourceVerified")
                if let failure = link.failure, !link.isChecking {
                    row("Last attempt", item.lastAttempt, "link.attempt")
                    Text(verbatim: failure.explanation)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("link.failureReason")
                }
                if item.reuse != .onlineOnly {
                    LinkSettings(link: link, item: item)
                }
            }
        }
        .frame(width: 316, alignment: .leading)
        .padding(18)
    }

    private func row(_ label: LocalizedStringKey, _ date: Date, _ id: String) -> some View {
        let value = date.formatted(date: .abbreviated, time: .shortened)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).accessibilityHidden(true)
            Spacer(minLength: 0)
            Text(verbatim: value)
                .accessibilityLabel(Text(label))
                .accessibilityValue(Text(verbatim: value))
                .accessibilityIdentifier(id)
        }
        .font(.callout)
    }
}
