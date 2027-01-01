import AppKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

extension OrdinaryScene {
    enum LibraryKey: UInt16 {
        case enter = 36
        case tab = 48
        case space = 49
        case escape = 53
        case down = 125
        case up = 126

        var characters: String {
            switch self {
            case .enter: "\r"
            case .tab: "\t"
            case .space: " "
            case .escape: "\u{1B}"
            case .down: "\u{F701}"
            case .up: "\u{F700}"
            }
        }
    }

    func pressLibraryKey(_ key: LibraryKey, shift: Bool = false, directlyTo target: NSResponder? = nil) throws
    {
        var modifiers: NSEvent.ModifierFlags = key == .down || key == .up ? [.function, .numericPad] : []
        if shift { modifiers.insert(.shift) }
        let characters = key == .tab && shift ? "\u{19}" : key.characters
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try #require(
                NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: modifiers,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: characters, charactersIgnoringModifiers: characters,
                    isARepeat: false, keyCode: key.rawValue))
            if let target {
                if type == .keyDown { target.keyDown(with: event) } else { target.keyUp(with: event) }
            } else {
                window.sendEvent(event)
            }
        }
    }

    func waitForSelectedRow(_ index: Int, at location: SourceLocation = #_sourceLocation) async throws {
        try await settle(at: location) {
            guard let table = self.child(NSTableView.self) else { return false }
            return table.selectedRow == index && self.window.firstResponder === table
                && table.visibleRect.contains(table.rect(ofRow: index))
        }
    }
}

extension FieldEditorTests {
    @Test(.hostedScene)
    func ordinarySceneLibraryAcceptsSearchButCannotOpenAnInvisibleResultDuringLoading() async throws {
        let fixture = try await LibraryCollection()
        defer { fixture.close() }
        let reader = ReaderWindow(session: WindowSession(scope: .ordinary), client: fixture.client)
        defer { reader.close() }
        try await reader.refreshFiles()
        let library = reader.library
        let survey = try #require(library.localItems.first)
        try #require(library.isLoading && survey.name == "Headland Survey.pdf")
        reader.showLibrary()
        let token = try #require(reader.libraryID)
        let host = ShieldedHost(dark: false) { LibraryPanel(reader: reader, token: token) }
        defer { host.window.close() }
        try await host.settle {
            host.element("library.loading") != nil
                && host.element("library.done")?.isAccessibilityFocused?() == true
        }
        let field = try #require(host.child(LibrarySearchField.Field.self))
        try #require(host.window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("survey", replacementRange: NSRange(location: 0, length: 0))
        try await host.settle { library.query == "survey" }
        let enter = #selector(NSResponder.insertNewline(_:))
        for key in [#selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)), enter] {
            #expect(field.control(field, textView: editor, doCommandBy: key))
            #expect(!library.hasSelection && reader.libraryID == token && !reader.isOpening)
        }
        try #require(reader.libraryID == token)
        await reader.checkLibrary()
        try await host.settle { host.child(NSTableView.self)?.numberOfRows == 1 }
        #expect(library.query == "survey")
        #expect(host.window.firstResponder === editor)
        try #require(field.control(field, textView: editor, doCommandBy: enter))
        try await host.settle { !reader.isOpening && reader.display.reading?.document == survey.id }
        #expect(reader.libraryID == nil && fixture.server.requests.count == 4)
    }

    @Test(.hostedScene, arguments: [false, true])
    func ordinarySceneLibraryReturnsToTheSameManualAfterReadingChangesItsRank(toolbar: Bool) async throws {
        for dark in [false, true] {
            let fixture = try await LibraryCollection()
            defer { fixture.close() }
            let scene = OrdinaryScene(
                dark: dark, width: 480, height: 420, client: fixture.client, toolbar: toolbar)
            defer { scene.close() }
            let reader = scene.reader
            let library = reader.library
            try await scene.settle { library.results.count == 6 }
            reader.showLibrary()
            if toolbar {
                try await scene.fitToolbar(actions: ["library.storage", "library.done"])
                try await scene.settle {
                    (scene.window.firstResponder as? NSButton)?.accessibilityIdentifier() == "library.done"
                }
            } else {
                try await scene.settle { scene.element("library.done")?.isAccessibilityFocused?() == true }
            }
            try #require(scene.element("library.filter.linked")?.accessibilityPerformPress?() == true)
            try await scene.editLibrary("station")
            try await scene.settle { scene.child(NSTableView.self)?.numberOfRows == 2 }
            let choices = library.results
            try #require(choices.compactMap(\.host) == ["west.example.com", "east.example.com"])
            let east = choices[1].id
            try scene.pressLibraryKey(.down)
            try await scene.waitForSelectedRow(0)
            try scene.pressLibraryKey(.down)
            try await scene.waitForSelectedRow(1)
            try scene.pressLibraryKey(.up)
            try await scene.waitForSelectedRow(0)
            try scene.pressLibraryKey(.down)
            try await scene.waitForSelectedRow(1)
            #expect(library.selected(in: choices) == east)
            try scene.pressLibraryKey(.enter)
            try await scene.settle { reader.display.reading?.document == east && !reader.isOpening }
            #expect(reader.display.reading?.anchor.page == 2 && reader.libraryID == nil)
            reader.checkFocus { true }
            fixture.clock.withLock { $0.addTimeInterval(60) }
            try await reader.display.go(to: 1)
            try await reader.display.go(to: 2)
            try #require(await reader.finishWrites())
            try await scene.settle { library.results.first?.id == east }
            reader.showLibrary()
            try await scene.waitForSelectedRow(0)
            if toolbar { try await scene.fitToolbar(actions: ["library.storage", "library.done"]) }
            try await scene.settle {
                let control = toolbar ? "library.search" : "library.done"
                return scene.libraryValue("library.link.0", whenOpen: control)?.contains("Page 3 of 4")
                    == true
                    && scene.libraryValue("library.pinned.1", whenOpen: control)?.contains("Page 2 of 4")
                        == true
            }
            #expect(library.selected(in: library.results) == east)
            #expect(library.query == "station" && library.source == .linked && library.order == .lastRead)
            #expect(scene.child(NSSearchField.self)?.stringValue == "station")
            #expect(scene.documentValue("library.results") == "2 results")
            #expect(scene.element("reader.passage") == nil)
            if toolbar {
                try scene.snapshotWindow("window-return-480")
            } else {
                try scene.snapshot("return-480")
            }
            try scene.pressLibraryKey(.escape)
            try await scene.settle { reader.libraryID == nil && scene.element("reader.passage") != nil }
            #expect(reader.display.reading?.document == east && reader.display.reading?.anchor.page == 2)
            #expect(fixture.server.requests.count == 4)
        }
    }

    @Test(.hostedScene)
    func ordinarySceneLibraryToolbarHidesUnderlyingActionsAndEscapeWorksDuringSearch() async throws {
        let fixture = try await LibraryCollection()
        defer { fixture.close() }
        for dark in [false, true] {
            let scene = OrdinaryScene(
                dark: dark, width: 480, height: 420, client: fixture.client, toolbar: true)
            defer { scene.close() }
            func control(_ id: String) -> AnyObject? { scene.element(id, windowRoot: true) }
            try await scene.waitForRecentCovers()
            scene.reader.showLibrary()
            try await scene.settle { control("library.done") != nil && control("library.storage") != nil }
            #expect(control("welcome.open") == nil && control("resume.all") == nil)
            #expect(scene.window.toolbar?.items.count == scene.window.toolbar?.visibleItems?.count)
            for id in ["library.done", "library.storage"] {
                let item = try #require(control(id))
                let frame = try #require(item.accessibilityFrame?())
                #expect(!frame.isEmpty && scene.window.frame.contains(frame))
                #expect(item.isAccessibilityEnabled?() == true)
            }
            try await scene.settle {
                (scene.window.firstResponder as? NSButton)?.accessibilityIdentifier() == "library.done"
            }
            try scene.pressLibraryKey(.space)
            try await scene.settle { scene.reader.libraryID == nil && control("welcome.open") != nil }
            scene.reader.showLibrary()
            try await scene.settle {
                (scene.window.firstResponder as? NSButton)?.accessibilityIdentifier() == "library.done"
            }
            try scene.pressLibraryKey(.escape)
            try await scene.settle { scene.reader.libraryID == nil && control("welcome.open") != nil }
            scene.reader.showLibrary()
            try await scene.settle { control("library.storage") != nil }
            _ = control("library.storage")?.accessibilityPerformPress?()
            try await scene.settle { scene.element("storage.back") != nil && control("library.done") == nil }
            try #require(scene.element("storage.back")?.accessibilityPerformPress?() == true)
            try await scene.settle {
                control("library.done") != nil && scene.element("library.search") != nil
            }
            try await scene.editLibrary("station")
            try scene.pressLibraryKey(.down)
            try await scene.waitForSelectedRow(0)
            try scene.pressLibraryKey(.escape)
            try await scene.settle { scene.reader.libraryID == nil && control("welcome.open") != nil }
            #expect(scene.reader.library.query == "station")
            #expect(scene.reader.library.hasSelection)
            scene.reader.showLibrary()
            try await scene.settle { scene.child(NSTableView.self)?.numberOfRows == 2 }
            try await scene.waitForSelectedRow(0)
            let editor = try await scene.editLibrary("seven")
            try await scene.settle { scene.element("library.noMatches") != nil }
            #expect(scene.window.firstResponder === editor)
            try scene.pressLibraryKey(.escape)
            try await scene.settle { scene.reader.libraryID == nil && control("welcome.open") != nil }
            #expect(scene.reader.library.query == "seven")
            #expect(fixture.server.requests.count == 4)
        }
    }
}

extension FieldEditorTests {
    @Test(.hostedScene)
    func ordinarySceneLibraryRestoresTheScrolledSelectionAndRecoversAfterForgettingIt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root.appending(component: "Reading"), scope: .ordinary)
        let writer = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
        defer { writer.close() }
        var files = [UUID]()
        for index in 1...14 {
            let url = root.appending(component: "Station \(index).pdf")
            try ReferenceManual.pdf(.original).write(to: url)
            await writer.openFile(url).value
            await writer.remember()?.value
            files.append(try #require(writer.rememberedDocument))
        }
        let scene = OrdinaryScene(dark: false, width: 480, height: 420, store: store, toolbar: true)
        defer { scene.close() }
        let reader = scene.reader
        let library = reader.library
        try await scene.settle { library.results.count == 14 }
        reader.showLibrary()
        let token = try #require(reader.libraryID)
        try #require(reader.browse(.filter(.local), from: token))
        try #require(reader.browse(.sort(.title), from: token))
        try await scene.settle { scene.child(NSTableView.self)?.numberOfRows == 14 }
        try await scene.editLibrary("station")
        try scene.pressLibraryKey(.up)
        try await scene.waitForSelectedRow(13)
        try scene.pressLibraryKey(.up)
        try await scene.waitForSelectedRow(12)
        try scene.pressLibraryKey(.enter)
        try await scene.settle { reader.rememberedDocument == files[12] && !reader.isOpening }
        #expect(library.query == "station" && library.source == .local && library.order == .title)
        #expect(writer.library.query.isEmpty && writer.library.source == .all && !writer.library.hasSelection)
        reader.showLibrary()
        try await scene.waitForSelectedRow(12)
        #expect(library.selected(in: library.results) == files[12])
        #expect(library.results.map(\.id) == files)
        for size in [NSSize(width: 880, height: 720), NSSize(width: 480, height: 420)] {
            scene.window.setContentSize(size)
            try await scene.waitForLibraryRowHeight(size.width == 480 ? 60 : 72)
            try await scene.waitForSelectedRow(12)
            #expect(library.selected(in: library.results) == files[12])
        }
        try await writer.session.confirmRemoval(writer.session.reviewLocalRemoval(files[12], in: store))
        try await scene.settle { library.results.count == 13 }
        try await scene.waitForSelectedRow(12)
        #expect(library.selected(in: library.results) == files[13])
        for file in files.reversed() where file != files[12] {
            try await writer.session.confirmRemoval(writer.session.reviewLocalRemoval(file, in: store))
        }
        try await scene.settle { scene.element("library.empty") != nil }
        let search = try #require(scene.child(NSSearchField.self))
        try await scene.settle {
            search.currentEditor() != nil && scene.window.firstResponder === search.currentEditor()
        }
        #expect(search.stringValue == "station" && library.results.isEmpty)
    }
}

extension FieldEditorTests {
    @Test(.hostedScene)
    func ordinarySceneLibraryKeyboardReachesFiltersSearchAndManagementFromDone() async throws {
        let fixture = try await LibraryCollection()
        defer { fixture.close() }
        for (width, dark) in [(CGFloat(480), true), (880, false), (480, false), (880, true)] {
            let scene = OrdinaryScene(
                dark: dark, width: width, height: width == 480 ? 420 : 720,
                client: fixture.client, toolbar: true)
            defer { scene.close() }
            let reader = scene.reader
            func tab(to control: String, back: Bool = false, at line: SourceLocation = #_sourceLocation)
                async throws
            {
                try scene.pressLibraryKey(.tab, shift: back)
                if control == "sort" {
                    // A native cell does not report AX focus outside a key window.
                    let button = try #require(scene.child(NSPopUpButton.self))
                    // A following Space must reach Sort even before the next layout pass.
                    #expect(scene.window.firstResponder === button)
                    try await scene.settle(at: line) {
                        scene.window.firstResponder === button
                            && scene.element("library.sort") === button.cell
                    }
                    return
                }
                try await scene.settle(at: line) {
                    scene.element("library." + control)?.isAccessibilityFocused?() == true
                }
            }
            func manageIsFocused() -> Bool {
                let action = scene.listRow("library.link.0.manage", whenOpen: "library.search")
                return action?.isAccessibilityFocused?() == true
            }
            try await scene.waitForRecentCovers()
            reader.showLibrary()
            try await scene.settle {
                (scene.window.firstResponder as? NSButton)?.accessibilityIdentifier() == "library.done"
            }
            let search = try #require(scene.child(NSSearchField.self))
            try scene.pressLibraryKey(.tab)
            try await scene.settle { search.currentEditor() != nil }
            try await tab(to: "filter.all")
            try await tab(to: "filter.pinned")
            try await tab(to: "filter.linked")
            try scene.pressLibraryKey(.space)
            try await scene.settle { reader.library.source == .linked }
            try await tab(to: "filter.local")
            try await scene.waitForLibraryCollection(whenOpen: "library.search")
            try scene.snapshot("library-filter-\(Int(width))")
            // Exercise native delivery without the enclosing SwiftUI key handler.
            try await tab(to: "sort")
            let sort = try #require(scene.window.firstResponder as? NSPopUpButton)
            // Reverse direction immediately, before visiting the table.
            try scene.pressLibraryKey(.tab, shift: true, directlyTo: sort)
            try await scene.settle {
                scene.element("library.filter.local")?.isAccessibilityFocused?() == true
            }
            try await tab(to: "sort")
            try scene.pressLibraryKey(.tab, directlyTo: sort)
            try await scene.settle { scene.window.firstResponder === scene.child(NSTableView.self) }
            try await tab(to: "sort", back: true)
            try scene.pressLibraryKey(.tab, shift: true, directlyTo: sort)
            try await scene.settle {
                scene.element("library.filter.local")?.isAccessibilityFocused?() == true
            }
            try await tab(to: "sort")
            try scene.pressLibraryKey(.tab)
            try await scene.settle { scene.window.firstResponder === scene.child(NSTableView.self) }
            try await tab(to: "sort", back: true)
            try await tab(to: "filter.local", back: true)
            try await tab(to: "filter.linked", back: true)
            try await tab(to: "filter.pinned", back: true)
            try await tab(to: "filter.all", back: true)
            try scene.pressLibraryKey(.tab, shift: true)
            try await scene.settle { search.currentEditor() != nil }
            let editor = try #require(search.currentEditor() as? NSTextView)
            editor.insertText("station", replacementRange: NSRange(location: 0, length: 0))
            try await scene.settle { scene.child(NSTableView.self)?.numberOfRows == 2 }
            try scene.pressLibraryKey(.down)
            try await scene.waitForSelectedRow(0)
            try scene.pressLibraryKey(.down)
            try await scene.waitForSelectedRow(1)
            try scene.pressLibraryKey(.tab)
            try await scene.settle(until: manageIsFocused)
            try scene.pressLibraryKey(.tab, shift: true)
            try await scene.waitForSelectedRow(1)
            try scene.pressLibraryKey(.tab)
            try await scene.settle(until: manageIsFocused)
            try scene.snapshot("library-action-\(Int(width))")
            try scene.pressLibraryKey(.space)
            try await scene.settle { scene.element("manage.back") != nil }
            #expect(reader.management.entry?.host == "east.example.com")
            try scene.pressLibraryKey(.escape)
            try await scene.waitForSelectedRow(1)
            #expect(reader.library.query == "station" && reader.library.source == .linked)
            #expect(fixture.server.requests.count == 4)
        }
    }

    @Test(.hostedScene)
    func ordinarySceneLibraryKeyboardCancelsForgetWithoutLosingTheSelection() async throws {
        let fixture = try await LibraryCollection()
        defer { fixture.close() }
        let scene = OrdinaryScene(dark: false, width: 480, height: 420, client: fixture.client, toolbar: true)
        defer { scene.close() }
        let reader = scene.reader
        try await scene.waitForRecentCovers()
        let survey = try #require(reader.localItems.first)
        reader.showLibrary()
        try await scene.settle {
            (scene.window.firstResponder as? NSButton)?.accessibilityIdentifier() == "library.done"
        }
        let search = try #require(scene.child(NSSearchField.self))
        try scene.pressLibraryKey(.tab)
        try await scene.settle { search.currentEditor() != nil }
        let editor = try #require(search.currentEditor() as? NSTextView)
        editor.insertText("headland", replacementRange: NSRange(location: 0, length: 0))
        try await scene.settle { scene.child(NSTableView.self)?.numberOfRows == 1 }
        try scene.pressLibraryKey(.down)
        try await scene.waitForSelectedRow(0)
        try scene.pressLibraryKey(.tab)
        try await scene.settle {
            let action = scene.listRow("library.forget.0", whenOpen: "library.search")
            return action?.isAccessibilityFocused?() == true
        }
        try scene.pressLibraryKey(.space)
        try await scene.settle { reader.removal.prompt?.document == survey.id }
        reader.removal.cancel()
        try await scene.waitForSelectedRow(0)
        #expect(reader.library.query == "headland" && reader.localItems.count == 2)
        try scene.pressLibraryKey(.enter)
        try await scene.settle { reader.rememberedDocument == survey.id && !reader.isOpening }
        #expect(reader.display.reading?.anchor.page == 2)
        #expect(fixture.server.requests.count == 4)
    }
}
