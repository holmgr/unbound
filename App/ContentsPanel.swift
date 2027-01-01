import SwiftUI
import UnboundCore
import UnboundRendering

enum ReadingJump: Sendable {
    case history(@MainActor () async throws -> Void)
    case page(Int)
    case mode(ReadingMode)
}

private struct JumpKey: FocusedValueKey {
    typealias Value = @MainActor (ReadingJump) -> Void
}

extension FocusedValues {
    var readingJump: (@MainActor (ReadingJump) -> Void)? {
        get { self[JumpKey.self] }
        set { self[JumpKey.self] = newValue }
    }
}

struct NavigationCommands: Commands {
    @FocusedValue(ReaderWindow.self) private var reader
    @FocusedValue(\.readingJump) private var jump

    var body: some Commands {
        let current = reader?.display.reading
        let pages = PageNavigation(display: reader?.display, jump: jump)
        let unavailable = jump == nil || current == nil || reader?.pages.isPresented == true
        CommandGroup(before: .toolbar) {
            Button("Show Reader") { jump?(.mode(.reader)) }
                .keyboardShortcut("1")
                .disabled(unavailable || current?.summary.allowsCopy != true || current?.mode == .reader)
            Button("Show Original") { jump?(.mode(.original)) }
                .keyboardShortcut("2")
                .disabled(unavailable || current?.mode == .original)
            Divider()
        }
        CommandMenu("Go") {
            let back = reader?.historyAction(.back)
            let forward = reader?.historyAction(.forward)
            Button("Back") {
                if let back { jump?(.history(back)) }
            }
            .keyboardShortcut("[")
            .disabled(unavailable || back == nil)
            Button("Forward") {
                if let forward { jump?(.history(forward)) }
            }
            .keyboardShortcut("]")
            .disabled(unavailable || forward == nil)
            Divider()
            Button("Previous Page") { pages.turn(.previous) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(unavailable || pages.destination(.previous) == nil)
            Button("Next Page") { pages.turn(.next) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(unavailable || pages.destination(.next) == nil)
            Divider()
            Button("Go to Page…") { _ = try? reader?.pages.show() }
                .keyboardShortcut("l")
                .disabled(unavailable)
        }
    }
}

struct ContentsPanel: View {
    let pages: WindowContents
    let currentPage: Int
    let go: (Int) -> Void
    let visit: (DocumentChapter) -> Void
    @State private var fieldFocus = UUID()
    @FocusState private var focus: Focus?
    private enum Focus: Hashable {
        case chapter(Int)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Contents").font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Cancel") { pages.dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("contents.cancel")
            }
            HStack(spacing: 8) {
                Text("Go to page").accessibilityHidden(true)
                PageNumberField(
                    pages: pages, placeholder: String(currentPage + 1), focusRequest: fieldFocus,
                    submit: submit,
                    enterChapters: {
                        guard let entries = pages.contents?.chapters, !entries.isEmpty else { return false }
                        focus = .chapter(0)
                        return true
                    }
                )
                .frame(width: 78)
                Text("of \(pages.count)").monospacedDigit()
                Spacer()
                Button("Go", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("contents.go")
            }
            if pages.invalidPage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
                    Text("Enter a page from 1 to \(pages.count).")
                        .accessibilityIdentifier("contents.error")
                }
                .font(.callout)
            }
            Divider()
            chapters
        }
        .padding(20)
        .frame(width: 392)
        .onMoveCommand { direction in
            guard let chapters = pages.contents?.chapters, !chapters.isEmpty else { return }
            switch (focus, direction) {
            case (.chapter(0), .up):
                focus = nil
                fieldFocus = UUID()
            case (.chapter(let index), .up): focus = .chapter(index - 1)
            case (.chapter(let index), .down) where chapters.indices.contains(index + 1):
                focus = .chapter(index + 1)
            default: break
            }
        }
    }

    private func submit() {
        if case .chapter(let index) = focus, let chapters = pages.contents?.chapters,
            chapters.indices.contains(index)
        {
            choose(chapters[index])
        } else if let page = try? pages.submit() {
            go(page)
        } else {
            fieldFocus = UUID()
        }
    }

    private func choose(_ chapter: DocumentChapter) {
        guard pages.isPresented else { return }
        pages.dismiss()
        visit(chapter)
    }

    @ViewBuilder private var chapters: some View {
        if let contents = pages.contents, !contents.chapters.isEmpty {
            Text(contents.source == .outline ? "Chapters" : "Headings")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(contents.chapters) { chapter in
                            chapterButton(chapter)
                        }
                    }
                    .padding(4)
                }
                .frame(height: 182)
                .onChange(of: focus) { _, target in
                    if case .chapter(let index) = target { proxy.scrollTo(index) }
                }
            }
            if contents.truncated {
                Text("Showing a limited list. Use a page number to reach any page.")
                    .font(.callout)
            }
        } else if pages.isLoading {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: Double(pages.checked), total: Double(max(1, pages.count))) {
                    Text("Looking for headings…")
                }
                Text("\(pages.checked) of \(pages.count) pages").font(.callout).monospacedDigit()
            }
            .frame(height: 182)
        } else if pages.failed {
            HStack {
                Text("Couldn’t load the chapters. You can still go to a page.")
                Spacer()
                Button("Try Again") { _ = try? pages.show() }
            }
        } else {
            Text("No chapters available. Use a page number to move through this PDF.")
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func chapterButton(_ chapter: DocumentChapter) -> some View {
        Button {
            choose(chapter)
        } label: {
            HStack(spacing: 10) {
                Text(verbatim: chapter.title)
                    .fontWeight(chapter.level == 0 ? .medium : .regular)
                    .lineLimit(2)
                    .padding(.leading, CGFloat(min(chapter.level, 4)) * 14)
                Spacer(minLength: 4)
                Text("\(chapter.page + 1)")
                    .monospacedDigit()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background {
                if focus == .chapter(chapter.id) {
                    RoundedRectangle(cornerRadius: 5).fill(.selection.opacity(0.18))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(true, interactions: .edit)
        .focused($focus, equals: .chapter(chapter.id))
        .accessibilityLabel(Text(verbatim: chapter.title))
        .accessibilityValue("Page \(chapter.page + 1)")
        .accessibilityIdentifier("contents.chapter.\(chapter.id)")
        .documentHelp(chapter.title)
    }
}

/// Route the page field's movement command before the one-line field editor consumes it.
private struct PageNumberField: NSViewRepresentable {
    let pages: WindowContents
    let placeholder: String
    let focusRequest: UUID
    let submit: () -> Void
    let enterChapters: () -> Bool

    func makeNSView(context: Context) -> Field {
        let view = Field(frame: .zero)
        view.isBezeled = true
        view.bezelStyle = .roundedBezel
        view.usesSingleLineMode = true
        view.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        view.setAccessibilityIdentifier("contents.page")
        view.setAccessibilityLabel(String(localized: "Go to page"))
        view.setAccessibilityHelp(
            String(localized: "Enter a page number or press Down Arrow to browse headings."))
        view.delegate = view
        return view
    }

    func updateNSView(_ view: Field, context: Context) {
        view.pages = pages
        view.submit = submit
        view.enterChapters = enterChapters
        view.placeholderString = placeholder
        if view.stringValue != pages.input { view.stringValue = pages.input }
        if view.request != focusRequest {
            view.request = focusRequest
            Task { @MainActor [weak view] in
                guard let view, view.request == focusRequest, view.pages?.isPresented == true else { return }
                view.window?.makeFirstResponder(view)
            }
        }
    }

    static func dismantleNSView(_ view: Field, coordinator: ()) {
        view.pages = nil
        view.submit = nil
        view.enterChapters = nil
        view.abortEditing()
        view.stringValue = ""
    }

    final class Field: NSTextField, NSTextFieldDelegate {
        weak var pages: WindowContents?
        var request: UUID?
        var submit: (() -> Void)?
        var enterChapters: (() -> Bool)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { window.initialFirstResponder = self }
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let pages else { return }
            try? pages.edit(stringValue)
            if pages.input != stringValue { stringValue = pages.input }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.moveDown(_:)):
                return enterChapters?() == true
            case #selector(NSResponder.insertNewline(_:)):
                submit?()
                return true
            default:
                return false
            }
        }
    }
}
