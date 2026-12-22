import AppKit
import SwiftUI
import UnboundRendering
import UniformTypeIdentifiers

struct DocumentCommands: Commands {
    @FocusedValue(ReaderWindow.self) private var reader

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open…") { reader?.choosePDF() }
                .keyboardShortcut("o")
                .disabled(reader == nil || reader?.isOpening == true)
        }
    }
}

extension ReaderWindow {
    func choosePDF() {
        guard let parent = NSApp.keyWindow, parent.attachedSheet == nil, !session.isLocked,
            !session.isClosed
        else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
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
        guard let permit = try? session.permit() else { return }
        panel.beginSheetModal(for: parent) { [weak self] result in
            guard let self, result == .OK, let url = panel.url,
                (try? self.session.validate(permit)) != nil
            else { return }
            self.openFile(url)
        }
    }
}
