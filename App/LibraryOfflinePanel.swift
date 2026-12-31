import SwiftUI
import UnboundCore
import UnboundRendering

struct LibraryOfflinePanel: View {
    let reader: ReaderWindow
    let token: UUID
    let reportID: UUID
    let back: () -> Void
    @FocusState private var focus: Focus?
    @AccessibilityFocusState private var heading: Bool
    @State private var selected: UUID?
    @Environment(\.colorSchemeContrast) private var contrast

    private enum Focus { case back, results, retry }
    private var check: LibraryOfflineCheck { reader.library.offlineCheck }
    private var isProtected: Bool { reader.session.scope == .protected }
    private var secondary: Color { contrast == .increased ? .primary : .librarySecondary }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(checking ? "Cancel" : "Back to Library", action: back)
                .keyboardShortcut(.cancelAction)
                .focusable(true, interactions: .edit)
                .focused($focus, equals: .back)
                .accessibilityIdentifier("offline.back")
            Text("Offline Availability")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($heading)
                .accessibilityIdentifier("offline.title")
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(18)
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .onAppear {
            focus = .back
            heading = true
        }
        .onKeyPress(keys: [.tab, KeyEquivalent("\u{19}")]) { key in
            guard key.modifiers.isEmpty || key.modifiers == [.shift] else { return .ignored }
            let back = key.modifiers.contains(.shift) || key.key.character == "\u{19}"
            return moveFocus(back: back) ? .handled : .ignored
        }
        .onChange(of: check.phase) { _, phase in
            if phase == .finished {
                let announcement =
                    isProtected
                    ? String(localized: "Offline check complete") : Summary(check.results).spoken
                AccessibilityNotification.Announcement(announcement).post()
            }
            if phase == .outdated, focus == .results { focus = .retry }
        }
    }

    private var checking: Bool {
        switch check.phase {
        case .listingPending, .checking: true
        default: false
        }
    }

    private func moveFocus(back: Bool) -> Bool {
        let stops: [Focus]
        switch check.phase {
        case .finished: stops = [.back, .results, .retry]
        case .outdated: stops = [.back, .retry]
        default: return false
        }
        guard let focus, let current = stops.firstIndex(of: focus) else { return false }
        let next = current + (back ? -1 : 1)
        guard stops.indices.contains(next) else { return false }
        self.focus = stops[next]
        return true
    }

    @ViewBuilder private var content: some View {
        switch check.phase {
        case .idle: EmptyView()
        case .listingPending:
            ProgressView("Loading pinned PDFs…")
                .accessibilityIdentifier("offline.loading")
        case .checking(let checked, let total):
            ProgressView(value: Double(checked), total: Double(total)) {
                Text("Checking pinned PDFs on this Mac…")
            } currentValueLabel: {
                Text("\(checked) of \(total) checked")
                    .monospacedDigit()
            }
            .accessibilityValue(Text("\(checked) of \(total) checked"))
            .statusAccessibility("offline.progress", in: reader) { [token, reportID] reader in
                guard let check = Self.liveCheck(in: reader, token: token, reportID: reportID),
                    case .checking(let checked, let total) = check.phase
                else { return nil }
                return String(localized: "Checking pinned PDFs. \(checked) of \(total) checked.")
            }
            .id(reportID)
        case .finished:
            report(Summary(check.results))
        case .noPins:
            message("No Pinned PDFs", details: "Pin a linked PDF in Link Details to keep its download.")
        case .listingUnavailable:
            message(
                "Can’t List Pinned PDFs",
                details: "Return to the Library and try loading your saved PDFs again.")
        case .outdated:
            message("Availability Changed", details: "Check again before relying on these downloads.")
            retry
        }
    }

    private func message(_ title: LocalizedStringKey, details: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
                .accessibilityIdentifier("offline.message")
            Text(details).foregroundStyle(secondary)
        }
    }

    private var retry: some View {
        Button("Check Again") {
            guard Self.liveCheck(in: reader, token: token, reportID: reportID) != nil else { return }
            if reader.startOfflineCheck(from: token) { focus = .back }
        }
        .focusable(true, interactions: .edit)
        .focused($focus, equals: .retry)
        .accessibilityIdentifier("offline.retry")
    }

    private func report(_ summary: Summary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 5) {
                GridRow {
                    tally("Ready offline", count: summary.ready.count)
                    tally("Available until a deadline", count: summary.limited.count)
                }
                GridRow {
                    tally("Connection required", count: summary.connection.count)
                    tally("Unable to verify", count: summary.unknown.count)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: summary.spoken))
            .statusAccessibility("offline.summary", in: reader) { [token, reportID] reader in
                guard let check = Self.liveCheck(in: reader, token: token, reportID: reportID),
                    check.phase == .finished
                else { return nil }
                return Summary(check.results).spoken
            }
            .id(reportID)
            Divider()
            List(selection: $selected) {
                ForEach(Array(summary.rows.enumerated()), id: \.element.id) { index, result in
                    row(result, index: index)
                        .tag(result.id)
                }
            }
            .listStyle(.plain)
            .accessibilityLabel("Checked PDFs")
            .accessibilityIdentifier("offline.results")
            .focused($focus, equals: .results)
            .onKeyPress(.return) {
                guard let entry = summary.rows.first(where: { $0.id == selected })?.entry else {
                    return .ignored
                }
                manage(entry)
                return .handled
            }
            retry
        }
    }

    private func tally(_ title: LocalizedStringKey, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(count, format: .number).monospacedDigit().fontWeight(.semibold)
            Text(title)
        }
    }

    private func row(_ result: LibraryOfflineCheck.Result, index: Int) -> some View {
        let name = result.entry.displayName
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.primary)
                if let host = result.entry.host, host != name {
                    Text(verbatim: host).lineLimit(1).truncationMode(.middle)
                }
                Text(verbatim: Self.status(result))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout)
            .foregroundStyle(secondary)
            .statusAccessibility("offline.status.\(index)", in: reader) { [token, reportID] reader in
                guard let check = Self.liveCheck(in: reader, token: token, reportID: reportID),
                    check.phase == .finished, result.entry.pinRequested
                else { return nil }
                return Self.spokenStatus(result)
            }
            .id(reportID)
            Spacer(minLength: 0)
            Button("Manage…") { manage(result.entry) }
                .buttonStyle(.borderless)
                .foregroundStyle(contrast == .increased ? .primary : Color.libraryAction)
                .accessibilityLabel(isProtected ? Text("Manage Linked PDF…") : Text("Manage \(name)…"))
                .accessibilityIdentifier("offline.manage.\(index)")
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .contain)
    }

    private static func status(_ result: LibraryOfflineCheck.Result) -> String {
        result.item.map { OfflineSummary($0).compact($0) } ?? String(localized: "Can’t verify saved copy")
    }

    private static func spokenStatus(_ result: LibraryOfflineCheck.Result) -> String {
        let name = result.entry.displayName
        let status = status(result)
        if let host = result.entry.host, host != name {
            return String(localized: "\(name), \(host), \(status)")
        }
        return String(localized: "\(name), \(status)")
    }

    private static func liveCheck(in reader: ReaderWindow, token: UUID, reportID: UUID)
        -> LibraryOfflineCheck?
    {
        let check = reader.library.offlineCheck
        guard reader.libraryID == token, reader.management.id == nil, reader.storage.id == nil,
            reader.removal.prompt == nil, check.presentationID == reportID
        else { return nil }
        return check
    }

    private func manage(_ entry: RememberedLink) {
        guard let check = Self.liveCheck(in: reader, token: token, reportID: reportID),
            check.results.contains(where: { $0.entry.inspection == entry.inspection })
        else { return }
        reader.manageLink(entry, from: token)
    }

    private struct Summary {
        var ready: [LibraryOfflineCheck.Result] = []
        var limited: [LibraryOfflineCheck.Result] = []
        var connection: [LibraryOfflineCheck.Result] = []
        var unknown: [LibraryOfflineCheck.Result] = []
        var rows: [LibraryOfflineCheck.Result] { connection + unknown + limited + ready }
        var spoken: String {
            String(
                localized:
                    "Ready offline \(ready.count), available until a deadline \(limited.count), connection required \(connection.count), unable to verify \(unknown.count)."
            )
        }

        init(_ results: [LibraryOfflineCheck.Result]) {
            for result in results {
                switch result.item?.reuse {
                case .offline: ready.append(result)
                case .offlineUntil: limited.append(result)
                case .connectionRequired, .onlineOnly: connection.append(result)
                case nil: unknown.append(result)
                }
            }
        }
    }
}
