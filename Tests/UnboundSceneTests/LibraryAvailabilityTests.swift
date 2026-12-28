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
                && scene.documentValue("resume.link.1")?.contains("Page 2 of 4") == true
                && scene.documentValue("resume.link.2")?.contains("Page 3 of 4") == true
                && scene.documentValue("resume.link.3")?.contains("Pin paused") == true
        }
        #expect(scene.element("resume.file.1") == nil)
        try scene.checkVisibleButtons([
            "library.retry", "resume.all", "welcome.open", "welcome.link", "resume.link.0",
            "resume.link.1", "resume.link.2", "resume.link.3",
        ])
        try scene.snapshot("continue-partial-480")
        reader.showLibrary()
        try await scene.settle { scene.element("library.retry") != nil }
        try await scene.waitForLibraryCollection()
        #expect(scene.libraryRow("library.open.0") == nil)
        #expect(scene.documentValue("library.results") == "4 PDFs shown")
        #expect(scene.libraryValue("library.pinned.1")?.contains("Pinned offline") == true)
        #expect(scene.libraryValue("library.link.0")?.contains("Offline ready") == true)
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

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinarySceneLibraryAnnouncesARequestedCountWhenResultsAppear(loading: Bool) async throws {
    let fixture = try await PublisherScene.libraryCollection()
    defer { fixture.close() }
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary), client: fixture.client)
    defer { reader.close() }
    if !loading {
        await reader.checkLibrary()
        let files = await fixture.store.files
        let permit = try reader.session.permit()
        try CatalogDatabase.transaction(files, .write, permit: permit) {
            try $0.put(Data([0]), id: UUID(), kind: .local)
        }
        await reader.checkLibrary()
    }
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    var counts: [String] = []
    let host = ShieldedHost(dark: false) {
        LibraryPanel(reader: reader, token: token, announceResults: { counts.append($0) })
    }
    defer { host.window.close() }
    if loading {
        try await host.settle { host.element("library.loading") != nil }
        try #require(reader.browse(.search("station"), from: token))
        try await host.settle { host.child(NSSearchField.self)?.stringValue == "station" }
        #expect(host.element("library.results") == nil && counts.isEmpty)
        await reader.checkLibrary()
    } else {
        try await host.settle { host.element("library.results") != nil }
        try #require(reader.browse(.filter(.local), from: token))
        try await host.settle { host.element("library.partial") != nil }
        #expect(host.element("library.results") == nil && counts.isEmpty)
        try #require(reader.browse(.filter(.linked), from: token))
    }
    let total = loading ? 2 : 4
    try await host.settle { host.child(NSTableView.self)?.numberOfRows == total }
    try await host.settle { counts == ["\(total) results"] }
    #expect(fixture.server.requests.count == 4)
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinarySceneLibraryAnnouncesTheRestoredCountAfterClearingFilters(showAll: Bool) async throws {
    let fixture = try await PublisherScene.libraryCollection()
    defer { fixture.close() }
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary), client: fixture.client)
    defer { reader.close() }
    await reader.checkLibrary()
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    var counts: [String] = []
    let host = ShieldedHost(dark: false) {
        LibraryPanel(reader: reader, token: token, announceResults: { counts.append($0) })
    }
    defer { host.window.close() }
    try await host.settle { host.element("library.results") != nil }
    if showAll { try #require(reader.browse(.filter(.local), from: token)) }
    try #require(reader.browse(.search("missing"), from: token))
    try await host.settle { host.element("library.reset") != nil && counts == ["0 results"] }
    if showAll {
        try #require(host.press("library.reset"))
    } else {
        try #require(reader.browse(.search(""), from: token))
    }
    try await host.settle { host.child(NSTableView.self)?.numberOfRows == 6 }
    try await host.settle { counts == ["0 results", "6 PDFs"] }
    #expect(fixture.server.requests.count == 4)
}

@Test(.hostedScene) @MainActor
func ordinarySceneLibraryKeepsRestoredAndBackgroundCountsQuiet() async throws {
    let fixture = try await PublisherScene.libraryCollection()
    defer { fixture.close() }
    let background = ReaderWindow(session: WindowSession(scope: .ordinary), client: fixture.client)
    defer { background.close() }
    await background.checkLibrary()
    background.showLibrary()
    let prior = try #require(background.libraryID)
    try #require(background.browse(.filter(.local), from: prior))
    var counts: [String] = []
    let restored = ShieldedHost(dark: false) {
        LibraryPanel(reader: background, token: prior, announceResults: { counts.append($0) })
    }
    defer { restored.window.close() }
    try await restored.settle { restored.child(NSTableView.self)?.numberOfRows == 2 }

    // Let an active window's announcements bound each check for silence.
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary), client: fixture.client)
    defer { reader.close() }
    await reader.checkLibrary()
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    let host = ShieldedHost(dark: false) {
        LibraryPanel(reader: reader, token: token, announceResults: { counts.append($0) })
    }
    defer { host.window.close() }
    try await host.settle { host.element("library.results") != nil }
    try #require(reader.browse(.filter(.linked), from: token))
    try await host.settle { counts == ["4 results"] }
    let file = try #require(reader.library.localItems.first)
    try await reader.session.forgetLocal(file.id, in: fixture.store)
    try await restored.settle { restored.child(NSTableView.self)?.numberOfRows == 1 }
    try #require(reader.browse(.filter(.pinned), from: token))
    try await host.settle { counts == ["4 results", "3 results"] }

    // Keep the dismissed panel mounted while its last search finishes.
    try #require(background.browse(.search("missing"), from: prior))
    try #require(background.dismissLibrary(prior))
    try await restored.settle { restored.element("library.reset") != nil }
    try #require(reader.browse(.filter(.all), from: token))
    try await host.settle { counts == ["4 results", "3 results", "5 PDFs"] }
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
            let search = try await scene.openLibraryAtSearch(width: width, showing: retry)
            let sort = try #require(scene.child(NSPopUpButton.self))
            if source != .all {
                if source == .linked {
                    // This local title will still have zero matches when the links return.
                    let editor = try #require(search.currentEditor() as? NSTextView)
                    editor.insertText("headland", replacementRange: NSRange(location: 0, length: 0))
                    try await scene.settle { reader.library.query == "headland" }
                }
                for filter in ["all", "pinned", "linked", "local"] {
                    try await scene.tabToLibraryButton("library.filter.\(filter)")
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
                try await scene.tabToLibraryButton(retry, back: true)
                try scene.pressLibraryKey(.tab, shift: true)
            }
            try await scene.settle { scene.window.firstResponder === sort }
            try await scene.tabToLibraryButton(retry)
            try scene.checkLibraryButtonFocus(retry, preview: "library-retry-\(source.rawValue)-\(width)")
            if source == .all {
                try scene.pressLibraryKey(.tab)
                try await scene.waitForSelectedRow(0)
                try await scene.tabToLibraryButton(retry, back: true)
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

extension OrdinaryScene {
    fileprivate func openLibraryAtSearch(width: Int, showing control: String) async throws -> NSSearchField {
        reader.showLibrary()
        try await fitToolbar(
            width: width, height: width == 480 ? 420 : 720, actions: ["library.storage", "library.done"])
        try await settle {
            (self.window.firstResponder as? NSButton)?.accessibilityIdentifier() == "library.done"
                && self.element(control) != nil
        }
        let search = try #require(child(NSSearchField.self))
        try pressLibraryKey(.tab)
        try await settle {
            search.currentEditor() != nil && self.window.firstResponder === search.currentEditor()
        }
        return search
    }

    fileprivate func tabToLibraryButton(
        _ id: String, back: Bool = false, at line: SourceLocation = #_sourceLocation
    ) async throws {
        try pressLibraryKey(.tab, shift: back)
        try await settle(at: line) { self.element(id)?.isAccessibilityFocused?() == true }
    }

    fileprivate func checkLibraryButtonFocus(_ id: String, preview: String) throws {
        let frame = try #require(element(id)?.accessibilityFrame?())
        let bitmap = try snapshot(preview)
        // Check the focus outline at the leading edge, outside the button title.
        try checkInk(in: frame, against: bitmap, excludingLeading: 0, trailing: frame.width - 6, minimum: 3)
    }
}

extension FieldEditorTests {
    @Test(.hostedScene, arguments: [480, 880])
    func ordinarySceneLibraryKeyboardRetriesUnavailableStorage(width: Int) async throws {
        for dark in [false, true] {
            let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            try Data([1]).write(to: root)
            let store = LibraryStore(root: root, scope: .ordinary)
            let scene = OrdinaryScene(dark: dark, store: store, toolbar: true)
            defer { scene.close() }
            try await scene.settle { scene.element("save.retry") != nil && scene.reader.filesUnavailable }
            let search = try await scene.openLibraryAtSearch(width: width, showing: "library.retry")
            try #require(scene.element("library.sort") == nil)
            if width == 880 {
                for filter in ["all", "pinned", "linked", "local"] {
                    let id = "library.filter.\(filter)"
                    #expect(scene.documentValue(id) == "Unavailable")
                    try await scene.tabToLibraryButton(id)
                }
            }
            try await scene.tabToLibraryButton("library.retry")
            if width == 880 {
                try await scene.tabToLibraryButton("library.filter.local", back: true)
            } else {
                try scene.pressLibraryKey(.tab, shift: true)
                try await scene.settle { search.currentEditor() != nil }
            }
            try await scene.tabToLibraryButton("library.retry")
            try scene.checkLibraryButtonFocus("library.retry", preview: "library-retry-storage-\(width)")
            try FileManager.default.removeItem(at: root)
            try scene.pressLibraryKey(.space)
            try await scene.settle {
                scene.element("library.empty") != nil && scene.element("library.retry") == nil
            }
            try await scene.settle {
                search.currentEditor() != nil && scene.window.firstResponder === search.currentEditor()
            }
            if width == 880 {
                for filter in ["all", "pinned", "linked", "local"] {
                    #expect(scene.documentValue("library.filter.\(filter)") == "0")
                }
            }
            try scene.pressLibraryKey(.escape)
            try await scene.settle { scene.reader.libraryID == nil }
        }
    }

    @Test(.hostedScene, arguments: [480, 880], [false, true])
    func ordinarySceneLibraryKeyboardShowsAllPDFsAfterNoMatches(width: Int, partial: Bool) async throws {
        let fixture = try await PublisherScene.libraryCollection()
        defer { fixture.close() }
        let files = await fixture.store.files
        for dark in [false, true] {
            let scene = OrdinaryScene(dark: dark, client: fixture.client, toolbar: true)
            defer { scene.close() }
            try await scene.waitForRecentCovers()
            let search = try await scene.openLibraryAtSearch(width: width, showing: "library.sort")
            let editor = try #require(search.currentEditor() as? NSTextView)
            editor.insertText("station", replacementRange: NSRange(location: 0, length: 0))
            try await scene.settle { scene.child(NSTableView.self)?.numberOfRows == 2 }
            for filter in ["all", "pinned", "linked", "local"] {
                try await scene.tabToLibraryButton("library.filter.\(filter)")
            }
            try scene.pressLibraryKey(.space)
            try await scene.settle {
                scene.element("library.reset") != nil && scene.element("library.noMatches") != nil
            }
            if partial {
                // The selected local source is valid. Only the other listing fails.
                let permit = try scene.reader.session.permit()
                let fault = UUID()
                try CatalogDatabase.transaction(files, .write, permit: permit) {
                    try $0.put(Data([0]), id: fault)
                }
                await scene.reader.checkLibrary()
                try await scene.settle { scene.element("library.retryLinks") != nil }
                try CatalogDatabase.transaction(files, .write, permit: permit) { try $0.remove(fault) }
            }
            let sort = try #require(scene.child(NSPopUpButton.self))
            try scene.pressLibraryKey(.tab)
            try await scene.settle { scene.window.firstResponder === sort }
            if width == 880 {
                let all = partial ? "Some sources unavailable" : "6"
                #expect(scene.documentValue("library.filter.all") == all)
                #expect(scene.documentValue("library.filter.pinned") == (partial ? "Unavailable" : "3"))
                #expect(scene.documentValue("library.filter.linked") == (partial ? "Unavailable" : "4"))
                #expect(scene.documentValue("library.filter.local") == "2")
            }
            if partial { try await scene.tabToLibraryButton("library.retryLinks") }
            try await scene.tabToLibraryButton("library.reset")
            if partial { try await scene.tabToLibraryButton("library.retryLinks", back: true) }
            try scene.pressLibraryKey(.tab, shift: true)
            try await scene.settle { scene.window.firstResponder === sort }
            if partial { try await scene.tabToLibraryButton("library.retryLinks") }
            try await scene.tabToLibraryButton("library.reset")
            let prefix = partial ? "library-reset-partial" : "library-reset"
            try scene.checkLibraryButtonFocus("library.reset", preview: "\(prefix)-\(width)")
            try scene.pressLibraryKey(.space)
            try await scene.settle { scene.child(NSTableView.self)?.numberOfRows == (partial ? 2 : 6) }
            try await scene.settle { scene.window.firstResponder === scene.child(NSTableView.self) }
            #expect(scene.reader.library.source == .all && search.stringValue.isEmpty)
            #expect(scene.element("library.reset") == nil && scene.element("library.retry") == nil)
            #expect((scene.element("library.retryLinks") != nil) == partial)
            try scene.pressLibraryKey(.down)
            try await scene.waitForSelectedRow(0)
            try scene.pressLibraryKey(.escape)
            try await scene.settle { scene.reader.libraryID == nil }
            #expect(fixture.server.requests.count == 4)
        }
    }
}
