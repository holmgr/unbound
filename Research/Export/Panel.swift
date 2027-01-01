import AppKit
import UniformTypeIdentifiers

// The synthetic host reserves one file name, never a containing directory.
struct FixtureSelection {
    let reserved: URL

    func matches(_ candidate: URL) -> Bool {
        candidate.isFileURL && candidate.host() == nil && !candidate.hasDirectoryPath
            && candidate.pathExtension == "pdf" && candidate.query == nil && candidate.fragment == nil
            && candidate.absoluteString.utf8.elementsEqual(reserved.absoluteString.utf8)
    }
}

/// Compile-only adapter for an isolated, signed host. No writer is installed by the test runner.
@MainActor
final class FixturePanel: NSObject, NSOpenSavePanelDelegate {
    private let selection: FixtureSelection
    private let isCurrent: () -> Bool
    private let panel = NSSavePanel()
    private var alert: NSAlert?
    private var invalidated = false
    private var started = false

    init(selection: FixtureSelection, isCurrent: @escaping () -> Bool) {
        self.selection = selection
        self.isCurrent = isCurrent
    }

    // The host invalidates the worker's independent permit first, then dismisses both sheets.
    func invalidate() {
        invalidated = true
        if panel.isVisible { panel.cancel(nil) }
        alert?.informativeText = ""
        if let sheet = alert?.window, let parent = sheet.sheetParent {
            parent.endSheet(sheet, returnCode: .cancel)
        }
    }

    func panel(_ sender: Any, validate url: URL) throws {
        guard !invalidated, isCurrent(), selection.matches(url) else {
            throw NSError(
                domain: NSCocoaErrorDomain, code: NSFileWriteInvalidFileNameError,
                userInfo: [NSLocalizedDescriptionKey: "Choose the designated test PDF location."])
        }
    }

    func choose(in window: NSWindow, useGrant: (URL) async -> Void) async {
        guard !started, !invalidated, isCurrent() else { return }
        started = true
        panel.delegate = self
        panel.allowedContentTypes = [.pdf]
        panel.allowsOtherFileTypes = false
        panel.canCreateDirectories = false
        panel.canSelectHiddenExtension = false
        panel.isExtensionHidden = false
        panel.showsTagField = false
        panel.nameFieldStringValue = "Copy.pdf"
        panel.message = "Choose a new file in the test location. Existing files are never replaced."
        panel.prompt = "Review"
        guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return }
        // AppKit starts access implicitly. Keep this exact URL alive until the worker finishes.
        defer { url.stopAccessingSecurityScopedResource() }
        panel.orderOut(nil)
        guard !invalidated, isCurrent(), selection.matches(url), !Task.isCancelled else { return }

        let review = NSAlert()
        alert = review
        defer { alert = nil }
        review.messageText = "Export an unprotected PDF?"
        review.informativeText = """
            \(url.path(percentEncoded: false))

            This exports the displayed edition without bookmarks or reading progress. Temporary storage can contain unprotected bytes. Other apps may read or sync the copy. Locking or cancelling cannot take it back.
            """
        review.addButton(withTitle: "Cancel").keyEquivalent = "\r"
        review.addButton(withTitle: "Export PDF")
        guard await review.beginSheetModal(for: window) == .alertSecondButtonReturn,
            !invalidated, isCurrent(), !Task.isCancelled
        else { return }
        await useGrant(url)
    }
}
