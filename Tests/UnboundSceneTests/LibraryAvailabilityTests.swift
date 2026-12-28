import AppKit
import SwiftUI
import Testing
import UnboundFixtures
import UnboundRendering

@testable import UnboundCore
@testable import UnboundViews

@Test(.hostedScene) @MainActor
func libraryWaitsForBothListingsBeforePresentingAnEmptyState() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let reader = ReaderWindow(
        session: WindowSession(scope: .ordinary), store: LibraryStore(root: root, scope: .ordinary))
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    let host = ShieldedHost(dark: true) { LibraryPanel(reader: reader, token: token) }
    defer {
        reader.close()
        host.window.close()
    }
    try await host.settle { host.element("library.loading") != nil }
    #expect(host.element("library.empty") == nil && host.element("library.noMatches") == nil)
    #expect(host.element("library.results") == nil)
    host.window.setContentSize(NSSize(width: 880, height: 720))
    try await host.settle { host.element("library.filter.local") != nil }
    for source in LibrarySource.allCases {
        #expect(reader.library.count(source) == nil)
        let value: Any? = host.element("library.filter.\(source.rawValue)")?.accessibilityValue?()
        #expect(value as? String == "Loading")
    }
    await reader.checkLibrary()
    try await host.settle { host.element("library.empty") != nil }
    #expect(host.element("library.loading") == nil)
    for source in LibrarySource.allCases {
        #expect(reader.library.count(source) == 0)
        let value: Any? = host.element("library.filter.\(source.rawValue)")?.accessibilityValue?()
        #expect(value as? String == "0")
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLibrarySeparatesPartialListingsFromNoSearchResultsAndRetries() async throws {
    let fixture = try await PublisherScene.libraryCollection()
    defer { fixture.close() }
    let files = await fixture.store.files
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, client: fixture.client)
        defer { scene.close() }
        let reader = scene.reader
        try await scene.waitForRecentCovers()
        let permit = try reader.session.permit()
        let fault = UUID()
        try CatalogDatabase.transaction(files, .write, permit: permit) {
            try $0.put(Data([0]), id: fault, kind: .local)
        }
        await reader.checkLibrary()
        try await scene.settle {
            scene.element("library.retry") != nil
                && scene.documentValue("resume.link.0")?.contains("Page 412 of 700") == true
                && scene.documentValue("resume.link.3")?.contains("Pin paused") == true
        }
        #expect(scene.element("resume.file.1") == nil)
        try scene.checkVisibleButtons([
            "library.retry", "resume.all", "welcome.open", "welcome.link", "resume.link.0",
            "resume.link.1", "resume.link.2", "resume.link.3",
        ])
        try scene.snapshot("continue-partial-480")
        reader.showLibrary()
        try await scene.settle {
            scene.element("library.retry") != nil
                && scene.libraryValue("library.pinned.2")?.contains("Pin paused") == true
        }
        #expect(scene.libraryRow("library.open.0") == nil)
        #expect(scene.documentValue("library.results") == "4 PDFs shown")
        try scene.snapshot("library-partial-480")
        try #require(scene.element("library.filter.local")?.accessibilityPerformPress?() == true)
        try await scene.settle { reader.library.source == .local && scene.child(NSTableView.self) == nil }
        #expect(scene.element("library.noMatches") == nil && scene.element("library.empty") == nil)
        #expect(scene.element("library.partial") != nil && scene.element("library.results") == nil)
        let frame = try #require(scene.element("library.partial")?.accessibilityFrame?())
        let bitmap = try scene.snapshot("library-partial-local-480")
        try scene.checkInk(in: frame, against: bitmap, excludingLeading: 0, trailing: 0)
        try CatalogDatabase.transaction(files, .write, permit: permit) {
            try $0.remove(fault, kind: .local)
            try $0.put(Data([0]), id: fault)
        }
        try #require(scene.element("library.retry")?.accessibilityPerformPress?() == true)
        try await scene.settle {
            scene.element("library.retryLinks") != nil && scene.libraryRow("library.open.1") != nil
        }
        #expect(reader.library.source == .local && reader.library.results.count == 2)
        try #require(scene.element("library.filter.pinned")?.accessibilityPerformPress?() == true)
        try await scene.settle { reader.library.source == .pinned && scene.child(NSTableView.self) == nil }
        #expect(scene.element("library.noMatches") == nil && scene.element("library.partial") != nil)
        try CatalogDatabase.transaction(files, .write, permit: permit) { try $0.remove(fault) }
        try #require(scene.element("library.retryLinks")?.accessibilityPerformPress?() == true)
        try await scene.settle {
            scene.element("library.retryLinks") == nil && scene.child(NSTableView.self)?.numberOfRows == 3
        }
        #expect(
            scene.element("library.partial") == nil && scene.documentValue("library.results") == "3 results")
        #expect(fixture.server.requests.count == 4)
    }
}

extension FieldEditorTests {
    @Test(.hostedScene, arguments: [LibrarySource.all, .local, .linked])
    func ordinarySceneLibraryKeyboardRetriesPartialListingsAndRefocusesResults(source: LibrarySource)
        async throws
    {
        let fixture = try await PublisherScene.libraryCollection()
        defer { fixture.close() }
        let files = await fixture.store.files
        let kind: CatalogKind = source == .local ? .local : .document
        let retry = source == .local ? "library.retry" : "library.retryLinks"
        let width = source == .linked ? 880 : 480
        for dark in [false, true] {
            let scene = OrdinaryScene(
                dark: dark, width: 480, height: 420, client: fixture.client, toolbar: true)
            defer { scene.close() }
            let reader = scene.reader
            try await scene.waitForRecentCovers()
            let permit = try reader.session.permit()
            let fault = UUID()
            try CatalogDatabase.transaction(files, .write, permit: permit) {
                try $0.put(Data([0]), id: fault, kind: kind)
            }
            await reader.checkLibrary()
            reader.showLibrary()
            try await scene.fitToolbar(
                width: width, height: width == 480 ? 420 : 720, actions: ["library.storage", "library.done"])
            try await scene.settle {
                (scene.window.firstResponder as? NSButton)?.accessibilityIdentifier() == "library.done"
                    && scene.element(retry) != nil
            }
            let search = try #require(scene.child(NSSearchField.self))
            try scene.pressLibraryKey(.tab)
            try await scene.settle { search.currentEditor() != nil }
            let sort = try #require(scene.child(NSPopUpButton.self))
            if source != .all {
                if source == .linked {
                    // This local title will still have zero matches when the links return.
                    let editor = try #require(search.currentEditor() as? NSTextView)
                    editor.insertText("headland", replacementRange: NSRange(location: 0, length: 0))
                    try await scene.settle { reader.library.query == "headland" }
                }
                for filter in ["all", "pinned", "linked", "local"] {
                    try scene.pressLibraryKey(.tab)
                    try await scene.settle {
                        scene.element("library.filter.\(filter)")?.isAccessibilityFocused?() == true
                    }
                    if filter == source.rawValue {
                        try scene.pressLibraryKey(.space)
                        try await scene.settle {
                            scene.element("library.partial") != nil && scene.child(NSTableView.self) == nil
                        }
                    }
                }
                try scene.pressLibraryKey(.tab)
            } else {
                try scene.pressLibraryKey(.down)
                try await scene.waitForSelectedRow(0)
                try scene.pressLibraryKey(.tab, shift: true)
                try await scene.settle { scene.element(retry)?.isAccessibilityFocused?() == true }
                try scene.pressLibraryKey(.tab, shift: true)
            }
            try await scene.settle { scene.window.firstResponder === sort }
            try scene.pressLibraryKey(.tab)
            try await scene.settle { scene.element(retry)?.isAccessibilityFocused?() == true }
            let frame = try #require(scene.element(retry)?.accessibilityFrame?())
            let bitmap = try scene.snapshot("library-retry-\(source.rawValue)-\(width)")
            // Check the focus outline at the leading edge, outside the button title.
            try scene.checkInk(
                in: frame, against: bitmap, excludingLeading: 0, trailing: frame.width - 6, minimum: 3)
            if source == .all {
                try scene.pressLibraryKey(.tab)
                try await scene.waitForSelectedRow(0)
                try scene.pressLibraryKey(.tab, shift: true)
                try await scene.settle { scene.element(retry)?.isAccessibilityFocused?() == true }
            }
            try CatalogDatabase.transaction(files, .write, permit: permit) {
                try $0.remove(fault, kind: kind)
            }
            try scene.pressLibraryKey(.space)
            try await scene.settle { scene.element(retry) == nil }
            #expect(reader.library.source == source)
            if source == .linked {
                try await scene.settle {
                    scene.element("library.noMatches") != nil && search.currentEditor() != nil
                        && scene.window.firstResponder === search.currentEditor()
                }
                #expect(search.stringValue == "headland")
            } else {
                try await scene.settle {
                    guard let table = scene.child(NSTableView.self) else { return false }
                    return scene.window.firstResponder === table
                        && table.numberOfRows == (source == .local ? 2 : 6)
                }
                // The selected local PDF follows the restored almanac.
                if source == .all { try await scene.waitForSelectedRow(1) }
            }
            #expect(fixture.server.requests.count == 4)
        }
    }
}

@Test(.hostedScene) @MainActor
func libraryShowsTimeLimitedCoordinatesOnlyWhileTheMountedCopyIsVerified() async throws {
    let reply = LocalPublisher.Reply(
        200, headers: ["Cache-Control": "must-revalidate, max-age=1"],
        body: ReferenceManual.pdf(.original))
    let fixture = try await PublisherScene(dark: false, replies: [reply, reply])
    defer { fixture.close() }
    fixture.reader.checkFocus { true }
    try await fixture.open(host: "missing.example.com")
    try await fixture.reader.display.go(to: 1)
    #expect(await fixture.reader.finishWrites())
    let directory = await fixture.store.files.directory
    let bodies = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "body" }
    try #require(bodies.count == 1)
    try FileManager.default.removeItem(at: bodies[0])
    try await fixture.open(1, host: "intact.example.com")
    try await fixture.reader.display.go(to: 2)
    #expect(await fixture.reader.finishWrites())

    let scene = OrdinaryScene(dark: false, width: 480, height: 420, client: fixture.client)
    defer { scene.close() }
    try await scene.settle { scene.reader.library.linkedItems.count == 2 }
    let entries = scene.reader.library.linkedItems
    let missing = try #require(entries.firstIndex { $0.host == "missing.example.com" })
    let intact = try #require(entries.firstIndex { $0.host == "intact.example.com" })
    #expect(entries[missing].position?.page == 2 && entries[intact].position?.page == 3)
    let absentRow = "library.link.\(missing)"
    let readyRow = "library.link.\(intact)"
    scene.reader.showLibrary()
    try await scene.settle {
        scene.libraryValue(absentRow)?.contains("Connection required") == true
            && scene.libraryValue(readyRow)?.contains("Page 3 of 4") == true
    }
    #expect(scene.libraryValue(absentRow)?.contains("Page 2") == false)
    fixture.clock.withLock { $0.addTimeInterval(1) }
    // Leave the rows mounted. Neither a wake nor a clock change drives this refresh.
    try await scene.settle { scene.libraryValue(readyRow)?.contains("Connection required") == true }
    #expect(scene.libraryValue(absentRow)?.contains("Page 2") == false)
    #expect(scene.libraryValue(readyRow)?.contains("Page 3") == false)
    #expect(fixture.server.requests.count == 2)
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinarySceneLibraryDropsAnOfflineClaimAfterResumeFindsAnUnusableBody(corrupt: Bool) async throws {
    let reply = LocalPublisher.Reply(
        200, headers: ["Cache-Control": "max-age=3600, must-revalidate"],
        body: ReferenceManual.pdf(.original))
    for dark in [false, true] {
        let fixture = try await PublisherScene(dark: dark, replies: [reply])
        defer { fixture.close() }
        fixture.reader.checkFocus { true }
        try await fixture.open()
        try await fixture.reader.display.go(to: 1)
        try #require(await fixture.reader.finishWrites())
        let document = try #require(fixture.reader.display.reading?.document)
        _ = try await fixture.store.pin(document, enabled: true, permit: fixture.reader.session.permit())
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, client: fixture.client)
        defer { scene.close() }
        let id = "resume.link.0"
        try await scene.settle {
            scene.documentValue(id)?.contains("Pinned offline") == true
                && scene.documentValue(id)?.contains("Page 2 of 4") == true
        }
        try await fixture.scene.settle { fixture.value("link.status")?.contains("Pinned offline") == true }
        let prior = try #require(scene.reader.library.linkedItems.first)
        let artwork = try await fixture.store.inspectPreview(prior, permit: scene.reader.session.permit())
        try #require(artwork.preview?.pageCount == 4)
        let directory = await fixture.store.files.directory
        let bodies = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        )
        .filter { $0.pathExtension == "body" }
        try #require(bodies.count == 1)
        if corrupt {
            try Data([0]).write(to: bodies[0])
        } else {
            try FileManager.default.removeItem(at: bodies[0])
        }
        try #require(scene.element(id)?.accessibilityPerformPress?() == true)
        try await scene.settle {
            scene.reader.publisherRecoveryDocument == document && scene.element("open.retry") != nil
        }
        #expect(artwork.preview?.image == nil && artwork.preview?.pageCount == nil)
        try await scene.settle {
            scene.documentValue(id)?.contains("Pin paused") == true
                && scene.documentValue(id)?.contains("Connection required") == true
        }
        let value = try #require(scene.documentValue(id))
        #expect(value.hasPrefix("Manage") && !value.contains("Pinned offline") && !value.contains("Page 2"))
        #expect(scene.documentValue("open.publisher") == "manuals.example.com")
        try await fixture.scene.settle { fixture.value("link.status") == "Connection required" }
        #expect(fixture.reader.display.reading?.anchor.page == 1)
        if !corrupt { try scene.snapshot("missing-offline-480") }
        try #require(scene.element("open.dismiss")?.accessibilityPerformPress?() == true)
        try await scene.settle { scene.documentValue(id)?.hasPrefix("Reconnect") == true }
        #expect(fixture.server.requests.count == 1 && scene.reader.display.reading == nil)
    }
}
