import SwiftUI
import UnboundCore
import UnboundRendering

struct LibraryLinkPanel: View {
    let management: LibraryManagement
    let token: UUID
    let library: WindowLibrary
    let usage: DownloadUsage?
    @State private var download = LibraryDownload()
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var back: Bool
    @AccessibilityFocusState private var focus: Focus?

    private enum Focus { case name, failure }

    var body: some View {
        Group {
            if let prompt = management.prompt {
                RemoveLinkPanel(management: management, prompt: prompt)
            } else {
                details
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }

    private func refresh() {
        Task {
            guard management.id == token, management.prompt == nil, let entry = management.entry else {
                return
            }
            await download.inspect(entry, in: library)
        }
    }

    private func offlineStatus(_ entry: RememberedLink) -> String {
        if download.inspection == entry.inspection, let item = download.item {
            return OfflineSummary(item).compact(item)
        }
        return download.failed ? String(localized: "Can’t verify saved copy") : String(localized: "Checking…")
    }

    private func detail(_ name: LocalizedStringKey, value: String, id: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            Text(name).foregroundStyle(.primary.opacity(contrast == .increased ? 1 : 0.79))
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Text(verbatim: value).multilineTextAlignment(.trailing).fontWeight(.medium)
                .accessibilityLabel(Text(name))
                .accessibilityValue(Text(verbatim: value))
                .accessibilityIdentifier(id)
        }
    }

    private var information: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let entry = management.entry, let checked = entry.lastChecked, let updates = entry.updates {
                VStack(alignment: .leading, spacing: 5) {
                    if let host = entry.host {
                        Label {
                            Text(verbatim: host)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } icon: {
                            Image(systemName: "link")
                        }
                        .foregroundStyle(.primary.opacity(contrast == .increased ? 1 : 0.79))
                        .accessibilityIdentifier("manage.host")
                    }
                    Text(verbatim: entry.displayName)
                        .font(.title2.weight(.semibold))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .documentHelp(entry.displayName)
                        .accessibilityLabel("PDF title")
                        .accessibilityValue(Text(verbatim: entry.displayName))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($focus, equals: .name)
                        .accessibilityIdentifier("manage.name")
                }
                VStack(spacing: 8) {
                    let item = download.inspection == entry.inspection ? download.item : nil
                    detail(
                        item?.lastFailure == nil && item?.isCheckingPublisher != true
                            ? "Last checked" : "Last verified",
                        value: checked.formatted(date: .abbreviated, time: .shortened),
                        id: "manage.checked")
                    if item?.isCheckingPublisher == true {
                        detail(
                            "Publisher", value: String(localized: "Checking for changes"),
                            id: "manage.checking")
                    } else if let item, let failure = item.lastFailure {
                        let time = item.lastAttempt.formatted(date: .abbreviated, time: .shortened)
                        detail(
                            "Last check failed", value: String(localized: "\(failure.summary) · \(time)"),
                            id: "manage.lastFailure")
                    }
                    detail(
                        "Updates",
                        value: updates == .automatic
                            ? String(localized: "Automatic") : String(localized: "Manual"),
                        id: "manage.updates")
                    if let size = usage?.bytes(for: entry.id) {
                        let amount = Int64(size).formatted(.byteCount(style: .file, spellsOutZero: false))
                        detail("All downloads", value: amount, id: "manage.size")
                    }
                    detail("Offline access", value: offlineStatus(entry), id: "manage.offline")
                }
                Text(
                    "For pinning and automatic checks, open the PDF and select its status at the bottom to see Link Details."
                )
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("manage.hint")
                Divider()
            }
            if let problem = management.problem {
                Label {
                    Text(verbatim: problem.message)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineSpacing(2)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .accessibilityElement(children: .combine)
                .accessibilityFocused($focus, equals: .failure)
                .accessibilityIdentifier("manage.error")
            }
            if management.entry == nil && management.problem == nil {
                Text("This link is no longer available. Return to the library to try again.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                management.back(token)
            } label: {
                Label("Library", systemImage: "chevron.backward")
                    .frame(minHeight: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .focused($back)
            .accessibilityLabel("Back to Library")
            .accessibilityIdentifier("manage.back")
            .padding(.vertical, 16)

            Divider()
            ViewThatFits(in: .vertical) {
                information.fixedSize(horizontal: false, vertical: true)
                ScrollView { information }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .task(id: management.entry?.inspection) {
                if let entry = management.entry { await download.inspect(entry, in: library) }
            }
            .onDisappear { download.clearReading() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification))
            { _ in refresh() }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in refresh() }
            if let entry = management.entry, management.problem != .cleanupPending {
                HStack(spacing: 12) {
                    if management.isReviewing {
                        ProgressView().controlSize(.small).accessibilityLabel("Checking link")
                    }
                    Spacer()
                    if entry.hasDownloads {
                        Button("Remove Download…") { management.review(.download, from: token) }
                            .accessibilityIdentifier("manage.download")
                    }
                    Button("Forget Link…") { management.review(.link, from: token) }
                        .accessibilityIdentifier("manage.forget")
                }
                .disabled(management.isReviewing)
                .padding(.vertical, 18)
            }
        }
        .padding(.horizontal, 26)
        .frame(maxWidth: 540)
        .onAppear {
            back = true
            focus = management.problem == nil ? .name : .failure
        }
        .onChange(of: management.problem) { _, problem in
            if problem != nil { focus = .failure }
        }
    }
}

extension LibraryManagement.Problem {
    fileprivate var message: String {
        switch self {
        case .inUse:
            String(localized: "This PDF is open. Close it in every window, then try again.")
        case .busy:
            String(localized: "This link is busy. Wait for it to finish opening, then try again.")
        case .changed:
            String(localized: "The saved link changed. Review its details before trying again.")
        case .unavailable:
            String(localized: "Couldn’t change the library. Check available storage and try again.")
        case .cleanupPending:
            String(
                localized:
                    "The library was updated, but some files couldn’t be deleted. Unbound will try again when you next open this library."
            )
        }
    }
}

private struct RemoveLinkPanel: View {
    let management: LibraryManagement
    let prompt: LinkRemoval
    @AccessibilityFocusState private var heading: Bool

    private var download: Bool { prompt.action == .download }
    private var explanation: String {
        if download {
            return String(
                localized:
                    "Remove all downloaded versions and unpin this PDF. Keep the link and your place. Check for updates manually from now on. You’ll need a connection to open this PDF again."
            )
        }
        return String(
            localized:
                "Unbound will delete this link and all its data from this library, including downloads and saved reading positions. This can’t be undone."
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label {
                Text(download ? "Remove this download?" : "Forget this link?")
                    .font(.title2.bold())
            } icon: {
                Image(systemName: download ? "arrow.down.circle" : "minus.circle")
                    .font(.title2)
            }
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($heading)
            .accessibilityIdentifier("remove.title")
            VStack(alignment: .leading, spacing: 3) {
                if let title = prompt.title {
                    Text(verbatim: title).font(.headline)
                        .lineLimit(2).truncationMode(.middle)
                }
                if let host = prompt.host {
                    Text(verbatim: host)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            Text(verbatim: explanation)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("remove.explanation")
            HStack {
                if management.isRemoving {
                    ProgressView().controlSize(.small).accessibilityLabel("Removing")
                }
                Spacer()
                CancelRemoval { management.cancel(prompt.id) }
                    .accessibilityIdentifier("remove.cancel")
                Button(role: .destructive) {
                    management.confirm(prompt.id)
                } label: {
                    Text(download ? "Remove Download" : "Forget Link")
                }
                .accessibilityIdentifier("remove.confirm")
            }
            .disabled(management.isRemoving)
            .padding(.top, 6)
        }
        .padding(28)
        .frame(maxWidth: 444)
        .onAppear {
            heading = true
        }
    }
}
