import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering
import os

@testable import UnboundViews

extension OrdinaryScene {
    func waitForLibraryRowHeight(_ height: CGFloat, at location: SourceLocation = #_sourceLocation)
        async throws
    {
        try await settle(at: location) {
            guard let table = self.child(NSTableView.self), table.numberOfRows > 0 else { return false }
            let rows = table.rows(in: table.visibleRect)
            return rows.length > 0
                && (rows.location..<NSMaxRange(rows)).allSatisfy {
                    abs(table.rect(ofRow: $0).height - height) < 1
                }
        }
    }

    @discardableResult
    func editLibrary(_ query: String) async throws -> NSTextView {
        let field = try #require(child(NSSearchField.self))
        try #require(field.accessibilityIdentifier() == "library.search" && window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText(query, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try await settle { self.reader.library.query == query }
        return editor
    }

    // Paused status can settle before any authorized artwork finishes.
    func waitForLibraryCollection(
        whenOpen control: String = "library.done", at location: SourceLocation = #_sourceLocation
    ) async throws {
        try await settle(at: location) {
            self.libraryValue("library.pinned.0", whenOpen: control)?.contains("Page 412 of 700") == true
                && self.libraryValue("library.pinned.1", whenOpen: control)?.contains("Page 2 of 4") == true
                && self.libraryValue("library.link.0", whenOpen: control)?.contains("Page 3 of 4") == true
                && self.libraryValue("library.pinned.2", whenOpen: control)?.contains("Pin paused") == true
        }
    }

    func checkLibraryControls() throws {
        for name in ["all", "pinned", "linked", "local"] {
            let item = try #require(element("library.filter." + name))
            #expect(item.accessibilityRole?() == .button)
            let frame = try #require(item.accessibilityFrame?())
            let available = window.convertToScreen(view.convert(view.bounds, to: nil))
            #expect(available.contains(frame))
        }
        #expect(element("library.sort")?.accessibilityRole?() == .popUpButton)
        #expect(element("library.sort")?.accessibilityLabel?() == "Sort PDFs")
        #expect(element("library.search") != nil)
        #expect(element("library.title") != nil && element("resume.all") == nil)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLibraryDisplaysTheMixedCollectionAndTheOpenLandscapeCover() async throws {
    let fixture = try await PublisherScene.libraryCollection()
    defer { fixture.close() }
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 880, height: 720, client: fixture.client)
        defer { scene.close() }
        let reader = scene.reader
        try await scene.settle { reader.library.results.count == 6 }
        let survey = try #require(reader.localItems.first)
        await reader.reopenLocal(survey.id).value
        try #require(reader.display.reading?.anchor.page == 2)
        reader.showLibrary()
        try await scene.settle { scene.element("library.done") != nil }
        try scene.checkLibraryControls()
        try await scene.waitForLibraryCollection()
        try await scene.settle { scene.libraryValue("library.open.0")?.contains("Page 3 of 6") == true }
        #expect(scene.libraryValue("library.open.1")?.contains("Page 2") == true)
        #expect(scene.libraryValue("library.pinned.0")?.contains("Pinned offline") == true)
        #expect(scene.libraryValue("library.pinned.1")?.contains("west.example.com") == true)
        #expect(scene.libraryValue("library.link.0")?.contains("east.example.com") == true)
        let expired = try #require(scene.libraryRow("library.pinned.2"))
        #expect(expired.accessibilityLabel?() == "lab.example.com")
        let detail = try #require(scene.libraryValue("library.pinned.2"))
        #expect(detail.contains("Connection required") && !detail.contains("Page "))
        #expect(!detail.contains("Tides") && !detail.contains("private="))
        #expect(scene.element("reader.passage") == nil && scene.element("file.saved") == nil)
        #expect(scene.documentValue("library.results") == "6 PDFs")
        for (filter, count) in [("all", "6"), ("pinned", "3"), ("linked", "4"), ("local", "2")] {
            #expect(scene.documentValue("library.filter." + filter) == count)
        }
        let order = [
            "library.pinned.0", "library.open.0", "library.pinned.1",
            "library.link.0", "library.open.1", "library.pinned.2",
        ]
        var top = CGFloat.infinity
        for id in order {
            let button = try #require(scene.libraryRow(id))
            let frame = try #require(button.accessibilityFrame?())
            #expect(frame.midY < top)
            top = frame.midY
        }
        try await scene.waitForLibraryRowHeight(72)
        try scene.snapshot("library-880")
        for (width, height) in [(480, 420), (1200, 900)] {
            let size = NSSize(width: width, height: height)
            scene.window.setContentSize(size)
            try await scene.settle {
                scene.view.bounds.size == size
                    && scene.libraryValue("library.link.0")?.contains("Page 3 of 4") == true
            }
            try await scene.waitForLibraryRowHeight(width == 480 ? 60 : 72)
            if width > 480 { try await scene.waitForLibraryCollection() }
            try scene.checkLibraryControls()
            try scene.snapshot("library-\(width)")
        }
        try #require(scene.element("library.filter.pinned")?.accessibilityPerformPress?() == true)
        try await scene.settle { scene.child(NSTableView.self)?.numberOfRows == 3 }
        #expect(scene.libraryRow("library.open.0") == nil)
        try await scene.settle { scene.libraryValue("library.pinned.2")?.contains("Pin paused") == true }
        #expect(scene.libraryRow("library.pinned.2.manage") != nil)
        #expect(fixture.server.requests.count == 4)
    }
}

extension FieldEditorTests {
    @Test(.hostedScene)
    func ordinarySceneLibrarySearchMatchesHostsAndKeepsNoMatchesDistinctFromEmpty() async throws {
        let fixture = try await PublisherScene.libraryCollection()
        defer { fixture.close() }
        for dark in [false, true] {
            let scene = OrdinaryScene(dark: dark, width: 480, height: 420, client: fixture.client)
            defer { scene.close() }
            let reader = scene.reader
            try await scene.settle { reader.library.results.count == 6 }
            reader.showLibrary()
            try await scene.settle { scene.element("library.filter.linked") != nil }
            try #require(scene.element("library.filter.linked")?.accessibilityPerformPress?() == true)
            try await scene.settle { reader.library.source == .linked }
            let editor = try await scene.editLibrary("EAST.example")
            try await scene.settle { scene.child(NSTableView.self)?.numberOfRows == 1 }
            try await scene.settle {
                scene.libraryValue("library.link.0")?.contains("east.example.com") == true
            }
            #expect(scene.documentValue("library.results") == "1 result")
            try await scene.editLibrary("private=")
            try await scene.settle { scene.element("library.noMatches") != nil }
            #expect(
                scene.element("library.empty") == nil && scene.documentValue("library.results") == "0 results"
            )
            #expect(scene.window.firstResponder === editor)
            #expect(reader.finder.focus == nil && reader.linkDraft == nil)
            try scene.snapshot("library-no-matches")
            try await scene.editLibrary("station")
            try await scene.settle { scene.child(NSTableView.self)?.numberOfRows == 2 }
            #expect(scene.documentValue("library.results") == "2 results")
            #expect(scene.element("library.noMatches") == nil)
            #expect(fixture.server.requests.count == 4)
        }
    }

    @Test(.hostedScene)
    func privateLibraryClearsTheNativeSearchImmediatelyAndRejectsLateEdits() async throws {
        let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = WindowSession(scope: .protected, authenticator: SceneOwner())
        let reader = ReaderWindow(session: session, store: LibraryStore(root: root, scope: .protected))
        try await session.unlock()
        let host = ShieldedHost(dark: true) { ReaderScene(reader: reader) }
        defer {
            session.close()
            host.window.close()
        }
        try await host.settle { !reader.library.isLoading }
        reader.showLibrary()
        try await host.settle { host.element("library.search") != nil }
        let field = try #require(host.child(NSSearchField.self))
        try #require(host.window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        #expect(!editor.isAutomaticTextCompletionEnabled && !editor.isContinuousSpellCheckingEnabled)
        #expect(!editor.isAutomaticTextReplacementEnabled && !editor.isAutomaticSpellingCorrectionEnabled)
        if #available(macOS 15, *) { #expect(editor.writingToolsBehavior == .none) }
        let marker = UUID()
        editor.insertText(marker.uuidString, replacementRange: NSRange(location: 0, length: 0))
        try await host.settle { reader.library.query == marker.uuidString }
        #expect(field.recentsAutosaveName == nil && field.recentSearches.isEmpty && host.exposes(marker))
        session.lock()
        #expect(field.stringValue.isEmpty && editor.string.isEmpty && editor.undoManager?.canUndo != true)
        #expect(reader.library.query.isEmpty && field.recentSearches.isEmpty && reader.libraryID == nil)
        try await host.settle { host.element("library.search") == nil }
        #expect(!host.exposes(marker))
        try await session.unlock()
        reader.showLibrary()
        try await host.settle { host.element("library.search") != nil }
        field.stringValue = marker.uuidString
        field.delegate?.controlTextDidChange?(
            Notification(name: NSControl.textDidChangeNotification, object: field))
        #expect(reader.library.query.isEmpty && !host.exposes(marker))
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLibraryReadsOnlyBodiesInTheViewportAndFollowsScrolling() async throws {
    let count = 24
    let fixture = try await PublisherScene(
        dark: false,
        replies: Array(
            repeating: .init(
                200, headers: ["Cache-Control": "max-age=86400"], body: ReferenceManual.pdf(.original)),
            count: count))
    defer { fixture.close() }
    for index in 0..<count {
        fixture.clock.withLock { $0.addTimeInterval(60) }
        try await fixture.open(index)
    }
    fixture.reader.close()
    let reads = OSAllocatedUnfairLock(initialState: 0)
    let store = LibraryStore(
        root: fixture.root, scope: .ordinary,
        now: { [clock = fixture.clock] in
            clock.withLock { $0 }
        },
        checkpoint: { checkpoint in
            if case .willReadPreview = checkpoint { reads.withLock { $0 += 1 } }
        })
    let scene = OrdinaryScene(
        dark: false, width: 480, height: 420,
        client: LinkedLibrary(store: store, route: fixture.server.route))
    defer { scene.close() }
    let reader = scene.reader
    reader.showLibrary()
    try await scene.settle { scene.child(NSTableView.self)?.numberOfRows == count }
    let table = try #require(scene.child(NSTableView.self))
    let start = table.rows(in: table.visibleRect)
    try #require(start.location == 0 && start.length >= 4 && start.length < count / 2)
    try await scene.settle {
        scene.libraryValue("library.link.\(NSMaxRange(start)-1)")?.contains("Offline ready") == true
    }
    #expect(reads.withLock { $0 } == start.length)
    table.scrollRowToVisible(count - 1)
    try await scene.settle { NSMaxRange(table.rows(in: table.visibleRect)) == count }
    let end = table.rows(in: table.visibleRect)
    try await scene.settle { scene.libraryValue("library.link.23")?.contains("Offline ready") == true }
    #expect(reads.withLock { $0 } <= start.length + end.length)

    // Another window pins the last visible PDF. Only that row needs a new inspection.
    let writer = WindowSession(scope: .ordinary)
    defer { writer.close() }
    let last = try #require(reader.library.linkedItems.last)
    let unchanged = end.location..<(count - 1)
    try #require(unchanged.count >= 2)
    func othersReady() -> Bool {
        unchanged.allSatisfy { scene.libraryValue("library.link.\($0)")?.contains("Offline ready") == true }
    }
    try await scene.settle { othersReady() }
    let beforePin = reads.withLock { $0 }
    _ = try await store.pin(last.id, enabled: true, permit: writer.permit())
    try await scene.settle {
        scene.libraryValue("library.pinned.0")?.contains("Pinned offline") == true && othersReady()
    }
    #expect(reads.withLock { $0 } == beforePin + 1)

    try #require(reader.browse(.search("no matches"), from: #require(reader.libraryID)))
    try await scene.settle { scene.element("library.noMatches") != nil }
    #expect(reads.withLock { $0 } < count)
    #expect(fixture.server.requests.count == count)
}

@Test(.hostedScene) @MainActor
func ordinarySceneLibraryKeepsThePublisherAheadOfTheDateForIdenticalManuals() async throws {
    let hosts = ["manuals.east.example.com", "manuals.west.example.com"]
    let headers = ["Cache-Control": "max-age=3600"]
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: headers, body: try LibrarySample.west.data),
                .init(200, headers: headers, body: try LibrarySample.east.data),
            ])
        defer { fixture.close() }
        for host in hosts.reversed() {
            try await fixture.open(host: host)
            fixture.clock.withLock { $0.addTimeInterval(60) }
        }
        let scene = OrdinaryScene(dark: dark, width: 820, height: 720, client: fixture.client)
        defer { scene.close() }
        try await scene.settle { scene.documentValue("resume.link.1")?.contains("Offline ready") == true }
        func checkHost(_ item: AnyObject?, _ host: String) throws {
            let item = try #require(item)
            #expect(item.accessibilityLabel?() == "Station Manual")
            #expect(item.accessibilityHelp?() == "Station Manual\n\(host)")
        }
        for (index, host) in hosts.enumerated() {
            try checkHost(scene.element("resume.link.\(index)"), host)
        }
        scene.reader.showLibrary()
        try await scene.settle { scene.libraryValue("library.link.1")?.contains("Offline ready") == true }
        for (index, host) in hosts.enumerated() {
            let id = "library.link.\(index)"
            try checkHost(scene.libraryRow(id), host)
            let detail = try #require(scene.libraryValue(id))
            #expect(detail.contains(host) && detail.contains("Last read") && !detail.contains("private="))
        }
        // The two rows have identical titles, art and dates. The publisher
        // lines must still look different where the sidebar first appears.
        let pixels = try scene.snapshot("library-hosts-820")
        let scale = CGFloat(pixels.pixelsWide) / scene.view.bounds.width
        func publisherOrigin(_ id: String) throws -> NSPoint {
            let frame = try #require(scene.libraryRow(id)?.accessibilityFrame?())
            let local = scene.view.convert(scene.window.convertFromScreen(frame), from: nil)
            let y = scene.view.isFlipped ? local.midY : scene.view.bounds.height - local.midY
            return NSPoint(x: (local.minX + 68) * scale, y: (y + 4) * scale)
        }
        let first = try publisherOrigin("library.link.0")
        let second = try publisherOrigin("library.link.1")
        var differences = 0
        for dy in 0..<Int(16 * scale) {
            for dx in 0..<Int(154 * scale) {
                let a = pixels.colorAt(x: Int(first.x) + dx, y: Int(first.y) + dy)
                let b = pixels.colorAt(x: Int(second.x) + dx, y: Int(second.y) + dy)
                if a != b { differences += 1 }
            }
        }
        #expect(differences > 10)
        #expect(fixture.server.requests.count == 2)
    }
}
