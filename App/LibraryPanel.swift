import SwiftUI
import UnboundCore
import UnboundRendering

/// Stay in the covered window. No menu, window title or scene token carries a file name.
struct LibraryPanel: View {
    let reader: ReaderWindow
    let token: UUID
    var announceResults: (String) -> Void = { AccessibilityNotification.Announcement($0).post() }
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.usesWindowToolbar) private var toolbar
    enum Focus: Hashable {
        case done, list, search
        case filter(LibrarySource)
        case sort, retry, reset, openPDF, openURL, offline
        case action(UUID)
    }
    @FocusState private var focus: Focus?
    @State private var sortTarget = LibrarySortMenu.Target()
    @AccessibilityFocusState private var heading: Bool
    @State private var countRequest: UUID?
    @State private var returningFromOffline = false

    private var library: WindowLibrary { reader.library }
    private var secondary: Color { contrast == .increased ? .primary : .librarySecondary }
    private var unavailable: Bool {
        reader.recovery.state == .unavailable || (library.filesUnavailable && library.linksUnavailable)
    }
    private var showsSort: Bool { !unavailable && !library.isLoading && library.count(.all) != 0 }
    private var needsRetry: Bool {
        unavailable || (!library.isLoading && (library.filesUnavailable || library.linksUnavailable))
    }

    var body: some View {
        content
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification))
        { _ in reader.invalidateOfflineCheck(from: token) }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) {
                _ in reader.invalidateOfflineCheck(from: token)
            }
    }

    @ViewBuilder private var content: some View {
        if let selection = reader.management.id {
            LibraryLinkPanel(
                management: reader.management, token: selection, library: library,
                usage: reader.storage.usage)
        } else if let selection = reader.storage.id {
            LibraryStoragePanel(storage: reader.storage, token: selection)
        } else if let report = library.offlineCheck.presentationID {
            LibraryOfflinePanel(reader: reader, token: token, reportID: report) {
                guard library.offlineCheck.presentationID == report else { return }
                guard reader.closeOfflineCheck(from: token) else { return }
                returningFromOffline = true
            }
        } else {
            listing
        }
    }

    private var listing: some View {
        GeometryReader { proxy in
            let sidebar = proxy.size.width >= 820
            let compact = proxy.size.width - (sidebar ? 186 : 0) < 630
            let inset: CGFloat = compact ? 17 : 26
            HStack(spacing: 0) {
                if sidebar {
                    LibraryFilters(reader: reader, token: token, sidebar: true, focus: $focus)
                    Divider()
                }
                VStack(spacing: 0) {
                    header(compact: compact, sidebar: sidebar)
                        .padding(.horizontal, inset)
                    if unavailable {
                        failure
                        offlineButton
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(8)
                            .padding(.horizontal, inset - 8)
                    } else if library.isLoading {
                        ProgressView("Loading saved PDFs…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .accessibilityIdentifier("library.loading")
                    } else {
                        results(library.results, compact: compact, inset: inset)
                    }
                }
                .frame(maxWidth: 1020, maxHeight: .infinity)
                .frame(maxWidth: .infinity)
            }
            // AppKit can encode Shift-Tab as NSBackTabCharacter.
            .onKeyPress(keys: [.tab, KeyEquivalent("\u{19}")]) { key in
                guard key.modifiers.isEmpty || key.modifiers == [.shift],
                    let current = sortTarget.isFocused ? .sort : focus, current != .search
                else {
                    return .ignored
                }
                let back = key.modifiers.contains(.shift) || key.key.character == "\u{19}"
                return moveFocus(from: current, sidebar: sidebar, back: back) ? .handled : .ignored
            }
        }
        .background(.background)
        // The footer is absent during loading and for an unavailable source.
        // Keep the user's request until an actual count can be announced.
        .onChange(of: library.query) { countRequest = UUID() }
        .onChange(of: library.source) { countRequest = UUID() }
        .onDisappear { countRequest = nil }
        .onChange(of: needsRetry) { _, needed in
            guard !needed, focus == .retry else { return }
            focusResults()
        }
        .toolbar {
            if toolbar {
                ToolbarItem(placement: .primaryAction) { storage.labelStyle(.titleAndIcon) }
                ToolbarItem(placement: .confirmationAction) {
                    // The toolbar rejoins the window when the offline report closes.
                    LibraryDoneButton(
                        reader: reader, token: token,
                        shouldFocus: { !returningFromOffline && focus != .offline }
                    ) { focus = .search }
                }
            }
        }
        .onAppear {
            if returningFromOffline {
                focus = .offline
                returningFromOffline = false
                return
            }
            guard !library.hasSelection || unavailable else { return }
            heading = true
            if !toolbar { focus = .done }
        }
    }

    // Keep a single reading order across the sidebar and inline layouts. The
    // native toolbar and field editor handle entry. Leave the ends to AppKit.
    private func moveFocus(from current: Focus, sidebar: Bool, back: Bool = false) -> Bool {
        var stops: [Focus] = [.search]
        let sortable = showsSort
        if sidebar || sortable { stops += LibrarySource.allCases.map(Focus.filter) }
        if sortable { stops.append(.sort) }
        if needsRetry { stops.append(.retry) }
        if !unavailable && !library.isLoading && library.count(.all) == 0 {
            stops += [.openPDF, .openURL]
        }
        if sortable {
            let rows = library.results
            if rows.isEmpty {
                // Show All PDFs appears only for empty results from an available source.
                if library.count(library.source) != nil { stops.append(.reset) }
            } else {
                stops.append(.list)
                if let id = library.selected(in: rows) { stops.append(.action(id)) }
            }
        }
        if !library.isLoading { stops.append(.offline) }
        guard let index = stops.firstIndex(of: current) else { return false }
        let next = index + (back ? -1 : 1)
        guard stops.indices.contains(next) else { return false }
        // SwiftUI can defer or skip the native pop-up. Deliver the next key to it immediately.
        if stops[next] == .sort { return sortTarget.focus() }
        focus = stops[next]
        return true
    }

    private func focusResults() {
        focus = library.results.isEmpty ? .search : .list
    }

    private var offlineButton: some View {
        LibraryRecoveryButton(
            title: "Check Offline Availability…", focus: $focus, target: .offline
        ) {
            reader.startOfflineCheck(from: token)
        }
        .accessibilityIdentifier("library.checkOffline")
    }

    @ViewBuilder private func results(_ rows: [RecentDocument], compact: Bool, inset: CGFloat) -> some View {
        let incomplete = library.count(library.source) == nil
        if rows.isEmpty && incomplete {
            ListingProblem(reader: reader, token: token, centered: true, focus: $focus)
        } else {
            if needsRetry {
                ListingProblem(reader: reader, token: token, focus: $focus)
            }
            if rows.isEmpty {
                empty.onAppear { if library.hasSelection { focus = .search } }
            } else {
                documents(rows, compact: compact)
                    .padding(.horizontal, inset - 8)
            }
        }
        HStack(spacing: 12) {
            if !rows.isEmpty || !incomplete && library.count(.all) != 0 {
                footer(count: rows.count, compact: compact, incomplete: incomplete)
            }
            Spacer(minLength: 0)
            offlineButton
        }
        .frame(minHeight: compact ? 40 : 46)
        .padding(.horizontal, inset)
    }

    private var storage: some View {
        Button {
            reader.manageStorage(from: token)
        } label: {
            Label("Storage…", systemImage: "externaldrive")
                .frame(minWidth: 24, minHeight: 24)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Download Storage…")
        .accessibilityIdentifier("library.storage")
        .help("Download Storage…")
    }

    private var doneButton: some View {
        Button("Done") { reader.dismissLibrary(token) }
            .keyboardShortcut(.cancelAction)
            .focusable(true, interactions: .edit)
            .focused($focus, equals: .done)
            .accessibilityIdentifier("library.done")
    }

    private func header(compact: Bool, sidebar: Bool) -> some View {
        VStack(spacing: compact ? 10 : 18) {
            HStack(spacing: compact ? 10 : 15) {
                Text("Library")
                    .font(.system(size: compact ? 23 : 31, weight: .bold, design: .serif))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($heading)
                    .accessibilityIdentifier("library.title")
                Spacer(minLength: 0)
                LibrarySearchField(reader: reader, token: token, focusList: { focus = .list }) {
                    moveFocus(from: .search, sidebar: sidebar)
                }
                .frame(minWidth: 125, maxWidth: compact ? 190 : 220)
                .focused($focus, equals: .search)
                if !toolbar {
                    if compact {
                        storage.labelStyle(.iconOnly)
                    } else {
                        storage.labelStyle(.titleAndIcon).buttonStyle(.borderless).foregroundStyle(.primary)
                    }
                    doneButton
                }
            }
            if showsSort {
                HStack(spacing: 0) {
                    if !sidebar {
                        LibraryFilters(reader: reader, token: token, sidebar: false, focus: $focus)
                        Spacer(minLength: 6)
                    }
                    LibrarySortMenu(reader: reader, token: token, target: sortTarget) { back in
                        moveFocus(from: .sort, sidebar: sidebar, back: back)
                    }
                    if sidebar {
                        Spacer(minLength: 6)
                        HStack(spacing: 16) {
                            Text("Position").accessibilityAddTraits(.isHeader).frame(
                                width: 112, alignment: .leading)
                            Text("Availability").accessibilityAddTraits(.isHeader).frame(
                                width: 160, alignment: .leading)
                        }
                        .font(.body.weight(.medium))
                        .foregroundStyle(secondary)
                        .padding(.trailing, 39)
                    }
                }
            }
        }
        .padding(.top, compact ? 13 : 20)
        .padding(.bottom, compact ? 9 : 11)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func documents(_ rows: [RecentDocument], compact: Bool) -> some View {
        let current = library.selected(in: rows)
        let selection = Binding<UUID?>(
            get: { library.selected(in: rows) },
            set: { if let id = $0 { reader.browse(.select(id), from: token) } })
        return ScrollViewReader { scroll in
            GeometryReader { proxy in
                List(rows, selection: selection) { document in
                    LibraryDocumentRow(
                        reader: reader, token: token, document: document, compact: compact,
                        viewport: proxy.frame(in: .global), contrast: contrast, focus: $focus,
                        selected: current == document.id
                    )
                    .tag(document.id)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .background {
                        if current == document.id {
                            let shape = RoundedRectangle(cornerRadius: 8)
                            shape.fill(Color.libraryFill.opacity(0.17))
                                .overlay {
                                    if focus == .list {
                                        shape.strokeBorder(Color.libraryAction, lineWidth: 2)
                                    }
                                }
                                .padding(.horizontal, 1)
                                .background(.background, ignoresSafeAreaEdges: [])
                                .padding(.horizontal, -8)
                        }
                    }
                }
                .listStyle(.plain)
                .environment(\.defaultMinListRowHeight, compact ? 60 : 72)
                .scrollContentBackground(.hidden)
                .accessibilityLabel("Saved PDFs")
                .accessibilityIdentifier("library.list")
                .focused($focus, equals: .list)
                .onKeyPress(.return) {
                    let id = selection.wrappedValue
                    guard let row = rows.first(where: { $0.id == id }) else {
                        return .ignored
                    }
                    reader.activateLibraryDocument(row, from: token)
                    return .handled
                }
                .task {
                    // Let the toolbar and table join the window before directing focus.
                    await Task.yield()
                    guard !Task.isCancelled, reader.libraryID == token,
                        selection.wrappedValue != nil, focus != .offline
                    else { return }
                    focus = .list
                }
                .onChange(of: rows.firstIndex { $0.id == current }, initial: true) { _, index in
                    if let index { scroll.scrollTo(rows[index].id) }
                }
                .task(id: proxy.size) {
                    // The table updates row heights after the enclosing window resizes.
                    // Keep the focused row in view without replacing the list or its cells.
                    await Task.yield()
                    guard !Task.isCancelled, reader.libraryID == token, focus == .list,
                        let current = selection.wrappedValue
                    else { return }
                    scroll.scrollTo(current)
                }
            }
        }
    }

    private var failure: some View {
        ContentUnavailableView {
            Label {
                Text("Library Unavailable").foregroundStyle(.primary)
            } icon: {
                Image(systemName: "externaldrive.badge.exclamationmark").foregroundStyle(secondary)
            }
        } description: {
            Text("Check available storage and try again.").foregroundStyle(secondary)
        } actions: {
            LibraryRecoveryButton.retry(reader: reader, token: token, focus: $focus)
                .accessibilityIdentifier("library.retry")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var empty: some View {
        ContentUnavailableView {
            if library.count(.all) == 0 {
                Label {
                    Text("No Saved PDFs").foregroundStyle(.primary)
                } icon: {
                    Image(systemName: "books.vertical").foregroundStyle(secondary)
                }
                .accessibilityIdentifier("library.empty")
            } else {
                Label {
                    Text("No Matching PDFs").foregroundStyle(.primary)
                } icon: {
                    Image(systemName: "magnifyingglass").foregroundStyle(secondary)
                }
                .accessibilityIdentifier("library.noMatches")
            }
        } description: {
            if library.count(.all) == 0 {
                Text("Open a PDF link or choose Remember This PDF while reading a local file.")
                    .foregroundStyle(secondary)
            } else {
                Text("Try a different title, filename, host or source.").foregroundStyle(secondary)
            }
        } actions: {
            if library.count(.all) == 0 {
                HStack(spacing: 12) {
                    LibraryRecoveryButton(title: "Open PDF…", focus: $focus, target: .openPDF) {
                        guard reader.dismissLibrary(token) else { return }
                        reader.choosePDF()
                    }
                    .accessibilityIdentifier("library.open")
                    LibraryRecoveryButton(title: "Open URL…", focus: $focus, target: .openURL) {
                        guard reader.dismissLibrary(token) else { return }
                        reader.enterLink()
                    }
                    .accessibilityIdentifier("library.link")
                }
            } else {
                LibraryRecoveryButton(title: "Show All PDFs", focus: $focus, target: .reset) {
                    guard reader.browse(.filter(.all), from: token),
                        reader.browse(.search(""), from: token)
                    else { return }
                    focusResults()
                }
                .accessibilityIdentifier("library.reset")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private struct ResultFeedback: Equatable {
        let request: UUID?
        let text: String
    }

    private func footer(count: Int, compact: Bool, incomplete: Bool) -> some View {
        let filtered = !library.query.isEmpty || library.source != .all
        let text: String
        if incomplete {
            text = count == 1 ? String(localized: "1 PDF shown") : String(localized: "\(count) PDFs shown")
        } else if filtered {
            text = count == 1 ? String(localized: "1 result") : String(localized: "\(count) results")
        } else {
            text = count == 1 ? String(localized: "1 PDF") : String(localized: "\(count) PDFs")
        }
        return Text(verbatim: text)
            .font(.callout.weight(.medium))
            .foregroundStyle(secondary)
            .frame(height: compact ? 32 : 46)
            .accessibilityIdentifier("library.results")
            .task(id: ResultFeedback(request: countRequest, text: text)) {
                guard let request = countRequest else { return }
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                guard !Task.isCancelled, reader.libraryID == token, countRequest == request else { return }
                countRequest = nil
                announceResults(text)
            }
    }
}

struct LibraryRecoveryButton: View {
    let title: LocalizedStringKey
    let focus: FocusState<LibraryPanel.Focus?>.Binding?
    let target: LibraryPanel.Focus
    let action: () -> Void

    static func retry(
        reader: ReaderWindow, token: UUID?, focus: FocusState<LibraryPanel.Focus?>.Binding?
    ) -> Self {
        Self(title: "Try Again", focus: focus, target: .retry) {
            Task {
                guard reader.libraryID == token else { return }
                await reader.checkLibrary()
            }
        }
    }

    var body: some View {
        let button = Button(title, action: action)
        if let focus {
            button
                .focusable(true, interactions: .edit)
                .focused(focus, equals: target)
                .focusEffectDisabled()
                .overlay {
                    if focus.wrappedValue == target {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(Color.libraryAction, lineWidth: 2)
                            .allowsHitTesting(false)
                    }
                }
                .onKeyPress(.space, phases: .down) { key in
                    guard key.modifiers.isEmpty else { return .ignored }
                    action()
                    return .handled
                }
        } else {
            button
        }
    }
}
