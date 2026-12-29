import SwiftUI
import UnboundRendering

extension LibrarySource {
    var title: String {
        switch self {
        case .all: String(localized: "All PDFs")
        case .pinned: String(localized: "Pinned")
        case .linked: String(localized: "Linked PDFs")
        case .local: String(localized: "On This Mac")
        }
    }

    var symbol: String {
        switch self {
        case .all: "books.vertical"
        case .pinned: "pin"
        case .linked: "link"
        case .local: "desktopcomputer"
        }
    }
}

struct LibraryFilters: View {
    let reader: ReaderWindow
    let token: UUID
    let sidebar: Bool
    let focus: FocusState<LibraryPanel.Focus?>.Binding
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered: LibrarySource?

    var body: some View {
        if sidebar {
            VStack(alignment: .leading, spacing: 4) {
                button(.all)
                button(.pinned)
                Text("Sources")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(contrast == .increased ? .primary : Color.librarySecondary)
                    .padding(.leading, 10)
                    .padding(.top, 20)
                    .padding(.bottom, 6)
                    .accessibilityAddTraits(.isHeader)
                button(.linked)
                button(.local)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.top, 22)
            .frame(width: 186)
            .background(.primary.opacity(0.038))
        } else {
            HStack(spacing: 2) {
                ForEach(LibrarySource.allCases, id: \.self) { button($0) }
            }
        }
    }

    private func button(_ source: LibrarySource) -> some View {
        let selected = source == reader.library.source
        let count = reader.library.count(source)
        let shape = RoundedRectangle(cornerRadius: 8)
        return Button {
            reader.browse(.filter(source), from: token)
        } label: {
            HStack(spacing: 9) {
                if sidebar {
                    Image(systemName: source.symbol)
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 17)
                        .foregroundStyle(contrast == .increased ? .primary : Color.libraryAction)
                }
                Text(verbatim: source.title)
                    .font(.system(size: sidebar ? 13 : 12, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                    .foregroundStyle(selected && contrast != .increased ? Color.libraryAction : .primary)
                if sidebar {
                    Spacer(minLength: 0)
                    if let count {
                        Text(verbatim: String(count))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(contrast == .increased ? .primary : Color.librarySecondary)
                    }
                }
            }
            .frame(minHeight: sidebar ? 35 : 28)
            .padding(.horizontal, sidebar ? 10 : 7)
            .contentShape(shape)
            .background {
                if selected {
                    shape.fill(Color.libraryFill.opacity(0.15))
                } else if hovered == source {
                    shape.fill(.primary.opacity(0.065))
                }
            }
            .overlay {
                if focus.wrappedValue == .filter(source) {
                    shape.strokeBorder(Color.libraryAction, lineWidth: 2)
                } else if selected && contrast == .increased {
                    shape.strokeBorder(.primary)
                }
            }
        }
        .buttonStyle(.plain)
        .focusable(true, interactions: .edit)
        .focused(focus, equals: .filter(source))
        .focusEffectDisabled()
        .onKeyPress(.space) {
            reader.browse(.filter(source), from: token)
            return .handled
        }
        .onHover { inside in
            if inside { hovered = source } else if hovered == source { hovered = nil }
        }
        .accessibilityLabel(Text(verbatim: source.title))
        .accessibilityValue(countLabel(count, for: source))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("library.filter.\(source.rawValue)")
    }

    private func countLabel(_ count: Int?, for source: LibrarySource) -> Text {
        if let count { return Text(verbatim: String(count)) }
        if reader.recovery.state == .unavailable { return Text("Unavailable") }
        if reader.library.isLoading { return Text("Loading") }
        if source == .all && reader.filesUnavailable != reader.library.linksUnavailable {
            return Text("Some sources unavailable")
        }
        return Text("Unavailable")
    }
}

struct LibrarySortMenu: View {
    let reader: ReaderWindow
    let token: UUID
    let target: Target
    let moveFocus: (Bool) -> Bool

    @MainActor
    final class Target {
        fileprivate weak var button: NSPopUpButton?

        var isFocused: Bool {
            guard let button else { return false }
            return button.window?.firstResponder === button
        }

        func focus() -> Bool {
            guard let button, let window = button.window else { return false }
            return window.makeFirstResponder(button) && isFocused
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "line.3.horizontal.decrease")
                .foregroundStyle(Color.librarySecondary)
                .accessibilityHidden(true)
            SortButton(reader: reader, token: token, target: target, moveFocus: moveFocus)
                .fixedSize()
        }
        .frame(minHeight: 24)
    }
}

/// Keep AppKit's built-in accessibility actions for the pop-up menu.
private struct SortButton: NSViewRepresentable {
    let reader: ReaderWindow
    let token: UUID
    let target: LibrarySortMenu.Target
    let moveFocus: (Bool) -> Bool

    func makeNSView(context: Context) -> Button {
        let button = Button(frame: .zero, pullsDown: false)
        button.addItems(withTitles: [String(localized: "Last read"), String(localized: "Title")])
        button.setAccessibilityLabel(String(localized: "Sort PDFs"))
        button.setAccessibilityIdentifier("library.sort")
        button.cell?.setAccessibilityIdentifier("library.sort")
        button.cell?.setAccessibilityLabel(String(localized: "Sort PDFs"))
        button.target = button
        button.action = #selector(Button.chooseOrder)
        return button
    }

    func updateNSView(_ button: Button, context: Context) {
        target.button = button
        button.reader = reader
        button.token = token
        button.moveFocus = moveFocus
        button.selectItem(at: reader.library.order == .lastRead ? 0 : 1)
    }

    final class Button: NSPopUpButton {
        weak var reader: ReaderWindow?
        var token: UUID?
        var moveFocus: ((Bool) -> Bool)?
        override var acceptsFirstResponder: Bool { true }

        // AppKit can deliver Tab directly to the pop-up without calling onKeyPress.
        override func keyDown(with event: NSEvent) {
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.characters == "\t" || event.characters == "\u{19}",
                modifiers.isEmpty || modifiers == [.shift],
                let token, reader?.libraryID == token, window?.firstResponder === self,
                moveFocus?(modifiers.contains(.shift) || event.characters == "\u{19}") == true
            {
                return
            }
            super.keyDown(with: event)
        }

        @objc func chooseOrder() {
            guard let token else { return }
            reader?.browse(.sort(indexOfSelectedItem == 0 ? .lastRead : .title), from: token)
        }
    }
}
