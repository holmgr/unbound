import SwiftUI
import UnboundCore
import UnboundRendering
import UniformTypeIdentifiers

struct ReaderScene: View {
    @State private var reader: ReaderWindow
    @State private var showingAppearance = false
    @State private var appearanceSheet = false
    @State private var narrowReader = false
    @State private var navigation: Task<Void, Never>?
    @FocusState private var focus: Focus?
    @Environment(\.usesWindowToolbar) private var usesWindowToolbar
    @State private var compactToolbar = true
    enum Focus { case welcome, recovery }

    let restoration: Binding<String?>?
    let windows: ReaderWindows?
    let events: FileEvents?
    let request: UUID?
    init(
        reader: ReaderWindow = ReaderWindow(session: WindowSession(scope: .ordinary), defaults: .standard),
        restoration: Binding<String?>? = nil, windows: ReaderWindows? = nil, events: FileEvents? = nil,
        request: UUID? = nil
    ) {
        _reader = State(initialValue: reader)
        self.restoration = restoration
        self.windows = windows
        self.events = events
        self.request = request
    }

    private var isCovered: Bool {
        reader.savedChange != nil || reader.libraryID != nil || reader.linkDraft != nil
            || reader.versions.previousID != nil || reader.bookmarks.id != nil
    }

    var body: some View {
        let rememberPrompt = reader.rememberPrompt
        VStack(spacing: 0) {
            if let cancel = reader.openingCancellation {
                OpeningStatus(host: reader.openingHost, transfer: reader.transfer, cancel: cancel)
                    // A retained accessibility button must not inherit the next request's Cancel action.
                    .id(reader.openingDecisionID)
                Divider()
            }
            if let problem = reader.problem, reader.savedChange == nil {
                ReaderRecoveryBar(reader: reader, problem: problem, focus: $focus)
                Divider()
            }
            if let current = reader.display.reading {
                // Keep the canvas height stable on panel entry. The parent disables and
                // hides these controls from accessibility along with the covered page.
                if narrowReader && usesWindowToolbar {
                    CompactReadingControls(
                        reader: reader, reading: current, showingAppearance: $showingAppearance, jump: jump)
                    Divider()
                }
                if reader.finder.focus != nil {
                    FindBar(finder: reader.finder)
                    Divider()
                }
                ReaderCanvas(
                    display: reader.display, dimOriginal: reader.dimOriginal,
                    wantsFocus: reader.finder.focus == nil && reader.problem == nil && !showingAppearance
                        && !reader.pages.isPresented && !isCovered && !appearanceSheet,
                    onOriginal: { page in
                        guard !isCovered, let origin = reader.display.focus else { return }
                        move { try await reader.display.inspectOriginal(on: page, from: origin) }
                    },
                    onFailure: reader.failedToRender
                )
                .overlay(alignment: .bottom) {
                    if let token = reader.bookmarks.feedback {
                        BookmarkFeedback(model: reader.bookmarks, token: token)
                    }
                }
                if let reading = reader.display.reading, reading.origin != .local {
                    LinkUpdateBar(reader: reader)
                    LinkStatusBar(reader: reader).id(reading.revision)
                } else {
                    FileUpdateBar(reader: reader)
                }
            } else {
                WelcomeView(reader: reader, visible: !isCovered)
                    .focused($focus, equals: .welcome)
            }
            SaveRecoveryBar(reader: reader)
        }
        .background(.background)
        .disabled(isCovered)
        // Apply modal visibility to one container. Setting hidden to false
        // on every child also exposes decorative images to VoiceOver.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(reader.display.reading == nil ? Text("Welcome") : Text("Document"))
        .accessibilityHidden(isCovered)
        .overlay {
            if let draft = reader.linkDraft {
                LinkPanel(reader: reader, draft: draft).id(draft.id)
            } else if let token = reader.libraryID {
                LibraryPanel(reader: reader, token: token).id(token)
            } else if let token = reader.bookmarks.id {
                BookmarksPanel(reader: reader, token: token).id(token)
            } else if let review = reader.versions.previousID {
                PreviousVersionsPanel(reader: reader, token: review).id(review)
            } else if let notice = reader.savedChange {
                if let update = reader.savedUpdate {
                    SavedLinkPanel(reader: reader, update: update, notice: notice)
                } else {
                    SavedChangePanel(reader: reader, notice: notice)
                }
            }
        }
        .background(ReaderFocus(reader: reader))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) {
            _ in
            reader.changes.checkOnReturn()
        }
        .task { await reader.checkLibrary() }
        .task(id: reader.savedAvailabilityID) { await reader.monitorSavedAvailability() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) {
            _ in
            if reader.savedAvailabilityID != nil { reader.reinspectSavedAvailability() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in
            if reader.savedAvailabilityID != nil { reader.reinspectSavedAvailability() }
        }
        .sheet(
            item: Binding(
                get: { reader.removal.prompt },
                set: reader.removal.sheetDismissal)
        ) { prompt in
            ForgetFile(removal: reader.removal, token: prompt.id)
        }
        .alert(
            "Remember this PDF?",
            isPresented: Binding(
                get: { rememberPrompt != nil && reader.rememberPrompt == rememberPrompt },
                set: { if !$0, let rememberPrompt { reader.dismissRemember(rememberPrompt) } }),
            presenting: rememberPrompt
        ) { token in
            Button("Cancel", role: .cancel) { reader.dismissRemember(token) }
            Button("Remember PDF") { reader.remember(from: token) }
                .keyboardShortcut(.defaultAction)
        } message: { _ in
            Text(
                "Save your position, reading preferences and read-only access on this Mac. The PDF stays where you opened it. If you move it, you may need to choose it again."
            )
        }
        .overlay {
            if reader.showsDropTarget && reader.canReceiveDrop {
                FileDropPrompt().allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL, .url], isTargeted: $reader.showsDropTarget) { reader.acceptFileDrop($0) }
        .navigationTitle(windowTitle)
        .onAppear {
            windows?.attach(reader)
            events?.attach(reader, request: request)
            if let value = restoration?.wrappedValue {
                if let id = UUID(uuidString: value), id == reader.session.id {
                    reader.restoreWindow(id)
                } else {
                    restoration?.wrappedValue = nil
                }
            }
        }
        .onChange(of: reader.restorationUpdate) { _, update in
            switch update {
            case .preserve: break
            case .clear: restoration?.wrappedValue = nil
            case .remember(let id): restoration?.wrappedValue = id.uuidString
            }
        }
        .focusedSceneValue(
            isCovered || showingAppearance || appearanceSheet ? nil : reader
        )
        .focusedSceneValue(\.readingJump, jump)
        .focusedSceneValue(\.appearanceSheet, $appearanceSheet)
        .sheet(isPresented: $appearanceSheet) {
            VStack(spacing: 0) {
                ReadingAppearance(reader: reader)
                Button("Done") { appearanceSheet = false }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("type.done")
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding([.horizontal, .bottom], 20)
            }
            .fixedSize()
            .onExitCommand { appearanceSheet = false }
        }
        .sheet(
            isPresented: Binding(
                get: { reader.pages.isPresented },
                set: { if !$0 { reader.pages.dismiss() } }
            )
        ) {
            if let page = reader.display.visiblePage {
                ContentsPanel(
                    pages: reader.pages, currentPage: page,
                    go: { index in jump(.page(index)) },
                    visit: { chapter in move { try await reader.display.visit(chapter) } })
            }
        }
        .toolbar(removing: replacedWindowTitle)
        .toolbar {
            if #available(macOS 26, *), replacedWindowTitle != nil {
                ToolbarItem(placement: .navigation) {
                    HStack(spacing: 6) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .frame(width: 20, height: 20)
                            .accessibilityHidden(true)
                        Text("Unbound")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarSpacer(.flexible, placement: .navigation)
            }
            if let reading = reader.display.reading, !isCovered {
                ReaderToolbar(
                    reader: reader, reading: reading, compact: narrowReader,
                    showingAppearance: $showingAppearance, jump: jump)
            } else if usesWindowToolbar, !isCovered, !reader.library.recents.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    openAction(OpenPDFControls(reader: reader).file, hint: "Open PDF (⌘O)")
                }
                ToolbarItem(placement: .primaryAction) {
                    openAction(OpenPDFControls(reader: reader).link, hint: "Open URL (⇧⌘O)")
                }
            }
        }
        .onGeometryChange(for: Bool.self) {
            $0.size.width < 620
        } action: {
            compactToolbar = $0
        }
        .onGeometryChange(for: Bool.self) {
            $0.size.width < 800
        } action: {
            if narrowReader != $0 { showingAppearance = false }
            narrowReader = $0
        }
        .onChange(of: reader.display.reading?.revision) {
            appearanceSheet = false
            showingAppearance = false
        }
        .onChange(of: reader.problem) { _, problem in
            if problem != nil { focus = .recovery } else if reader.display.reading == nil { focus = .welcome }
        }
        .environment(\.showsDocumentTooltips, reader.session.scope == .ordinary)
        .onDisappear {
            navigation?.cancel()
            // A private lock removes this view while its window remains open.
            guard reader.session.scope == .ordinary else { return }
            if let windows { windows.close(reader) } else { reader.close() }
        }
    }

    // The title stays in the Window menu. Put its visible label next to the
    // app icon, leaving only the text itself in the accessibility frame.
    private var replacedWindowTitle: ToolbarDefaultItemKind? {
        guard #available(macOS 26, *), usesWindowToolbar, reader.session.scope == .ordinary,
            reader.libraryID != nil
                || (!isCovered && reader.display.reading == nil && !reader.library.recents.isEmpty)
        else { return nil }
        return .title
    }

    @ViewBuilder private func openAction(_ action: some View, hint: LocalizedStringKey) -> some View {
        if !compactToolbar {
            action.labelStyle(.titleAndIcon)
        } else if reader.session.scope == .protected {
            // Leave room for Lock Now and the full private window title.
            action.labelStyle(.iconOnly).help(hint)
        } else {
            action.labelStyle(.titleOnly).help(hint)
        }
    }

    private var windowTitle: Text {
        if reader.session.scope == .protected { return Text("Private Window") }
        if reader.libraryID == nil, reader.savedChange == nil, let filename = reader.display.fileName {
            return Text(verbatim: filename)
        }
        return Text(verbatim: "Unbound")
    }

    private func jump(_ destination: ReadingJump) {
        guard !isCovered,
            let revision = reader.display.reading?.revision
        else { return }
        move {
            let current = try reader.session.perform(.inspect)
            guard current.revision == revision else { return }
            switch destination {
            case .page(let page):
                guard (0..<current.summary.pageCount).contains(page) else { return }
                try await reader.display.go(to: page)
            case .mode(let mode):
                try await reader.display.setMode(mode)
            }
        }
    }

    private func move(_ action: @escaping @MainActor () async throws -> Void) {
        navigation?.cancel()
        navigation = Task {
            do {
                try Task.checkCancellation()
                try await action()
            } catch is CancellationError {
            } catch ReadingError.stale {
            } catch {
                reader.failedToRender()
            }
        }
    }
}

extension View {
    /// Keep prompts inside the window and its privacy cover.
    func scrollablePrompt() -> some View {
        ViewThatFits(in: .vertical) {
            self.fixedSize(horizontal: false, vertical: true)
            ScrollView { self }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}
