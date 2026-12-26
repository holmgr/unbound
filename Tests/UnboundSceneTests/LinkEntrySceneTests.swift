import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

extension FieldEditorTests {
    @Test(.hostedScene)
    func linkEntryIsLocalUntilConfirmedAndUsesTheScopeOfTheActiveReader() async throws {
        for dark in [false, true] {
            let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let store = LibraryStore(root: folder, scope: .ordinary)
            let server = try await LocalPublisher.start([.init(200, body: ReferenceManual.pdf(.original))])
            defer { server.stop() }
            let reader = ReaderWindow(
                session: WindowSession(scope: .ordinary),
                client: LinkedLibrary(store: store, route: server.route))
            let draft = try #require(reader.enterLink())
            let host = ShieldedHost(dark: dark) { LinkPanel(reader: reader, draft: draft) }
            defer {
                reader.close()
                host.window.close()
            }
            try await host.settle { (host.window.firstResponder as? NSTextView)?.isFieldEditor == true }
            let editor = try #require(host.window.firstResponder as? NSTextView)
            let field = try #require(host.child(NSTextField.self))
            #expect(field.accessibilityIdentifier() == "link.address")
            #expect(field.accessibilityLabel() == "PDF address")
            #expect(!editor.isAutomaticTextCompletionEnabled && !editor.isAutomaticTextReplacementEnabled)
            editor.insertText("https://127.0.0.1/test", replacementRange: NSRange(location: 0, length: 0))
            try await host.settle { draft.host == nil && !draft.text.isEmpty }
            try #require(host.press("link.submit"))
            try await host.settle { host.element("link.error") != nil }
            #expect(draft.failure == .nonpublic && server.requests.isEmpty)
            let issue = try #require(host.element("link.error"))
            #expect(issue.accessibilityLabel?() == "Address error")
            let guidance: Any? = issue.accessibilityValue?()
            #expect(guidance as? String == "Use a public address outside your local network.")
            let range = NSRange(location: 0, length: editor.string.utf16.count)
            editor.insertText("https://manuals.example.com/book", replacementRange: range)
            try await host.settle { host.element("link.host") != nil && host.element("link.error") == nil }
            let publisher = try #require(host.element("link.host"))
            #expect(publisher.accessibilityLabel?() == "Publisher")
            let address: Any? = publisher.accessibilityValue?()
            #expect(address as? String == "manuals.example.com")
            let schedule = try #require(host.element("link.schedule"))
            #expect(schedule.accessibilityLabel?() == "Update schedule")
            let automatic: Any? = schedule.accessibilityValue?()
            #expect((automatic as? String)?.contains("once a day") == true)
            let toggle = try #require(host.element("link.automatic"))
            #expect(toggle.accessibilityRole?() == .checkBox)
            #expect(toggle.accessibilityPerformPress?() == true)
            try await host.settle {
                let value: Any? = host.element("link.schedule")?.accessibilityValue?()
                return draft.updates == .manualOnly && (value as? String)?.contains("manually") == true
            }
            #expect(server.requests.isEmpty)
            try #require(host.press("link.submit"))
            try await host.settle { reader.display.reading?.origin == .linked && !reader.isOpening }
            let document = try #require(reader.display.reading?.document)
            let item = try await store.item(document, permit: reader.session.permit())
            #expect(item.updates == .manualOnly && server.requests.count == 1)
            #expect(editor.string.isEmpty && field.stringValue.isEmpty && reader.linkDraft == nil)
            #expect(await reader.finishWrites())
        }
    }

    @Test(.hostedScene)
    func addressUsesOneEditableAccessibilityElementAndRestoresTheSharedEditor() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let reader = ReaderWindow(
            session: WindowSession(scope: .ordinary),
            store: LibraryStore(root: folder, scope: .ordinary))
        let draft = try #require(reader.enterLink())
        let host = ShieldedHost(dark: false) { LinkPanel(reader: reader, draft: draft) }
        defer {
            reader.close()
            host.window.close()
        }
        try await host.settle { (host.window.firstResponder as? NSTextView)?.isFieldEditor == true }
        let editor = try #require(host.window.firstResponder as? NSTextView)
        let field = try #require(host.child(LinkAddressField.Field.self))
        let cell = try #require(field.cell)
        #expect(!editor.isAccessibilityElement())
        #expect(cell.isAccessibilityElement())
        #expect(cell.accessibilityRole() == .textField)
        editor.insertText("example", replacementRange: NSRange(location: 0, length: 0))
        #expect(cell.accessibilityValue() as? String == "example")
        editor.setSelectedRange(NSRange(location: 2, length: 3))
        #expect(cell.accessibilitySelectedTextRange() == NSRange(location: 2, length: 3))
        #expect(cell.accessibilitySelectedText() == "amp")
        let other = NSTextField(frame: .init(x: 0, y: 0, width: 120, height: 24))
        host.view.addSubview(other)
        try #require(host.window.makeFirstResponder(other))
        #expect(other.currentEditor() === editor)
        #expect(editor.isAccessibilityElement())
        try #require(host.window.makeFirstResponder(field))
        #expect(!editor.isAccessibilityElement())
        reader.dismissLink(draft)
        #expect(editor.isAccessibilityElement())
        #expect(editor.string.isEmpty)
    }

    @Test(.hostedScene)
    func linkEntryErasesPrivateControlsAndRefusesLateActions() async throws {
        for lock in [false, true] {
            let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let store = LibraryStore(root: folder, scope: .protected)
            let server = try await LocalPublisher.start([.init(404)])
            defer { server.stop() }
            let session = WindowSession(scope: .protected, authenticator: SceneOwner())
            let reader = ReaderWindow(
                session: session, client: LinkedLibrary(store: store, route: server.route))
            try await session.unlock()
            let draft = try #require(reader.enterLink())
            let host = ShieldedHost(dark: lock) { LinkPanel(reader: reader, draft: draft) }
            defer {
                reader.close()
                host.window.close()
            }
            try await host.settle { (host.window.firstResponder as? NSTextView)?.isFieldEditor == true }
            let editor = try #require(host.window.firstResponder as? NSTextView)
            let field = try #require(host.child(NSTextField.self))
            let marker = UUID()
            let input = "https://manuals.example.com/book?access=\(marker)"
            editor.insertText(input, replacementRange: NSRange(location: 0, length: 0))
            try await host.settle { draft.host != nil && host.element("link.host") != nil }
            let present =
                field.stringValue.contains(marker.uuidString) && editor.string.contains(marker.uuidString)
            #expect(present)
            let held = try #require(host.element("link.submit"))
            if lock { session.lock() } else { try #require(host.press("link.cancel")) }
            #expect(draft.text.isEmpty && draft.host == nil && reader.linkDraft == nil)
            #expect(editor.string.isEmpty && field.stringValue.isEmpty && editor.undoManager?.canUndo != true)
            try await host.settle { !host.exposes(marker) }
            if lock { try await session.unlock() }
            let new = try #require(reader.enterLink("https://manuals.example.com/second"))
            _ = held.accessibilityPerformPress?()
            #expect(reader.linkDraft === new && !reader.isOpening && server.requests.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: folder.path))
        }
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneWelcomesBothFilesAndAddressesAtMinimumSize() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: .ordinary)
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, store: store)
        defer { scene.close() }
        try await scene.settle { scene.element("welcome.link") != nil }
        let active = try #require(scene.element("welcome.link"))
        let primary = try #require(scene.element("welcome.open"))
        #expect(active.accessibilityLabel?() == "Open URL…")
        #expect(primary.accessibilityLabel?() == "Open PDF…")
        let secondaryFrame = try #require(active.accessibilityFrame?())
        let primaryFrame = try #require(primary.accessibilityFrame?())
        let available = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
        #expect(available.contains(secondaryFrame) && available.contains(primaryFrame))
        #expect(!primaryFrame.intersects(secondaryFrame))
        #expect(abs(primaryFrame.midY - secondaryFrame.midY) <= 1)
        try scene.snapshot("welcome-link")
        #expect(active.accessibilityPerformPress?() == true)
        let draft = try #require(scene.reader.linkDraft)
        #expect(draft.text.isEmpty && scene.reader.display.reading == nil)
        try await scene.settle {
            scene.element("link.address") != nil && scene.element("welcome.open") == nil
        }
        let panel = try #require(scene.element("link.panel"))
        #expect(panel.accessibilityLabel?() == "Open URL")
        #expect(panel.accessibilityRole?() == .group)
        // The system audit reported all four explanatory runs before any URL was entered.
        let empty = try scene.snapshot("link-empty")
        // A Retina preview alone can mask weak strokes on a standard-density display.
        let size = scene.view.bounds.size
        let standard = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        scene.view.cacheDisplay(in: scene.view.bounds, to: standard)
        for id in ["link.instructions", "link.publisherHint", "link.schedule", "link.storageHint"] {
            let label = try #require(scene.element(id))
            let frame = try #require(label.accessibilityFrame?())
            #expect(available.contains(frame))
            try scene.checkInk(in: frame, against: empty, excludingLeading: 0, trailing: 0)
            try scene.checkInk(in: frame, against: standard, excludingLeading: 0, trailing: 0)
        }
        try draft.edit("https://manuals.example.com/book")
        try await scene.settle { scene.element("link.host") != nil }
        try scene.snapshot("link-panel")
        let cancel = try #require(scene.element("link.cancel"))
        #expect(cancel.accessibilityPerformPress?() == true)
        try await scene.settle { scene.element("link.panel") == nil && scene.element("welcome.open") != nil }
        #expect(scene.reader.linkDraft == nil && draft.text.isEmpty)
    }
}
