import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

extension FieldEditorTests {
    @Test(.hostedScene)
    func linkEntryKeepsFocusAndPreviewsTheCorrectedAddress() async throws {
        let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root, scope: .ordinary)
        for dark in [false, true] {
            let scene = OrdinaryScene(dark: dark, store: store)
            defer { scene.close() }
            let draft = try #require(scene.reader.enterLink())
            try await scene.settle { scene.child(LinkAddressField.Field.self)?.currentEditor() != nil }
            let field = try #require(scene.child(LinkAddressField.Field.self))
            let editor = try #require(field.currentEditor() as? NSTextView)
            try #require(scene.window.firstResponder === editor)

            let insecure = "http://manuals.example.com/book"
            editor.insertText(insecure, replacementRange: editor.selectedRange())
            let enteredHTTP = editor.string == insecure && draft.text == insecure
            try #require(enteredHTTP)
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            try await scene.settle { draft.failure == .httpsRequired && scene.element("link.error") != nil }
            try #require(field.currentEditor() === editor && scene.window.firstResponder === editor)

            let secure = "https://manuals.example.com/book"
            editor.selectAll(nil)
            editor.insertText(secure, replacementRange: editor.selectedRange())
            let enteredHTTPS = editor.string == secure && draft.text == secure
            try #require(enteredHTTPS)
            try await scene.settle { scene.element("link.host") != nil && scene.element("link.error") == nil }
            #expect(draft.host == "manuals.example.com")
        }
    }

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
    func linkEntryScrollsLongOptionsWithoutHidingTheEditorOrActions() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let reader = ReaderWindow(
            session: WindowSession(scope: .ordinary),
            store: LibraryStore(root: folder, scope: .ordinary))
        let draft = try #require(reader.enterLink("https://manuals.example.com/book"))
        // Simulate less room for the disclosure, as with longer translations.
        let host = ShieldedHost(dark: false) { LinkPanel(reader: reader, draft: draft).frame(height: 250) }
        defer {
            reader.close()
            host.window.close()
        }
        try await host.settle { (host.window.firstResponder as? NSTextView)?.isFieldEditor == true }
        let scroll = try #require(host.child(NSScrollView.self))
        let document = try #require(scroll.documentView)
        #expect(scroll.documentVisibleRect.height < document.bounds.height)
        let panel = host.available.insetBy(dx: 0, dy: (host.available.height - 250) / 2)
        for id in ["link.address", "link.cancel", "link.submit"] {
            let frame = try #require(host.element(id)?.accessibilityFrame?())
            #expect(!frame.isEmpty && panel.contains(frame))
        }
        #expect(reader.linkDraft === draft && !draft.text.isEmpty)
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
        try scene.checkTextContrast("welcome-link", labels: ["welcome.subtitle"])
        #expect(active.accessibilityPerformPress?() == true)
        let draft = try #require(scene.reader.linkDraft)
        #expect(draft.text.isEmpty && scene.reader.display.reading == nil)
        try await scene.settle {
            scene.element("link.address") != nil && scene.element("welcome.open") == nil
        }
        let panel = try #require(scene.element("link.panel"))
        #expect(panel.accessibilityLabel?() == "Open URL")
        #expect(panel.accessibilityRole?() == .group)
        try scene.checkEmptyLinkPanel("link-empty")
        try draft.edit("https://manuals.example.com/book")
        try await scene.settle { scene.element("link.host") != nil }
        try scene.snapshot("link-panel")
        let cancel = try #require(scene.element("link.cancel"))
        #expect(cancel.accessibilityPerformPress?() == true)
        try await scene.settle { scene.element("link.panel") == nil && scene.element("welcome.open") != nil }
        #expect(scene.reader.linkDraft == nil && draft.text.isEmpty)
    }
}

@Test(.hostedScene) @MainActor
func emptyLinkPanelKeepsLegibleHintsWithIncreasedContrast() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: .ordinary)
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, store: store, increased: true)
        defer { scene.close() }
        _ = try #require(scene.reader.enterLink())
        try await scene.settle { scene.element("link.storageHint") != nil }
        try scene.checkEmptyLinkPanel("link-increased")
    }
}

extension OrdinaryScene {
    fileprivate func checkEmptyLinkPanel(_ name: String) throws {
        try checkTextContrast(
            name, labels: ["link.instructions", "link.publisherHint", "link.schedule", "link.storageHint"])
    }

    func checkTextContrast(_ name: String, labels: [String], minimum: CGFloat = 4.5) throws {
        let native = try snapshot(name)
        // Draw directly into a 1× bitmap. Scaling down an existing Retina image changes the ink.
        let size = view.bounds.size
        let standard = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB))
        view.cacheDisplay(in: view.bounds, to: standard)
        let available = window.convertToScreen(view.convert(view.bounds, to: nil))
        var readings = [String]()
        for id in labels {
            let label = try #require(element(id))
            let frame = try #require(label.accessibilityFrame?())
            #expect(available.contains(frame))
            var local = view.convert(window.convertFromScreen(frame), from: nil)
            if !view.isFlipped { local.origin.y = size.height - local.maxY }
            for bitmap in [standard, native] {
                try checkInk(in: frame, against: bitmap, excludingLeading: 0, trailing: 0, minimum: minimum)
                let scale = CGFloat(bitmap.pixelsWide) / size.width
                let pixels = local.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
                let crop = try #require(bitmap.cgImage?.cropping(to: pixels))
                let ratio = try NSBitmapImageRep(cgImage: crop).textContrast()
                #expect(ratio >= minimum)
                readings.append("\(id) \(scale)x \(ratio)")
            }
        }
        if let directory = previewDirectory {
            let file = directory.appending(component: name + (dark ? "-dark.txt" : "-light.txt"))
            try readings.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        }
    }
}
