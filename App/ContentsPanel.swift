import SwiftUI
import UnboundCore
import UnboundRendering

struct NavigationCommands: Commands {
    @FocusedValue(ReaderWindow.self) private var reader

    var body: some Commands {
        CommandMenu("Go") {
            Button("Go to Page…") { _ = try? reader?.pages.show() }
                .keyboardShortcut("l")
                .disabled(reader?.display.reading == nil || reader?.pages.isPresented == true)
        }
    }
}

struct ContentsPanel: View {
    let pages: WindowContents
    let currentPage: Int
    let go: (Int) -> Void
    let visit: (DocumentChapter) -> Void
    @FocusState private var focus: Focus?
    private enum Focus: Hashable {
        case page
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
                TextField(
                    "Go to page",
                    text: Binding(
                        get: { pages.input },
                        set: { if $0 != pages.input { try? pages.edit($0) } }
                    ), prompt: Text("\(currentPage + 1)")
                )
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .frame(width: 156)
                .focused($focus, equals: .page)
                .onSubmit(submit)
                .accessibilityIdentifier("contents.page")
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
        .defaultFocus($focus, .page, priority: .userInitiated)
        .task {
            await Task.yield()
            if !Task.isCancelled { focus = .page }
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
            focus = .page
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
                    .lineLimit(2)
                    .padding(.leading, CGFloat(min(chapter.level, 4)) * 14)
                Spacer(minLength: 4)
                Text("\(chapter.page + 1)")
                    .monospacedDigit()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focus, equals: .chapter(chapter.id))
        .accessibilityLabel(Text(verbatim: chapter.title))
        .accessibilityValue("Page \(chapter.page + 1)")
        .accessibilityIdentifier("contents.chapter.\(chapter.id)")
        .help(Text(verbatim: chapter.title))
    }
}
