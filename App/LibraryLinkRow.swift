import SwiftUI
import UnboundCore
import UnboundRendering

extension RememberedLink {
    var displayName: String {
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return title }
        return host ?? String(localized: "Linked PDF")
    }
}

struct LibraryLinkRow: View {
    let entry: RememberedLink
    let reader: ReaderWindow
    let token: UUID
    let identifier: String
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var download = LibraryDownload()
    @State private var hovered = false

    private var item: UnboundCore.LibraryItem? {
        entry.inspection == download.inspection ? download.item : nil
    }

    private var status: String {
        if let item {
            let text = OfflineSummary(item).compact(item)
            return item.pinRequested && !item.isPinned
                ? String(localized: "Pin paused · \(text)") : text
        }
        if download.inspection == entry.inspection && download.failed {
            return String(localized: "Can’t verify saved copy")
        }
        return String(localized: "Checking saved copy…")
    }

    private var icon: String {
        guard entry.pinRequested else { return "link" }
        guard let item else { return "pin" }
        return item.isPinned ? "pin.fill" : "pin.slash"
    }

    private var schedule: String {
        entry.updates == .automatic
            ? String(localized: "Automatic checks") : String(localized: "Manual checks")
    }

    private var check: String {
        let when = entry.lastChecked.formatted(date: .numeric, time: .shortened)
        return String(localized: "Checked \(when)")
    }

    private var update: String? {
        if entry.hasOnlineUpdate { return String(localized: "Online-only update") }
        if entry.hasUpdate { return String(localized: "Update ready") }
        return item?.lastFailure?.summary
    }

    private var details: String {
        [entry.host, status, check, schedule, update].compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                reader.openEntry(entry, from: token)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .regular))
                        .frame(width: 26)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(verbatim: entry.displayName)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if let update {
                                Text(verbatim: update)
                                    .font(.caption.weight(.medium))
                                    .fixedSize()
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.primary.opacity(0.08), in: Capsule())
                            }
                        }
                        if let host = entry.host, entry.displayName != host {
                            Text(verbatim: host)
                                .font(.callout)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(.primary.opacity(contrast == .increased ? 1 : 0.79))
                        }
                        Text(verbatim: status)
                            .font(.callout.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: check + " · " + schedule)
                            .font(.callout)
                            .foregroundStyle(.primary.opacity(contrast == .increased ? 1 : 0.79))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .documentHelp(entry.displayName)
            .accessibilityLabel(Text(verbatim: entry.displayName))
            .accessibilityValue(Text(verbatim: details))
            .accessibilityIdentifier(identifier)
            Button("Manage…") {
                reader.manageLink(entry, from: token)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(Text("Manage \(entry.displayName)…"))
            .accessibilityIdentifier(identifier + ".manage")
        }
        .accessibilityElement(children: .contain)
        .padding(.vertical, 9)
        .padding(.horizontal, 10)
        .background(.primary.opacity(hovered ? 0.08 : 0), in: .rect(cornerRadius: 9))
        .onHover { hovered = $0 }
        .task(id: entry.inspection) { await download.inspect(entry, in: reader.library) }
        .onDisappear { download.clearReading() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) {
            _ in refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in refresh() }
    }

    private func refresh() {
        Task {
            guard reader.libraryID == token else { return }
            await download.inspect(entry, in: reader.library)
        }
    }
}
