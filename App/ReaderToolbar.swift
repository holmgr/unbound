import SwiftUI
import UnboundCore
import UnboundRendering

struct ReaderToolbar: ToolbarContent {
    let reader: ReaderWindow
    let reading: ReadingSnapshot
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
        ToolbarItem(placement: .principal) {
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
        ToolbarItem(placement: .primaryAction) {
            ReaderPageControls(reading: reading, jump: jump)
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
        ToolbarItem(placement: .primaryAction) {
            Button {
                showingAppearance.toggle()
            } label: {
                Label(
                    "Reading Appearance",
                    systemImage: reading.mode == .reader ? "textformat.size" : "sun.min")
            }
            .accessibilityIdentifier("toolbar.typography")
            .help("Reading appearance")
            .popover(isPresented: $showingAppearance) { ReadingAppearance(reader: reader) }
        }
        if reading.summary.allowsCopy {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    try? reader.finder.begin()
                } label: {
                    Label("Find…", systemImage: "magnifyingglass")
                }
                .accessibilityIdentifier("toolbar.find")
                .help("Find (⌘F)")
            }
        }
    }
}
