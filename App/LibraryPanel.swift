import SwiftUI
import UnboundCore
import UnboundRendering

/// Stay in the covered window. No menu, window title or scene token carries a file name.
struct LibraryPanel: View {
    let reader: ReaderWindow
    let token: UUID
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var done: Bool
    @AccessibilityFocusState private var heading: Bool
    @State private var hover: UUID?

    var body: some View {
        if let selection = reader.management.id {
            LibraryLinkPanel(
                management: reader.management, token: selection, library: reader.library,
                usage: reader.storage.usage)
        } else if let selection = reader.storage.id {
            LibraryStoragePanel(storage: reader.storage, token: selection)
        } else {
            listing
        }
    }

    private var listing: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text("Library")
                    .font(.system(size: 24, weight: .semibold, design: .serif))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($heading)
                    .accessibilityIdentifier("library.title")
                Spacer()
                Button("Storage…") { reader.manageStorage(from: token) }
                    .accessibilityLabel("Download Storage…")
                    .accessibilityIdentifier("library.storage")
                Button("Done") { reader.dismissLibrary(token) }
                    .keyboardShortcut(.cancelAction)
                    .focused($done)
                    .accessibilityIdentifier("library.done")
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .frame(maxWidth: 720)
            Divider()
            if reader.recovery.state == .unavailable || reader.filesUnavailable {
                ContentUnavailableView {
                    Label {
                        Text("Library Unavailable").foregroundStyle(.primary)
                    } icon: {
                        Image(systemName: "externaldrive.badge.exclamationmark")
                            .foregroundStyle(.primary.opacity(0.75))
                    }
                } description: {
                    Text("Check available storage and try again.")
                        .foregroundStyle(.primary.opacity(contrast == .increased ? 1 : 0.8))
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
            } else if reader.localItems.isEmpty && reader.library.linkedItems.isEmpty
                && !reader.library.linksUnavailable
            {
                ContentUnavailableView {
                    Label {
                        Text("No Saved PDFs").foregroundStyle(.primary)
                    } icon: {
                        Image(systemName: "books.vertical").foregroundStyle(.primary.opacity(0.75))
                    }
                    .accessibilityIdentifier("library.empty")
                } description: {
                    Text("Open a PDF link or choose Remember This PDF while reading a local file.")
                        .foregroundStyle(.primary.opacity(contrast == .increased ? 1 : 0.8))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if reader.library.linksUnavailable {
                        HStack {
                            Text("Linked PDFs couldn’t be loaded.")
                            Spacer()
                            Button("Try Again") { Task { await reader.checkLibrary() } }
                                .accessibilityIdentifier("library.retryLinks")
                        }
                    }
                    links(reader.library.pinnedLinks, title: "Pinned", prefix: "library.pinned")
                    links(reader.library.otherLinks, title: "Linked PDFs", prefix: "library.link")
                    if !reader.localItems.isEmpty {
                        Section {
                            ForEach(Array(reader.localItems.enumerated()), id: \.element.id) { index, file in
                                row(file, index: index)
                            }
                        } header: {
                            Text("On This Mac")
                                .foregroundStyle(.primary)
                                .accessibilityAddTraits(.isHeader)
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .frame(maxWidth: 720)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .onAppear {
            done = true
            heading = true
        }
    }

    @ViewBuilder private func links(_ items: [RememberedLink], title: LocalizedStringKey, prefix: String)
        -> some View
    {
        if !items.isEmpty {
            Section {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, entry in
                    LibraryLinkRow(
                        entry: entry, reader: reader, token: token, identifier: "\(prefix).\(index)")
                }
            } header: {
                Text(title)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }

    private func row(_ file: RememberedFile, index: Int) -> some View {
        HStack(spacing: 14) {
            Button {
                guard reader.dismissLibrary(token) else { return }
                reader.reopenLocal(file.id)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 21, weight: .light))
                        .frame(width: 26)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: file.name)
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("Last read \(file.lastRead, format: .relative(presentation: .named))")
                            .font(.callout)
                            .foregroundStyle(.primary.opacity(contrast == .increased ? 1 : 0.79))
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .documentHelp(file.name)
            .accessibilityLabel(Text(verbatim: file.name))
            .accessibilityValue(Text("Last read \(file.lastRead, format: .relative(presentation: .named))"))
            .accessibilityIdentifier("library.open.\(index)")
            Button("Forget…") {
                guard reader.libraryID == token else { return }
                reader.requestRemoval(file.id)
            }
            .controlSize(.small)
            .accessibilityLabel(Text("Forget \(file.name)…"))
            .accessibilityIdentifier("library.forget.\(index)")
        }
        .accessibilityElement(children: .contain)
        .padding(.vertical, 10)
        .padding(.horizontal, 10)
        .background(.primary.opacity(hover == file.id ? 0.08 : 0), in: .rect(cornerRadius: 9))
        .onHover { inside in
            if inside { hover = file.id } else if hover == file.id { hover = nil }
        }
    }
}
