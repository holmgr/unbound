import AppKit
import SwiftUI
import UnboundCore
import UnboundRendering
import UniformTypeIdentifiers

struct DocumentCommands: Commands {
    let privateWindows: PrivateWindows
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(ReaderWindow.self) private var reader
    @FocusedValue(WindowProtection.self) private var protection

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Private Window") { openWindow(id: "private", value: UUID()) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Open…") { reader?.choosePDF() }
                .keyboardShortcut("o")
                .disabled(reader?.canPresentFilePanel != true)
            Button("Open URL…") { reader?.enterLink() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(reader?.canEnterLink != true)
            Button("Open in Private Window…") {
                openWindow(id: "private", value: privateWindows.requests.reserve(.choosePDF))
            }
            Button("Open URL in Private Window…") {
                openWindow(id: "private", value: privateWindows.requests.reserve(.enterAddress))
            }
            Button("View Library") { reader?.showLibrary() }
                .keyboardShortcut("l", modifiers: [.command, .option])
                .disabled(reader?.canShowLibrary != true)
            Menu("Open Recent") {
                if let reader {
                    RecentMenuItems(reader: reader)
                    if reader.session.scope == .ordinary,
                        reader.localItems.count + reader.library.linkedItems.count > reader.menuRecents.count
                    {
                        Divider()
                        Button("Show All in Library", action: reader.showLibrary)
                    }
                    if !reader.menuFiles.isEmpty {
                        Divider()
                        Menu("Forget PDF") {
                            ForEach(reader.menuFiles) { item in
                                Button {
                                    reader.requestRemoval(item.id)
                                } label: {
                                    Text(verbatim: item.name + "…")
                                }
                            }
                        }
                        .disabled(reader.isOpening || reader.isRemembering)
                    }
                }
            }
            .disabled(reader?.menuRecents.isEmpty != false)
            if let protection {
                Button("Lock Now") { protection.lock() }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                    .disabled(protection.state != .unlocked)
                Button("Remove Private Library…") { privateWindows.removal.ask(protection) }
                    .disabled(!privateWindows.removal.canAsk(protection))
            }
        }
        // The native save group also supplies Close Window in a WindowGroup.
        CommandGroup(after: .saveItem) {
            let remember = reader?.rememberAction
            Button("Remember This PDF…") { remember?() }
                .keyboardShortcut("s")
                .disabled(remember == nil)
            Button("Forget This PDF…") {
                if let document = reader?.rememberedDocument { reader?.requestRemoval(document) }
            }
            .disabled(reader?.rememberedDocument == nil || reader?.isOpening == true)
            Divider()
            Button("Check for Changes") { reader?.checkForChanges() }
                .keyboardShortcut("r")
                .disabled(reader?.canCheckForChanges != true)
            Button(reader?.link.onlineUpdate == nil ? "View Update" : "Open Update Online") {
                reader?.viewUpdate()
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(reader?.canViewUpdate != true)
            Button("Previous Versions…") { reader?.showPreviousVersions() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(reader?.canShowPreviousVersions != true)
        }
    }
}

extension ReaderWindow {
    var canViewUpdate: Bool {
        guard !isOpening, !isRemembering, !needsLinkRetry, problem == nil, libraryID == nil, linkDraft == nil,
            let reading = display.reading
        else { return false }
        switch reading.origin {
        case .linked:
            return (versions.update != nil || link.onlineUpdate != nil) && !versions.isDeferring
                && !link.isChecking
                && !link.isSavingSetting
        case .local: return changes.hasOffer
        case .onlineOnly: return false
        }
    }

    func viewUpdate() {
        guard canViewUpdate else { return }
        if let online = link.onlineUpdate {
            acceptOnline(online)
        } else if let offer = versions.update {
            acceptUpdate(offer)
        } else {
            acceptChange()
        }
    }

    var canCheckForChanges: Bool {
        guard !isOpening, !needsLinkRetry, savedChange == nil, libraryID == nil, linkDraft == nil,
            let reading = display.reading
        else { return false }
        switch reading.origin {
        case .linked: return link.canCheck
        case .local: return changes.isMonitoring && !changes.isChecking
        case .onlineOnly: return false
        }
    }

    func checkForChanges() {
        guard canCheckForChanges else { return }
        if display.reading?.origin == .linked {
            link.check()
        } else {
            changes.showNotice()
            changes.check()
        }
    }

    static func fileTypes(relinking document: UUID?) -> [UTType] {
        guard document == nil, let location = UTType(filenameExtension: "webloc") else { return [.pdf] }
        return [.pdf, location]
    }

    func choosePDF() { choosePDF(relinking: nil) }

    func choosePDF(relinking document: UUID?) {
        guard let permit = try? session.permit(), canPresentFilePanel, let parent = NSApp.keyWindow,
            parent.attachedSheet == nil
        else { return }
        let panel = NSOpenPanel()
        if document != nil {
            panel.message = "Choose the same PDF in its new location to restore your saved position."
            panel.prompt = "Reconnect"
        }
        panel.allowedContentTypes = Self.fileTypes(relinking: document)
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        #if ORDINARY_FIXTURE
            if let folder = ProcessInfo.processInfo.environment["UNBOUND_ORDINARY_FOLDER"] {
                panel.directoryURL = URL(filePath: folder, directoryHint: .isDirectory)
            } else {
                panel.directoryURL = Bundle.main.resourceURL
            }
        #endif
        guard (try? session.validate(permit)) != nil else { return }
        panel.beginSheetModal(for: parent) { [weak self] result in
            guard let self, result == .OK, let url = panel.url,
                (try? self.session.validate(permit)) != nil
            else { return }
            if let document { self.relink(document, to: url) } else { self.openFile(url) }
        }
    }
}

/// A macOS open event can contain several selections. Pass only an opaque
/// identifier to the scene and consume its transient grant exactly once.
@MainActor @Observable
final class FileEvents {
    private weak var welcome: ReaderWindow?
    @ObservationIgnored private var files: [UUID: URL] = [:]
    private(set) var pending: [UUID] = []

    func attach(_ reader: ReaderWindow, request: UUID?) {
        guard reader.session.scope == .ordinary, !reader.session.isClosed else { return }
        guard let request else {
            welcome = reader
            return
        }
        if let file = files.removeValue(forKey: request) { reader.openFile(file) }
    }

    func receive(_ urls: [URL]) {
        for file in urls where file.isFileURL {
            if let reader = welcome, reader.display.reading == nil, !reader.isOpening,
                reader.linkDraft == nil, reader.libraryID == nil, reader.savedChange == nil,
                !reader.session.isClosed
            {
                welcome = nil
                reader.openFile(file)
            } else {
                let request = UUID()
                files[request] = file
                pending.append(request)
            }
        }
    }

    func present(_ create: (UUID) -> Void) {
        guard !pending.isEmpty else { return }
        let batch = pending
        pending.removeAll()
        for request in batch { create(request) }
        // Release undelivered grants even when macOS cannot create a scene.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            for request in batch { self?.files[request] = nil }
        }
    }
}

struct FileDropPrompt: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "arrow.down.doc")
                .font(.system(size: 46, weight: .light))
                .accessibilityHidden(true)
            Text("Drop a PDF or a link to a PDF")
                .font(.title2.weight(.medium))
                .accessibilityLabel("Drop a PDF or a link to a PDF")
                .accessibilityValue("Release to open the file or review the address.")
                .accessibilityIdentifier("open.drop")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(contrast == .increased ? Color.primary : Color.accentColor, lineWidth: 3)
                .padding(16)
                .accessibilityHidden(true)
        }
    }
}

struct RecentMenuItems: View {
    let reader: ReaderWindow
    var body: some View {
        ForEach(Array(reader.menuRecents.enumerated()), id: \.element.id) { index, item in
            let name = label(for: item)
            Button {
                reader.openRecent(item)
            } label: {
                switch item {
                case .file: Text(verbatim: name)
                case .link:
                    Label {
                        Text(verbatim: name)
                    } icon: {
                        Image(systemName: "link")
                    }
                }
            }
            .accessibilityLabel(Text(verbatim: name))
            .accessibilityIdentifier("recent.open.\(index)")
            .disabled(!reader.canEnterLink)
        }
    }

    private func label(for item: RecentDocument) -> String {
        switch item {
        case .file(let saved): return saved.name
        case .link(let entry):
            let name = entry.displayName.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard let host = entry.host, name != host else { return name }
            let title = name.count > 70 ? String(name.prefix(69)) + "…" : name
            return title + " — " + host
        }
    }
}
