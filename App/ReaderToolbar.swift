import SwiftUI
import UnboundCore
import UnboundRendering

struct ReaderToolbar: ToolbarContent {
    let reader: ReaderWindow
    let reading: ReadingSnapshot
    let compact: Bool
    @Binding var showingAppearance: Bool
    let jump: @MainActor (ReadingJump) -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button(action: reader.choosePDF) { Label("Open PDF…", systemImage: "folder") }
                .accessibilityIdentifier("toolbar.open")
                .help("Open PDF (⌘O)")
        }
        ToolbarItem(placement: .navigation) {
            Button {
                _ = try? reader.pages.show()
            } label: {
                Label("Contents", systemImage: "list.bullet")
            }
            .accessibilityIdentifier("toolbar.contents")
            .help("Contents and Go to Page (⌘L)")
        }
        ToolbarItem(placement: .navigation) {
            Button {
                reader.showBookmarks()
            } label: {
                Label("Show Bookmarks", systemImage: "bookmark")
            }
            .disabled(!reader.canShowBookmarks || showingAppearance)
            .accessibilityIdentifier("toolbar.bookmarks")
            .help("Show Bookmarks (⇧⌘B)")
        }
        if !compact {
            ToolbarItem(placement: .principal) { ReaderModeControl(reading: reading, jump: jump) }
            ToolbarItem(placement: .primaryAction) {
                ReaderPageControls(reading: reading, jump: jump)
            }
        }
        if reading.origin == .local {
            if reader.changes.notice == .later {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        reader.acceptChange()
                    } label: {
                        Label("View Update", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(reader.isOpening || reader.isRemembering)
                    .help("View the updated PDF (⇧⌘R)")
                    .accessibilityIdentifier("change.deferred")
                }
            }
            ToolbarItem(placement: .primaryAction) { FileAccessButton(reader: reader) }
        }
        if !compact {
            ToolbarItem(placement: .primaryAction) {
                AppearanceButton(reader: reader, mode: reading.mode, showing: $showingAppearance)
            }
            if reading.summary.allowsCopy {
                ToolbarItem(placement: .primaryAction) { FindButton(reader: reader) }
            }
        }
    }
}

private struct ReaderModeControl: View {
    let reading: ReadingSnapshot
    let jump: @MainActor (ReadingJump) -> Void

    var body: some View {
        Picker(
            "Reading view",
            selection: Binding(
                get: { reading.mode },
                set: { mode in jump(.mode(mode)) }
            )
        ) {
            if reading.summary.allowsCopy { Text("Reader").tag(ReadingMode.reader) }
            Text("Original").tag(ReadingMode.original)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()
        .accessibilityIdentifier("toolbar.mode")
    }
}

private struct AppearanceButton: View {
    let reader: ReaderWindow
    let mode: ReadingMode
    @Binding var showing: Bool

    var body: some View {
        Button {
            showing.toggle()
        } label: {
            Label("Reading Appearance", systemImage: mode == .reader ? "textformat.size" : "sun.min")
        }
        .accessibilityIdentifier("toolbar.typography")
        .help("Reading appearance")
        .popover(isPresented: $showing) { ReadingAppearance(reader: reader) }
    }
}

private struct FindButton: View {
    let reader: ReaderWindow

    var body: some View {
        Button {
            try? reader.finder.begin()
        } label: {
            Label("Find…", systemImage: "magnifyingglass")
        }
        .accessibilityIdentifier("toolbar.find")
        .help("Find (⌘F)")
    }
}

// A long title and the private lock can crowd the entire principal group into overflow.
struct CompactReadingControls: View {
    let reader: ReaderWindow
    let reading: ReadingSnapshot
    @Binding var showingAppearance: Bool
    let jump: @MainActor (ReadingJump) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ReaderModeControl(reading: reading, jump: jump)
            Spacer(minLength: 0)
            ReaderPageControls(reading: reading, jump: jump)
            Spacer(minLength: 0)
            AppearanceButton(reader: reader, mode: reading.mode, showing: $showingAppearance)
            if reading.summary.allowsCopy { FindButton(reader: reader) }
        }
        .labelStyle(.iconOnly)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }
}
