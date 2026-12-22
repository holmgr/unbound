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
        HStack(spacing: 10) {
            if finder.isProtected {
                PrivateFindField(finder: finder)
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

            if let message {
                Text(message)
                    .font(.callout)
                    .monospacedDigit()
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Find status")
                    .accessibilityValue(Text(message))
                    .accessibilityIdentifier("find.status")
            }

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
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .defaultFocus($active, true, priority: .userInitiated)
        .onExitCommand { finder.dismiss() }
    }

    private var message: LocalizedStringKey? {
        switch finder.state {
        case .ready: nil
        case .searching(let count, let total): "\(count) of \(total) pages"
        case .found(let index, let wrapped):
            wrapped ? "Wrapped to page \(index + 1)" : "Page \(index + 1)"
        case .noMatches: "No matches"
        case .tooLong: "Try a shorter phrase"
        case .unavailable: "Search unavailable"
        }
    }
}
