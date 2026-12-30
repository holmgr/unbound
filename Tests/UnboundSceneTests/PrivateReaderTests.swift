import AppKit
import PDFKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

@MainActor private final class PrivateProfile {
    let app = NotificationCenter()
    let clock = FixtureWindowClock()
    let owner = SceneOwner()
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let marker = UUID()
    var manual: URL { directory.appending(component: marker.uuidString + ".pdf") }
    var store: LibraryStore {
        LibraryStore(root: directory.appending(component: "library"), scope: .protected)
    }
    var saved: String?
    var restoration: Binding<String?> { Binding(get: { self.saved }, set: { self.saved = $0 }) }
    lazy var windows = PrivateWindows(
        application: app, workspace: NotificationCenter(), distributed: NotificationCenter())

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try ReferenceManual.pdf(.original, sentinel: marker).write(to: manual)
    }

    func create(dark: Bool, toolbar: Bool = false) throws -> (PrivateReading, ShieldedHost) {
        let session = WindowSession(
            scope: .protected, id: saved.flatMap(UUID.init(uuidString:)) ?? UUID(),
            authenticator: owner)
        let surface = PrivateWindowSurface()
        let candidate = WindowProtection(
            session: session, clock: clock, visible: { true }, cover: surface.cover)
        let protection = try #require(candidate)
        let reading = PrivateReading(protection: protection, surface: surface, store: store)
        let host = ShieldedHost(dark: dark) {
            PrivateReader(reading: reading, windows: windows, restoration: restoration)
                .environment(\.usesWindowToolbar, toolbar)
        }
        return (reading, host)
    }
}

extension ShieldedHost {
    func child<T: NSView>(_ type: T.Type, in parent: NSView? = nil) -> T? {
        let root = parent ?? view
        if let match = root as? T { return match }
        for subview in root.subviews {
            if let match = child(type, in: subview) { return match }
        }
        return nil
    }

    func exposes(_ marker: UUID) -> Bool {
        let text = marker.uuidString
        if window.title.contains(text) || window.representedURL != nil { return true }
        for node in elements() + elements(windowRoot: true) {
            let value: Any? = node.accessibilityValue?()
            let fields: [String?] = [
                value as? String, node.accessibilityLabel?(), node.accessibilityHelp?(),
                node.accessibilityTitle?(), node.accessibilityIdentifier?(),
            ]
            if fields.contains(where: { $0?.contains(text) == true }) { return true }
        }
        return false
    }
}

@Test(.hostedScene) @MainActor
func privateReaderDoesNotRebuildAnExpiredSceneWhenAConfirmationCloses() async throws {
    let profile = try PrivateProfile()
    defer { try? FileManager.default.removeItem(at: profile.directory) }
    let (book, host) = try profile.create(dark: false)
    defer {
        book.reader.close()
        host.window.close()
    }
    let panel = profile.windows.removal
    try await host.settle { host.element("private.unlock") != nil }
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("welcome.open") != nil }
    profile.clock.advance(.seconds(299), deliver: false)
    panel.ask(book.protection)
    try await host.settle { host.element("private.remove.cancel") != nil }
    panel.dismiss(book.protection)
    try await host.settle { host.element("welcome.open") != nil }

    panel.ask(book.protection)
    try await host.settle { host.element("private.remove.cancel") != nil }
    profile.clock.advance(.seconds(1), deliver: false)
    panel.dismiss(book.protection)
    try await host.settle { host.element("private.remove.cancel") == nil }
    // A view update must withhold the scene without invoking a command
    // that changes the observed lock state during SwiftUI evaluation.
    #expect(host.element("welcome.open") == nil)
    #expect(book.protection.state == .unlocked)
    profile.app.post(name: NSApplication.willUpdateNotification, object: NSApp)
    try await host.settle { host.element("private.unlock") != nil && !host.view.isHidden }
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("welcome.open") != nil }
    #expect(profile.owner.prompts == 2)
}

@Test(.hostedScene) @MainActor
func privateReaderAppUpdateClearsNativeContentAndRestoresOnlyAfterUnlock() async throws {
    let profile = try PrivateProfile()
    defer { try? FileManager.default.removeItem(at: profile.directory) }
    let (book, host) = try profile.create(dark: true, toolbar: true)
    let reader = book.reader
    defer {
        reader.close()
        host.window.close()
    }
    try await host.settle { host.element("private.unlock") != nil }
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("welcome.open") != nil }
    await reader.openFile(profile.manual).value
    try await host.settle { host.child(NativeReader.self)?.selectionStart != nil }
    let text = try #require(host.child(NSTextView.self))
    try reader.finder.begin()
    try await host.settle { (host.window.firstResponder as? NSTextView)?.isFieldEditor == true }
    let editor = try #require(host.window.firstResponder as? NSTextView)
    let field = try #require(editor.delegate as? NSTextField)
    editor.insertText(profile.marker.uuidString, replacementRange: NSRange(location: 0, length: 0))
    try await host.settle { reader.finder.query == profile.marker.uuidString }
    try await reader.finder.search().value
    try await host.settle { text.selectedRange().length > 0 }

    profile.clock.advance(.seconds(299), deliver: false)
    profile.app.post(name: NSApplication.willUpdateNotification, object: NSApp)
    try #require(!host.view.isHidden && host.exposes(profile.marker))
    try #require(!text.string.isEmpty && !editor.string.isEmpty && !field.stringValue.isEmpty)
    profile.clock.advance(.seconds(1), deliver: false)
    profile.app.post(name: NSApplication.willUpdateNotification, object: NSApp)
    #expect(text.string.isEmpty && text.selectedRange().length == 0)
    #expect(field.stringValue.isEmpty && editor.string.isEmpty && editor.undoManager?.canUndo != true)
    try #require(host.view.isHidden && reader.session.isLocked)
    try await host.settle { host.element("private.unlock") != nil && !host.view.isHidden }
    #expect(!host.exposes(profile.marker))
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("welcome.open") != nil }
    await reader.openFile(profile.manual).value
    try await reader.display.go(to: 2, mode: .original)
    await reader.remember()?.value
    try await host.settle {
        profile.saved == reader.session.id.uuidString && host.child(OriginalReader.self)?.pageIndex == 2
    }
    let pdf = try #require(host.child(PDFView.self))
    profile.clock.advance(.seconds(299), deliver: false)
    profile.app.post(name: NSApplication.willUpdateNotification, object: NSApp)
    try #require(!pdf.isHiddenOrHasHiddenAncestor && pdf.document != nil)
    profile.clock.advance(.seconds(1), deliver: false)
    profile.app.post(name: NSApplication.willUpdateNotification, object: NSApp)
    #expect(host.view.isHidden && pdf.isHidden && pdf.document == nil && pdf.currentSelection == nil)
    try await host.settle { host.element("private.unlock") != nil && !host.view.isHidden }
    #expect(!host.exposes(profile.marker) && profile.saved == reader.session.id.uuidString)
    try #require(host.press("private.unlock"))
    try await host.settle { host.child(OriginalReader.self)?.pageIndex == 2 }
    #expect(profile.owner.prompts == 3)
}

@Test(.hostedScene) @MainActor
func privateReaderReopensOnlyAfterFreshAuthenticationAndRestoresAnOpaqueWindow() async throws {
    let profile = try PrivateProfile()
    defer { try? FileManager.default.removeItem(at: profile.directory) }
    let (book, host) = try profile.create(dark: true)
    defer {
        book.reader.close()
        host.window.close()
    }
    let reader = book.reader
    try await host.settle { host.element("private.unlock") != nil }
    #expect(host.window.accessibilityChildren()?.isEmpty == false)
    #expect(host.elements(windowRoot: true).contains { $0.accessibilityIdentifier?() == "private.unlock" })
    #expect(host.window.accessibilityChildrenInNavigationOrder()?.isEmpty == false)
    try #require(book.surface.window === host.window)
    #expect(profile.owner.prompts == 0 && !host.exposes(profile.marker))
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("welcome.open") != nil }
    await reader.openFile(profile.manual).value
    try await host.settle { host.child(NativeReader.self)?.selectionStart != nil }
    #expect(reader.display.fileName == nil && host.window.representedURL == nil)
    #expect(profile.saved == nil && !host.window.title.contains(profile.marker.uuidString))
    try await reader.display.go(to: 2, mode: .original)
    await reader.remember()?.value
    try await host.settle { profile.saved == reader.session.id.uuidString }
    try await host.settle { host.child(OriginalReader.self)?.pageIndex == 2 }
    let captured = try reader.session.permit()
    profile.app.post(name: NSApplication.willResignActiveNotification, object: nil)
    #expect(reader.session.isLocked && !reader.session.isClosed)
    #expect(host.view.isHidden && reader.display.reading == nil && reader.localItems.isEmpty)
    #expect(!host.exposes(profile.marker))
    #expect(throws: ReadingError.stale) { try captured.check() }
    try await host.settle { !host.view.isHidden && host.element("private.unlock") != nil }
    #expect(host.child(OriginalReader.self) == nil && !host.exposes(profile.marker))
    #expect(profile.saved == reader.session.id.uuidString)
    #expect(host.window.accessibilityChildren()?.isEmpty == false)
    #expect(host.elements(windowRoot: true).contains { $0.accessibilityIdentifier?() == "private.unlock" })
    try #require(host.press("private.unlock"))
    try await host.settle { host.child(OriginalReader.self)?.pageIndex == 2 }
    #expect(profile.owner.prompts == 2)
    book.protection.lock()
    try await host.settle { host.element("private.unlock") != nil }
    profile.app.post(name: NSWindow.willCloseNotification, object: host.window)
    #expect(reader.session.isClosed)
    let (fresh, light) = try profile.create(dark: false)
    defer {
        fresh.reader.close()
        light.window.close()
    }
    try await light.settle { light.element("private.unlock") != nil }
    #expect(fresh.reader.session.isLocked && profile.owner.prompts == 2)
    #expect(!light.exposes(profile.marker) && fresh.reader.localItems.isEmpty)
    try #require(light.press("private.unlock"))
    try await light.settle { light.child(OriginalReader.self)?.pageIndex == 2 }
    #expect(fresh.reader.display.reading?.anchor.page == 2 && profile.owner.prompts == 3)
    #expect(fresh.reader.session.id == reader.session.id)
}

@Test(.hostedScene) @MainActor
func privateReaderClearsUnrememberedTextSearchAndRecentNamesOnLock() async throws {
    let profile = try PrivateProfile()
    defer { try? FileManager.default.removeItem(at: profile.directory) }
    let (book, host) = try profile.create(dark: false)
    defer {
        book.reader.close()
        host.window.close()
    }
    let reader = book.reader
    try await host.settle { host.element("private.unlock") != nil }
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("welcome.open") != nil }
    await reader.openFile(profile.manual).value
    try await host.settle { host.child(NativeReader.self)?.selectionStart != nil }
    let text = try #require(host.child(NSTextView.self))
    let positiveControl = text.string.contains(profile.marker.uuidString)
    #expect(positiveControl)
    try reader.finder.begin()
    try reader.finder.edit(profile.marker.uuidString)
    try await reader.finder.search().value
    try await host.settle { host.child(NSTextField.self) != nil }
    let field = try #require(host.child(NSTextField.self))
    #expect(field.accessibilityIdentifier() == "find.query")
    #expect(field.stringValue == profile.marker.uuidString)
    #expect(field.accessibilityLabel() == "Find in document")
    #expect((field.cell as AnyObject).accessibilityIdentifier?() == "find.query")
    #expect(host.element("find.query") != nil)
    #expect(host.element("find.status") != nil)
    #expect(host.exposes(profile.marker))
    book.protection.lock()
    #expect(reader.finder.query.isEmpty && reader.display.reading == nil)
    #expect(field.stringValue.isEmpty)
    #expect(text.string.isEmpty && text.selectedRange().length == 0)
    try await host.settle { host.element("private.unlock") != nil && !host.view.isHidden }
    #expect(!host.exposes(profile.marker) && host.child(NativeReader.self) == nil)
    #expect(profile.saved == nil)
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("welcome.open") != nil }
    #expect(reader.display.reading == nil && profile.saved == nil)
    await reader.openFile(profile.manual).value
    await reader.remember()?.value
    try await host.settle { profile.saved != nil }
    // A separate fresh window can show recent names only after authenticating.
    profile.saved = nil
    let (next, recent) = try profile.create(dark: true)
    defer {
        next.reader.close()
        recent.window.close()
    }
    try await recent.settle { recent.element("private.unlock") != nil }
    #expect(!recent.exposes(profile.marker))
    try #require(recent.press("private.unlock"))
    try await recent.settle { recent.element("resume.file.0") != nil }
    let row = try #require(recent.element("resume.file.0"))
    #expect(row.accessibilityLabel?()?.contains(profile.marker.uuidString) == true)
    #expect(row.accessibilityHelp?()?.contains(profile.marker.uuidString) != true)
    #expect(recent.exposes(profile.marker))
    next.protection.lock()
    #expect(next.reader.localItems.isEmpty && !reader.session.isLocked)
    #expect(!recent.elements(windowRoot: true).contains { $0.accessibilityIdentifier?() == "resume.file.0" })
    try await recent.settle { recent.element("private.unlock") != nil }
    #expect(!recent.exposes(profile.marker))
}

@Test(.hostedScene) @MainActor
func privateReaderSurvivesTenSimulatedDeactivationsWithTwoCancelledPrompts() async throws {
    let profile = try PrivateProfile()
    defer { try? FileManager.default.removeItem(at: profile.directory) }
    let (book, host) = try profile.create(dark: true)
    let reader = book.reader
    let ordinary = WindowSession(scope: .ordinary)
    defer {
        reader.close()
        host.window.close()
        ordinary.close()
    }
    let publicReading = try await ordinary.open(OpenPDF(data: ReferenceManual.pdf(.inserted)))
    try await host.settle { host.element("private.unlock") != nil }
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("welcome.open") != nil }
    await reader.openFile(profile.manual).value
    let hit = try #require(try await reader.session.find("Compare the two readings"))
    try await reader.display.visit(hit)
    let position = hit.position
    try await host.settle { host.child(NativeReader.self)?.selectionStart == position }
    await reader.remember()?.value
    try await host.settle { profile.saved == reader.session.id.uuidString }
    for cycle in 1...10 {
        let mode: ReadingMode = cycle.isMultiple(of: 2) ? .original : .reader
        try await reader.display.setMode(mode)
        var style = try reader.session.perform(.inspect).style
        style.pointSize = cycle.isMultiple(of: 3) ? 21 : 18
        try reader.setStyle(style)
        try await host.settle { !reader.display.isExpanding }
        try #require(await reader.finishWrites())
        #expect(reader.display.reading?.anchor == position)
        let grant = try reader.session.permit()
        profile.app.post(name: NSApplication.willResignActiveNotification, object: nil)
        #expect(host.view.isHidden && reader.session.isLocked)
        #expect(throws: ReadingError.stale) { try grant.check() }
        #expect(throws: ReadingError.locked) { _ = try reader.session.perform(.copy) }
        try await host.settle { !host.view.isHidden && host.element("private.unlock") != nil }
        #expect(!host.exposes(profile.marker) && reader.localItems.isEmpty)
        #expect(try ordinary.perform(.read).revision == publicReading.revision)
        profile.app.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        if cycle == 4 || cycle == 8 {
            profile.owner.cancelled = true
            try #require(host.press("private.unlock"))
            try await host.settle {
                book.protection.state == .locked(.cancelled) && host.element("private.issue") != nil
            }
            #expect(reader.display.reading == nil && !host.exposes(profile.marker))
            profile.owner.cancelled = false
        }
        try #require(host.press("private.unlock"))
        try await host.settle {
            guard !reader.isOpening, !reader.display.isExpanding, reader.display.reading != nil else {
                return false
            }
            return mode == .original
                ? host.child(OriginalReader.self)?.pageIndex == position.page
                : host.child(NativeReader.self)?.selectionStart == position
        }
        let restored = try reader.session.perform(.inspect)
        #expect(restored.anchor == position)
        #expect(restored.mode == mode)
        #expect(restored.style == style)
        #expect(reader.recovery.state == .clear)
    }
    #expect(profile.owner.prompts == 13)
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func privateLibraryManagesAnUnavailableFifthFileInsideTheWindowOnly(forget: Bool) async throws {
    let profile = try PrivateProfile()
    defer { try? FileManager.default.removeItem(at: profile.directory) }
    let store = profile.store
    let setup = ReaderWindow(
        session: WindowSession(scope: .protected, authenticator: profile.owner), store: store)
    try await setup.session.unlock()
    await setup.openFile(profile.manual).value
    try await setup.display.go(to: 1)
    await setup.remember()?.value
    let oldest = try #require(setup.rememberedDocument)
    let bytes = try Data(contentsOf: profile.manual)
    for index in 1...4 {
        let file = profile.directory.appending(component: "Record \(index).pdf")
        try ReferenceManual.pdf(.inserted).write(to: file)
        await setup.openFile(file).value
        await setup.remember()?.value
    }
    let retained = Set(setup.localItems.prefix(4).map(\.id))
    try #require(retained.count == 4 && !retained.contains(oldest))
    setup.close()
    try FileManager.default.removeItem(at: profile.manual)
    let (book, host) = try profile.create(dark: true)
    let reader = book.reader
    defer {
        reader.close()
        host.window.close()
    }
    try await host.settle { host.element("private.unlock") != nil }
    try #require(host.press("private.unlock"))
    try await host.settle { reader.localItems.count == 5 && host.element("resume.file.3") != nil }
    #expect(reader.menuFiles.isEmpty && host.element("resume.file.4") == nil)
    try #require(host.press("resume.all"))
    try await host.settle { host.element("library.done") != nil }
    try await host.settle { host.element("library.open.4") != nil }
    #expect(host.exposes(profile.marker) && reader.menuFiles.isEmpty)
    let file = try #require(host.element("library.open.4"))
    #expect(file.accessibilityLabel?()?.contains(profile.marker.uuidString) == true)
    #expect(file.accessibilityHelp?()?.contains(profile.marker.uuidString) != true)
    let oldButton = try #require(host.element("library.forget.4"))
    book.protection.lock()
    #expect(reader.localItems.isEmpty && host.view.isHidden)
    try await host.settle { host.element("private.unlock") != nil && !host.view.isHidden }
    #expect(!host.exposes(profile.marker) && host.element("library.open.4") == nil)
    try #require(host.press("private.unlock"))
    try await host.settle { reader.localItems.count == 5 && host.element("resume.all") != nil }
    #expect(host.element("library.open.4") == nil)
    try #require(host.press("resume.all"))
    try await host.settle { host.element("library.open.4") != nil }
    _ = oldButton.accessibilityPerformPress?()
    #expect(reader.removal.prompt == nil)
    if forget {
        try #require(host.press("library.forget.4"))
        try await host.settle { reader.removal.prompt?.document == oldest && reader.removal.state == .ready }
        let token = try #require(reader.removal.prompt?.id)
        await reader.removal.confirm(token)?.value
        try await host.settle { reader.localItems.count == 4 && host.element("library.open.4") == nil }
        #expect(Set(reader.localItems.map(\.id)) == retained)
        #expect(try await store.localItems(permit: reader.session.permit()).count == 4)
    } else {
        try #require(host.press("library.open.4"))
        try await host.settle { reader.relinkTarget == oldest && host.element("open.relink") != nil }
        let moved = profile.directory.appending(component: "Located.pdf")
        try bytes.write(to: moved)
        await reader.relink(oldest, to: moved)?.value
        #expect(reader.display.reading?.document == oldest && reader.display.reading?.anchor.page == 1)
        #expect(Set(reader.localItems.map(\.id)) == retained.union([oldest]))
    }
    #expect(reader.menuFiles.isEmpty)
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func privateLinkedLibraryClearsSavedTitlesAndSuppressesHelpAtUnlockAndLock(toolbar: Bool) async throws {
    let profile = try PrivateProfile()
    defer { try? FileManager.default.removeItem(at: profile.directory) }
    let seed = WindowSession(scope: .protected, authenticator: profile.owner)
    defer { seed.close() }
    try await seed.unlock()
    let server = try await LocalPublisher.start([
        .init(200, body: ReferenceManual.pdf(.original, sentinel: profile.marker))
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: profile.store, route: server.route)
    let secret = UUID()
    let source = try PublisherURL("https://manuals.example.com/current?v=" + secret.uuidString)
    _ = try await seed.openLink(source, using: client, updates: .manualOnly)
    seed.close()
    let (book, host) = try profile.create(dark: true, toolbar: toolbar)
    func checkToolbar(_ first: String, _ second: String, at location: SourceLocation = #_sourceLocation)
        async throws
    {
        guard toolbar else { return }
        host.window.setContentSize(NSSize(width: 480, height: 420))
        try await host.settle(at: location) {
            guard let bar = host.window.toolbar, bar.isVisible, host.view.bounds.width == 480 else {
                return false
            }
            return bar.items.count == bar.visibleItems?.count
        }
        let controls = host.elements(windowRoot: true)
        for id in ["private.lock", first, second] {
            let item = try #require(controls.first { $0.accessibilityIdentifier?() == id })
            let frame = try #require(item.accessibilityFrame?())
            #expect(!frame.isEmpty && host.window.frame.contains(frame), sourceLocation: location)
            #expect(item.isAccessibilityEnabled?() == true, sourceLocation: location)
        }
    }
    defer {
        book.reader.close()
        host.window.close()
    }
    try await host.settle { host.element("private.unlock") != nil }
    #expect(!host.exposes(profile.marker) && !host.exposes(secret))
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("resume.link.0") != nil }
    #expect(host.exposes(profile.marker) && !host.exposes(secret))
    #expect(host.element("resume.link.0")?.accessibilityHelp?() == nil)
    try await checkToolbar("welcome.open", "welcome.link")
    try #require(host.press("resume.all"))
    try await host.settle { host.element("library.link.0") != nil }
    #expect(host.exposes(profile.marker) && !host.exposes(secret))
    #expect(host.element("library.link.0")?.accessibilityHelp?() == nil)
    try await checkToolbar("library.storage", "library.done")
    profile.app.post(name: NSApplication.willResignActiveNotification, object: nil)
    #expect(book.reader.library.recents.isEmpty && book.reader.libraryID == nil)
    try await host.settle { host.element("private.unlock") != nil }
    #expect(!host.exposes(profile.marker) && !host.exposes(secret))
    #expect(host.element("library.link.0") == nil && host.element("resume.link.0") == nil)
    #expect(server.requests.count == 1)
}

@Test(.hostedScene) @MainActor
func privateLinkManagementCoversTheConfirmationAndRefusesRetainedActionsAfterLock() async throws {
    let profile = try PrivateProfile()
    defer { try? FileManager.default.removeItem(at: profile.directory) }
    let seed = WindowSession(scope: .protected, authenticator: profile.owner)
    defer { seed.close() }
    try await seed.unlock()
    let server = try await LocalPublisher.start([
        .init(200, body: ReferenceManual.pdf(.original, sentinel: profile.marker))
    ])
    defer { server.stop() }
    let secret = UUID()
    let source = try PublisherURL("https://manuals.example.com/current?v=" + secret.uuidString)
    _ = try await seed.openLink(
        source, using: LinkedLibrary(store: profile.store, route: server.route), updates: .manualOnly)
    seed.close()
    let (book, host) = try profile.create(dark: true)
    defer {
        book.reader.close()
        host.window.close()
    }
    try await host.settle { host.element("private.unlock") != nil }
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("resume.all") != nil }
    try #require(host.press("resume.all"))
    try await host.settle { host.element("library.link.0") != nil }
    try #require(host.press("library.link.0.manage"))
    try await host.settle { host.element("manage.forget") != nil }
    #expect(host.exposes(profile.marker) && !host.exposes(secret))
    #expect(host.element("manage.name")?.accessibilityHelp?() == nil)
    try #require(host.press("manage.forget"))
    try await host.settle { host.element("remove.confirm") != nil }
    #expect(host.exposes(profile.marker) && !host.exposes(secret))
    let review = try #require(book.reader.management.prompt)
    profile.app.post(name: NSApplication.willResignActiveNotification, object: nil)
    #expect(book.reader.management.id == nil && review.title == nil && review.host == nil)
    try await host.settle { host.element("private.unlock") != nil }
    #expect(!host.exposes(profile.marker) && !host.exposes(secret))
    #expect(host.element("remove.confirm") == nil && host.element("manage.forget") == nil)
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("resume.link.0") != nil }
    #expect(book.reader.management.confirm(review.id) == nil)
    #expect(book.reader.library.linkedItems.count == 1 && server.requests.count == 1)
}

@Test(.hostedScene) @MainActor
func privateLibraryStorageHidesTotalsLimitsAndConfirmationAcrossLock() async throws {
    let profile = try PrivateProfile()
    defer { try? FileManager.default.removeItem(at: profile.directory) }
    let (book, host) = try profile.create(dark: true)
    defer {
        book.reader.close()
        host.window.close()
    }
    try await host.settle { host.element("private.unlock") != nil }
    try #require(host.press("private.unlock"))
    try await host.settle { !book.reader.session.isLocked }
    book.reader.showLibrary()
    try await host.settle { host.element("library.done") != nil }
    try #require(host.press("library.storage"))
    try await host.settle { host.element("storage.limit") != nil }
    let storage = book.reader.storage
    let token = try #require(storage.id)
    let usage = try #require(storage.usage)
    #expect(usage.bytes == 0 && usage.limit == .standard)
    let proposed = try #require(DownloadLimit.presets.first)
    let choice = try #require(storage.review(proposed, from: token))
    try await host.settle { host.element("storage.confirm") != nil }
    profile.app.post(name: NSApplication.willResignActiveNotification, object: nil)
    #expect(storage.id == nil && storage.prompt == nil && storage.usage == nil)
    #expect(usage.limit == nil && usage.bytes == nil)
    try await host.settle { host.element("private.unlock") != nil }
    #expect(host.element("storage.confirm") == nil && host.element("storage.total") == nil)
    #expect(host.element("storage.limit") == nil && host.element("library.storage") == nil)
    try #require(host.press("private.unlock"))
    try await host.settle { !book.reader.session.isLocked }
    #expect(storage.confirm(choice) == nil)
    let latest = try await profile.store.downloadUsage(permit: book.reader.session.permit())
    #expect(latest.limit == .standard)
}

@Test(.hostedScene) @MainActor
func privatePreviousVersionsCannotActOnTheNextAuthorization() async throws {
    let profile = try PrivateProfile()
    defer { try? FileManager.default.removeItem(at: profile.directory) }
    let seed = WindowSession(scope: .protected, authenticator: profile.owner)
    defer { seed.close() }
    try await seed.unlock()
    let server = try await LocalPublisher.start([
        .init(200, body: ReferenceManual.pdf(.original, sentinel: profile.marker)),
        .init(200, body: ReferenceManual.pdf(.inserted, sentinel: profile.marker)),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: profile.store, route: server.route)
    let secret = UUID()
    let source = try PublisherURL("https://manuals.example.com/current?v=" + secret.uuidString)
    let first = try await seed.openLink(source, using: client, updates: .manualOnly).reading
    _ = try await client.check(first.document, permit: seed.permit())
    let update = try #require(try await seed.revisionChoices(in: client.store).first)
    _ = try await seed.activate(update, in: client.store, resolution: .beginning)
    seed.close()
    let (book, host) = try profile.create(dark: true)
    defer {
        book.reader.close()
        host.window.close()
    }
    try await host.settle { host.element("private.unlock") != nil }
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("resume.link.0") != nil }
    try #require(host.press("resume.link.0"))
    try await host.settle { host.element("link.previous") != nil }
    try #require(host.press("link.previous"))
    try await host.settle { host.element("previous.match.0") != nil }
    let choice = try #require(book.reader.versions.previous.first)
    let token = try #require(book.reader.versions.previousID)
    #expect(!host.exposes(profile.marker))
    #expect(!host.exposes(secret))
    let readingView = host.child(NativeReader.self)
    let readingValue: Any? = readingView?.documentView?.accessibilityValue()
    #expect(!(readingValue as? String ?? "").contains(profile.marker.uuidString))
    #expect(!(readingView?.isHiddenOrHasHiddenAncestor == false))
    profile.app.post(name: NSApplication.willResignActiveNotification, object: nil)
    #expect(book.reader.versions.previousID == nil && book.reader.versions.previous.isEmpty)
    try await host.settle { host.element("private.unlock") != nil }
    #expect(host.element("previous.title") == nil && host.element("previous.match.0") == nil)
    #expect(!host.exposes(profile.marker) && !host.exposes(secret))
    try #require(host.press("private.unlock"))
    try await host.settle { book.reader.link.status == .ready }
    #expect(book.reader.returnToVersion(choice, from: token) == nil)
    #expect(book.reader.display.reading?.revision == update.id && server.requests.count == 2)
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func privateReaderBookmarksDisappearOnLockAndRejectStaleCommands(toolbar: Bool) async throws {
    let profile = try PrivateProfile()
    defer { try? FileManager.default.removeItem(at: profile.directory) }
    let (book, host) = try profile.create(dark: true, toolbar: toolbar)
    defer {
        book.reader.close()
        host.window.close()
    }
    let reader = book.reader
    try await host.settle { host.element("private.unlock") != nil }
    #expect(!reader.canShowBookmarks && !reader.canAddBookmark)
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("welcome.open") != nil }
    await reader.openFile(profile.manual).value
    if toolbar {
        host.window.setContentSize(NSSize(width: 480, height: 420))
        try await host.settle { host.element("page.current") != nil && host.view.bounds.width == 480 }
        let controls = host.elements(windowRoot: true)
        for id in ["private.lock", "page.current", "toolbar.find", "toolbar.typography"] {
            let item = try #require(controls.first { $0.accessibilityIdentifier?() == id })
            let frame = try #require(item.accessibilityFrame?())
            #expect(!frame.isEmpty && host.window.frame.contains(frame))
            if id == "private.lock" { #expect(item.isAccessibilityEnabled?() == true) }
        }
    }
    await reader.remember()?.value
    await reader.addBookmark()?.value
    await reader.showBookmarks()?.value
    try await host.settle { host.element("bookmarks.visit.0") != nil }
    let token = try #require(reader.bookmarks.id)
    let entry = try #require(reader.bookmarks.entries.first)
    #expect(!host.exposes(profile.marker) && host.fits("bookmarks.remove.0"))
    try #require(host.press("bookmarks.remove.0"))
    try await host.settle { host.element("bookmarks.confirm") != nil }
    guard case .confirmRemoval(let question) = reader.bookmarks.state else {
        Issue.record("Expected a removal question")
        return
    }
    book.protection.lock()
    #expect(host.view.isHidden && reader.bookmarks.entries.isEmpty && reader.bookmarks.id == nil)
    #expect(entry.position == nil && !reader.canShowBookmarks && !reader.canAddBookmark)
    try await host.settle { host.element("private.unlock") != nil }
    #expect(host.element("bookmarks.visit.0") == nil && !host.exposes(profile.marker))
    #expect(
        !host.elements(windowRoot: true).contains {
            $0.accessibilityIdentifier?()?.hasPrefix("bookmarks.") == true
        })
    #expect(reader.bookmarks.visit(entry, from: token) == nil)
    #expect(reader.bookmarks.target == nil && reader.bookmarks.confirmRemoval(question, from: token) == nil)
}

@Test(.hostedScene) @MainActor
func privateReaderCancellingRemovalKeepsAnUnsentAddressAfterFailedRestoration() async throws {
    let profile = try PrivateProfile()
    let (book, host) = try profile.create(dark: false)
    defer {
        book.reader.close()
        host.window.close()
        try? FileManager.default.removeItem(at: profile.directory)
    }
    let reader = book.reader
    try await host.settle { host.element("private.unlock") != nil }
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("welcome.open") != nil }
    await reader.openFile(profile.manual).value
    await reader.remember()?.value
    try await host.settle { profile.saved == reader.session.id.uuidString }
    book.protection.lock()
    try await host.settle { host.element("private.unlock") != nil }
    try FileManager.default.removeItem(at: profile.manual)
    try #require(host.press("private.unlock"))
    try await host.settle { !reader.isOpening && reader.problem != nil }
    try #require(profile.saved == reader.session.id.uuidString)
    let draft = try #require(reader.enterLink("https://example.com/\(profile.marker.uuidString)"))
    try await host.settle { host.exposes(profile.marker) }
    profile.windows.removal.ask(book.protection)
    try await host.settle { host.element("private.remove.cancel") != nil }
    #expect(!host.exposes(profile.marker))
    try #require(host.press("private.remove.cancel"))
    try await host.settle { host.exposes(profile.marker) }
    #expect(reader.linkDraft === draft && !reader.isOpening)
    #expect(profile.saved == reader.session.id.uuidString)
}

@Test(.hostedScene) @MainActor
func privateReaderTracksRememberWhileTheRemovalQuestionIsVisible() async throws {
    let profile = try PrivateProfile()
    let (book, host) = try profile.create(dark: true)
    defer {
        book.reader.close()
        host.window.close()
        try? FileManager.default.removeItem(at: profile.directory)
    }
    let reader = book.reader
    try await host.settle { host.element("private.unlock") != nil }
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("welcome.open") != nil }
    await reader.openFile(profile.manual).value
    try await host.settle { host.child(NativeReader.self)?.selectionStart != nil }
    profile.windows.removal.ask(book.protection)
    try await host.settle { host.element("private.remove.cancel") != nil }
    await reader.remember()?.value
    try #require(reader.display.progress.status == .saved)
    try await host.settle { profile.saved == reader.session.id.uuidString }
    try #require(host.press("private.remove.cancel"))
    try await host.settle { host.child(NativeReader.self)?.selectionStart != nil }
    #expect(profile.saved == reader.session.id.uuidString)
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func privateRemovalRequestedJustBeforeLockYieldsToUnlock(mounted: Bool) async throws {
    let profile = try PrivateProfile()
    let (book, host) = try profile.create(dark: true)
    defer {
        book.reader.close()
        host.window.close()
        try? FileManager.default.removeItem(at: profile.directory)
    }
    let panel = profile.windows.removal
    let window = book.protection
    try await host.settle { host.element("private.unlock") != nil }
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("welcome.open") != nil }
    profile.clock.advance(.seconds(299), deliver: false)
    panel.ask(window)
    try #require(panel.step(for: window) == .confirm)
    if mounted { try await host.settle { host.element("private.remove.cancel") != nil } }

    profile.clock.advance(.seconds(1), deliver: false)
    #expect(panel.step(for: window) == nil)
    #expect(window.state == .unlocked)
    profile.app.post(name: NSApplication.willUpdateNotification, object: NSApp)
    try #require(window.state == .locked())
    #expect(panel.canAsk(window))
    try await host.settle { !host.view.isHidden && host.element("private.unlock") != nil }
    #expect(host.element("private.remove.confirm") == nil)
    #expect(profile.owner.prompts == 1)

    // Losing the old key must not prevent a new request started at the locked gate.
    panel.ask(window)
    try await host.settle { host.element("private.remove.cancel") != nil }
    try #require(host.press("private.remove.cancel"))
    try await host.settle { host.element("private.unlock") != nil }
    #expect(profile.owner.prompts == 1)
}

@Test(.hostedScene, arguments: [false, true], [false, true]) @MainActor
func privateRemovalRespondsOnlyToTheQuestionOnScreen(confirm: Bool, relock: Bool) async throws {
    let profile = try PrivateProfile()
    let (book, host) = try profile.create(dark: false)
    defer {
        book.reader.close()
        host.window.close()
        try? FileManager.default.removeItem(at: profile.directory)
    }
    let panel = profile.windows.removal
    let window = book.protection
    try await host.settle { host.element("private.unlock") != nil }
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("welcome.open") != nil }
    panel.ask(window)
    try await host.settle { host.element("private.remove.confirm") != nil }
    let oldButton = try #require(host.element(confirm ? "private.remove.confirm" : "private.remove.cancel"))
    if relock {
        window.lock()
    } else {
        panel.dismiss(window)
    }
    try #require(panel.canAsk(window))
    panel.ask(window)
    try #require(panel.step(for: window) == .confirm)
    // An accessibility press can arrive before SwiftUI replaces the original buttons.
    _ = oldButton.accessibilityPerformPress?()
    try #require(panel.step(for: window) == .confirm)
    try await host.settle { !host.view.isHidden && host.element("private.remove.cancel") != nil }
    try #require(host.press("private.remove.cancel"))
    try await host.settle { panel.step(for: window) == nil }
    #expect(profile.owner.prompts == 1)
}
