import SwiftUI
import UnboundCore
import UnboundRendering

struct FindCommands: Commands {
    @FocusedValue(ReaderWindow.self) private var reader

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Find…") { try? reader?.finder.begin() }
                .keyboardShortcut("f")
                .disabled(reader?.display.reading?.summary.allowsCopy != true)
            Button("Find Next") { _ = try? reader?.finder.search() }
                .keyboardShortcut("g")
                .disabled(reader?.finder.canSearch != true)
            Button("Find Previous") { _ = try? reader?.finder.search(.backward) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(reader?.finder.canSearch != true)
        }
    }
}

struct FindBar: View {
    let finder: WindowFind
    @FocusState private var active: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            controls
            if let page = finder.pageToInspect, let focus = finder.focus {
                HStack(spacing: 10) {
                    if let message { status(message) }
                    Spacer(minLength: 0)
                    let title = Text("View page \(page + 1) in Original")
                    Button {
                        _ = try? finder.inspectGap(on: page, from: focus)
                    } label: {
                        title
                    }
                    .accessibilityLabel(finder.isProtected ? Text("View in Original") : title)
                    .accessibilityIdentifier("find.inspect-original")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .defaultFocus($active, true, priority: .userInitiated)
        .onExitCommand { finder.dismiss() }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            if finder.isProtected {
                PrivateFindField(finder: finder)
                    .id(finder.focus)
                    .frame(minWidth: 130)
            } else {
                TextField(
                    "Find in document",
                    text: Binding(
                        get: { finder.query },
                        set: { text in
                            if text != finder.query { try? finder.edit(text) }
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .accessibilityLabel("Find in document")
                .accessibilityIdentifier("find.query")
                .frame(minWidth: 130)
                .focused($active)
                .task(id: finder.focus) {
                    // Allow the window to finish inserting its controls before taking
                    // the field editor. Otherwise the first space can activate Done.
                    await Task.yield()
                    guard !Task.isCancelled, finder.focus != nil else { return }
                    active = true
                }
                .onSubmit { _ = try? finder.search() }
            }

            if finder.pageToInspect == nil, let message { status(message) }

            if finder.isSearching {
                ProgressView().controlSize(.small).accessibilityLabel("Searching")
                Button("Cancel") { finder.cancel() }
                    .accessibilityIdentifier("find.cancel")
            } else {
                ControlGroup {
                    Button {
                        _ = try? finder.search(.backward)
                    } label: {
                        Label("Find Previous", systemImage: "chevron.up")
                    }
                    .help("Find Previous (⇧⌘G)")
                    .accessibilityIdentifier("find.previous")
                    Button {
                        _ = try? finder.search()
                    } label: {
                        Label("Find Next", systemImage: "chevron.down")
                    }
                    .help("Find Next (⌘G)")
                    .accessibilityIdentifier("find.next")
                }
                .labelStyle(.iconOnly)
                .fixedSize()
                .disabled(!finder.canSearch)
            }
            Button("Done") { finder.dismiss() }
                .accessibilityIdentifier("find.done")
        }
    }

    @ViewBuilder private func status(_ message: LocalizedStringResource) -> some View {
        let text = Text(message)
            .font(.callout)
            .monospacedDigit()
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
        if finder.isProtected {
            // Keep page details out of the retained button label. Read them
            // with the status only while this Find session is authorized.
            let focus = finder.focus
            text.accessibilityHidden(true).overlay {
                PrivateStatusValue(identifier: "find.status", name: String(localized: "Find status")) {
                    [weak finder] in
                    guard let finder, let focus, finder.focus == focus,
                        let current = Self.message(for: finder.state)
                    else { return nil }
                    let value = String(localized: current)
                    if let page = finder.pageToInspect {
                        return value + " · " + String(localized: "Page \(page + 1)")
                    }
                    return value
                }
            }
            .id(focus)
        } else {
            text.accessibilityLabel("Find status")
                .accessibilityValue(Text(message))
                .accessibilityIdentifier("find.status")
        }
    }

    private var message: LocalizedStringResource? { Self.message(for: finder.state) }

    private static func message(for state: WindowFind.State) -> LocalizedStringResource? {
        switch state {
        case .ready: nil
        case .searching(let count, let total): "\(count) of \(total) pages"
        case .found(let index, let wrapped):
            wrapped ? "Wrapped to page \(index + 1)" : "Page \(index + 1)"
        case .noMatches: "No matches"
        case .incomplete(let pages, _):
            pages == 1
                ? "No matches · 1 page not fully searchable"
                : "No matches · \(pages) pages not fully searchable"
        case .noSearchableText: "No searchable text"
        case .inspectionUnavailable: "Couldn’t open Original"
        case .tooLong: "Try a shorter phrase"
        case .unavailable: "Search unavailable"
        }
    }
}
