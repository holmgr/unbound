import SwiftUI
import UnboundCore
import UnboundRendering

/// Stay in the covered window. No menu, window title or scene token carries a file name.
struct LibraryPanel: View {
    let reader: ReaderWindow
    let token: UUID
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.usesWindowToolbar) private var toolbar
    @FocusState private var done: Bool
    @AccessibilityFocusState private var heading: Bool

    private var library: WindowLibrary { reader.library }
    private var secondary: Color { contrast == .increased ? .primary : .librarySecondary }
    private var unavailable: Bool {
        reader.recovery.state == .unavailable || (library.filesUnavailable && library.linksUnavailable)
    }

    var body: some View {
        if let selection = reader.management.id {
            LibraryLinkPanel(
                management: reader.management, token: selection, library: library,
                usage: reader.storage.usage)
        } else if let selection = reader.storage.id {
            LibraryStoragePanel(storage: reader.storage, token: selection)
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
                    LibraryFilters(reader: reader, token: token, sidebar: true)
                    Divider()
                }
                VStack(spacing: 0) {
                    header(compact: compact, sidebar: sidebar)
                        .padding(.horizontal, inset)
                    if unavailable {
                        failure
                    } else if library.isLoading {
                        ProgressView("Loading saved PDFs…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .accessibilityIdentifier("library.loading")
                    } else {
                        if library.filesUnavailable || library.linksUnavailable {
                            ListingProblem(reader: reader, token: token)
                        }
                        let rows = library.results
                        if rows.isEmpty {
                            empty
                        } else {
                            documents(rows, compact: compact)
                                .padding(.horizontal, inset - 8)
                        }
                        if !rows.isEmpty || library.count(.all) != 0 {
                            footer(count: rows.count, compact: compact)
                        }
                    }
                }
                .frame(maxWidth: 1020, maxHeight: .infinity)
                .frame(maxWidth: .infinity)
            }
        }
        .background(.background)
        .toolbar {
            if toolbar {
                ToolbarItem(placement: .primaryAction) { storage }
                ToolbarItem(placement: .confirmationAction) { doneButton }
            }
        }
        .onAppear {
            done = true
            heading = true
        }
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
            .focused($done)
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
                LibrarySearchField(reader: reader, token: token)
                    .frame(minWidth: 125, maxWidth: compact ? 190 : 220)
                if !toolbar {
                    if compact {
                        storage.labelStyle(.iconOnly)
                    } else {
                        storage.labelStyle(.titleAndIcon).buttonStyle(.borderless).foregroundStyle(.primary)
                    }
                    doneButton
                }
            }
            if !unavailable && !library.isLoading && library.count(.all) != 0 {
                HStack(spacing: 0) {
                    if !sidebar {
                        LibraryFilters(reader: reader, token: token, sidebar: false)
                        Spacer(minLength: 6)
                    }
                    LibrarySortMenu(reader: reader, token: token)
                    if sidebar {
                        Spacer(minLength: 6)
                        HStack(spacing: 16) {
                            Text("Position").frame(width: 112, alignment: .leading)
                            Text("Availability").frame(width: 160, alignment: .leading)
                        }
                        .font(.callout.weight(.medium))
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
        GeometryReader { proxy in
            List(rows) { document in
                LibraryDocumentRow(
                    reader: reader, token: token, document: document, compact: compact,
                    viewport: proxy.frame(in: .global)
                )
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, compact ? 60 : 72)
            .scrollContentBackground(.hidden)
            .accessibilityLabel("Saved PDFs")
            .accessibilityIdentifier("library.list")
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
            Button("Try Again") {
                Task {
                    guard reader.libraryID == token else { return }
                    await reader.checkLibrary()
                }
            }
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
            if library.count(.all) != 0 {
                Button("Show All PDFs") {
                    reader.browse(.filter(.all), from: token)
                    reader.browse(.search(""), from: token)
                }
                .accessibilityIdentifier("library.reset")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func footer(count: Int, compact: Bool) -> some View {
        let filtered = !library.query.isEmpty || library.source != .all
        let text: String
        if filtered {
            text = count == 1 ? String(localized: "1 result") : String(localized: "\(count) results")
        } else {
            text = count == 1 ? String(localized: "1 PDF") : String(localized: "\(count) PDFs")
        }
        return Text(verbatim: text)
            .font(.callout.weight(.medium))
            .foregroundStyle(secondary)
            .frame(height: compact ? 32 : 46)
            .accessibilityIdentifier("library.results")
            .task(id: text) {
                guard filtered else { return }
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                guard reader.libraryID == token else { return }
                AccessibilityNotification.Announcement(text).post()
            }
    }
}
