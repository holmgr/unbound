import SwiftUI
import UnboundCore
import UnboundRendering
import UniformTypeIdentifiers

struct ReaderScene: View {
    @State private var reader: ReaderWindow
    @State private var showingAppearance = false
    @State private var navigation: Task<Void, Never>?
    @FocusState private var focus: Focus?
    private enum Focus { case welcome, recovery }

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
        VStack(spacing: 0) {
            if reader.isOpening {
                OpeningStatus(host: reader.openingHost, transfer: reader.transfer, cancel: reader.cancelOpen)
                Divider()
            }
            if let problem = reader.problem, reader.savedChange == nil {
                recovery(problem)
                Divider()
            }
            if reader.display.reading != nil {
                if reader.finder.focus != nil {
                    FindBar(finder: reader.finder)
                    Divider()
                }
                ReaderCanvas(
                    display: reader.display, dimOriginal: reader.dimOriginal,
                    wantsFocus: reader.finder.focus == nil && reader.problem == nil && !showingAppearance
                        && !reader.pages.isPresented && !isCovered,
                    onOriginal: { page in move { try await reader.display.go(to: page, mode: .original) } },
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
                WelcomeView(reader: reader)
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
        .sheet(
            item: Binding(
                get: { reader.removal.prompt },
                set: { if $0 == nil { reader.removal.cancel() } })
        ) { prompt in
            ForgetFile(removal: reader.removal, token: prompt.id)
        }
        .alert("Remember this PDF?", isPresented: $reader.confirmRemember) {
            Button("Cancel", role: .cancel) {}
            Button("Remember PDF") { reader.remember() }
                .keyboardShortcut(.defaultAction)
        } message: {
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
        .navigationTitle(
            reader.session.scope == .protected
                ? Text("Private Window")
                : Text(verbatim: reader.savedChange == nil ? reader.display.fileName ?? "Unbound" : "Unbound")
        )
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
            isCovered || showingAppearance ? nil : reader
        )
        .focusedSceneValue(\.readingJump, jump)
        .sheet(
            isPresented: Binding(
                get: { reader.pages.isPresented },
                set: { if !$0 { reader.pages.dismiss() } }
            )
        ) {
            if let reading = reader.display.reading {
                ContentsPanel(
                    pages: reader.pages, currentPage: reading.anchor.page,
                    go: { index in jump(.page(index)) },
                    visit: { chapter in move { try await reader.display.visit(chapter) } })
            }
        }
        .toolbar {
            if let reading = reader.display.reading, !isCovered {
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
                    pageControls(reading)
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
        .onChange(of: reader.display.reading?.revision) {
            showingAppearance = false
            reader.confirmRemember = false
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

    private func pageControls(_ reading: ReadingSnapshot) -> some View {
        let index = reading.anchor.page
        let count = reading.summary.pageCount
        return HStack(spacing: 8) {
            Button {
                jump(.page(index - 1))
            } label: {
                Label("Previous page", systemImage: "chevron.backward")
            }
            .disabled(index == 0)
            .accessibilityIdentifier("page.previous")
            .help("Previous page (⌥⌘↑)")
            Text("\(index + 1) of \(count)")
                .monospacedDigit()
                .accessibilityLabel("Current page")
                .accessibilityValue("\(index + 1) of \(count)")
                .accessibilityIdentifier("page.current")
                .fixedSize()
            Button {
                jump(.page(index + 1))
            } label: {
                Label("Next page", systemImage: "chevron.forward")
            }
            .disabled(index + 1 >= count)
            .accessibilityIdentifier("page.next")
            .help("Next page (⌥⌘↓)")
        }
        .accessibilityElement(children: .contain)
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

    private func recovery(_ problem: ReaderProblem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .imageScale(.large)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if let host = reader.reconnectHost {
                    Text(verbatim: host)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityLabel("Publisher")
                        .accessibilityValue(Text(verbatim: host))
                        .accessibilityIdentifier("open.publisher")
                }
                if reader.savedOnline != nil {
                    Text("This PDF is now online only. Open it from the beginning without saving your place.")
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("open.onlineOnly")
                } else {
                    Text(problem.message)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("open.problem")
                }
            }
            Spacer(minLength: 4)
            if let offer = reader.savedOnline {
                Button("Open Online") { reader.acceptOnline(offer) }
                    .focused($focus, equals: .recovery)
                    .accessibilityHint("Fetch a new copy. This version won’t be saved on this Mac.")
                    .accessibilityIdentifier("open.online")
            } else if let document = reader.relinkTarget {
                Button("Locate PDF…") { reader.choosePDF(relinking: document) }
                    .focused($focus, equals: .recovery)
                    .accessibilityIdentifier("open.relink")
                Button("Try Again") { reader.retry() }
                    .accessibilityIdentifier("open.retry")
            } else if reader.canRetry {
                if let storage = reader.openingStorageAction {
                    Button("Storage…", action: storage)
                        .accessibilityLabel("Download Storage…")
                        .accessibilityIdentifier("open.storage")
                }
                let reconnect = reader.reconnectHost != nil && problem == .publisher(.restricted)
                Button(reconnect ? "Reconnect" : "Try Again") { reader.retry() }
                    .accessibilityLabel(reconnect ? "Reconnect" : "Try Again")
                    .focused($focus, equals: .recovery)
                    .accessibilityIdentifier("open.retry")
            } else {
                Button("Open PDF…", action: reader.choosePDF)
                    .focused($focus, equals: .recovery)
            }
            Button {
                reader.dismissProblem()
            } label: {
                Label("Dismiss", systemImage: "xmark")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .accessibilityIdentifier("open.dismiss")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }
}

extension ReaderProblem {
    var message: LocalizedStringKey {
        switch self {
        case .missing: "The file has moved or is missing. Choose it again to continue."
        case .permission: "Access has expired. Choose the PDF again to allow reading."
        case .invalid: "This file isn’t a readable PDF. Check that the download finished."
        case .tooLarge: "This PDF exceeds the limit of 192 MiB or 20,000 pages."
        case .password: "This PDF needs a password. Open an unlocked copy to read it here."
        case .differentFile: "That file doesn’t match the saved PDF. Locate the original to keep your place."
        case .changed: "The PDF changed while opening. Try again when it has finished saving."
        case .webLocation:
            "This web location can’t be opened. Check the file or enter a public HTTPS link with Open URL."
        case .publisher(let failure): failure.message
        case .unavailable: "The PDF couldn’t be opened. Check that it’s available on this Mac."
        case .display: "This page couldn’t be displayed. Try another page or view."
        case .paste: "Paste a single public HTTPS link to a PDF, or choose Open URL."
        case .drop: "Drop one PDF or a link to a PDF. You can also use Open PDF or Open URL."
        case .previousVersion: "That version couldn’t be opened. Your current PDF is unchanged."
        case .retention: "Unbound couldn’t save or reload the file reference. You can keep reading."
        case .linkSettings: "The link change couldn’t be saved. Check available storage and try again."
        case .bookmark: "Your bookmark change couldn’t be saved. Check available storage and try again."
        case .progress: "Your position couldn’t be saved. Check available storage and try again."
        }
    }
}

extension PublisherProblem {
    var message: LocalizedStringKey {
        switch self {
        case .offline: "Can’t reach the publisher. Check your connection and try again."
        case .timeout: "The publisher took too long to respond. Try again in a moment."
        case .missing: "The PDF is missing at this address. Check the link with the publisher."
        case .authentication: "This link requires sign-in. Choose a public PDF link."
        case .untrusted: "The publisher’s secure connection couldn’t be verified. Check the address."
        case .destination: "The link leads to an unsupported address. Use a direct public HTTPS link."
        case .incomplete: "The download was interrupted. Try again to get the complete PDF."
        case .downloadLimit:
            "This download would exceed the limit. Raise it or remove other downloads, then try again."
        case .outOfSpace: "This Mac is low on space. Free up space and try again."
        case .storage: "Unbound couldn’t access the saved PDF. Check your storage and try again."
        case .changed: "The publisher has a newer version. Review the update before opening it."
        case .restricted: "Connect to the publisher to verify this PDF before reopening it."
        case .unavailable: "The publisher couldn’t provide the PDF. Check the link and try again."
        }
    }
}
