import AppKit
import Testing
import UnboundCore
import UnboundRendering

extension OrdinaryScene {
    func fitToolbar(width: Int = 480, height: Int = 420, actions: [String] = []) async throws {
        window.styleMask.formUnion([.closable, .miniaturizable])
        try await settle { self.window.toolbar?.isVisible == true }
        let size = NSSize(width: width, height: height)
        window.setContentSize(size)
        try await settle {
            guard let bar = self.window.toolbar else { return false }
            return self.view.bounds.size == size && bar.isVisible
                && bar.items.count == bar.visibleItems?.count
        }
        for id in actions {
            let item = try #require(element(id, windowRoot: true))
            let frame = try #require(item.accessibilityFrame?())
            #expect(!frame.isEmpty && window.frame.contains(frame))
            #expect(item.isAccessibilityEnabled?() == true)
            // Allow native padding variations but do not collapse to an unlabeled icon.
            if id != "library.done" { #expect(frame.width >= 70) }
        }
    }

    /// Cache only the frame of this hidden, synthetic ordinary window.
    /// No screen capture or access to other windows is needed.
    func snapshotWindow(_ name: String) throws {
        guard let directory = previewDirectory else { return }
        guard reader.session.scope == .ordinary, !window.isVisible, window.contentView === view,
            let frame = view.superview, frame.window === window,
            let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds)
        else { throw Failure.snapshot }
        frame.layoutSubtreeIfNeeded()
        frame.cacheDisplay(in: frame.bounds, to: rep)
        let bytes = try #require(rep.representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try bytes.write(to: directory.appending(component: name + (dark ? "-dark.png" : "-light.png")))
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLibraryAndContinueInTheWindow() async throws {
    let fixture = try await LibraryCollection()
    defer { fixture.close() }
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 880, height: 720, client: fixture.client, toolbar: true)
        defer { scene.close() }
        let reader = scene.reader
        try await scene.waitForRecentCovers()
        // The window can be shorter than its default size on a small display.
        // Changing to the wide layout must not hide the drop instruction.
        for height in [584, 585, 640] {
            try await scene.fitToolbar(width: 880, height: height)
            let hint = try #require(scene.element("resume.drop")?.accessibilityFrame?())
            let last = try #require(scene.element("resume.link.3")?.accessibilityFrame?())
            let bounds = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
            #expect(bounds.contains(hint) && bounds.contains(last) && hint.maxY <= last.minY)
        }
        try scene.checkTextContrast("continue-short", labels: ["resume.drop"], minimum: 9)
        for (width, height) in [(880, 720), (1200, 900), (480, 420)] {
            try await scene.fitToolbar(
                width: width, height: height, actions: ["welcome.open", "welcome.link"])
            #expect(scene.window.title == "Unbound")
            try scene.snapshotWindow("window-continue-\(width)")
        }
        let survey = try #require(reader.localItems.first)
        await reader.reopenLocal(survey.id).value
        try await scene.settle { scene.window.title == survey.name }
        #expect(reader.display.reading?.anchor.page == 2)
        reader.showLibrary()
        try await scene.settle { scene.element("library.search") != nil }
        for (width, height) in [(480, 420), (880, 720), (1200, 900)] {
            try await scene.fitToolbar(
                width: width, height: height, actions: ["library.storage", "library.done"])
            try await scene.waitForLibraryRowHeight(width == 480 ? 60 : 72)
            try await scene.settle {
                let control = "library.search"
                return scene.libraryValue("library.link.0", whenOpen: control)?.contains("Page 3 of 4")
                    == true
                    && scene.libraryValue("library.pinned.0", whenOpen: control)?.contains("Page 412 of 700")
                        == true
                    && (width == 480
                        || scene.libraryValue("library.pinned.2", whenOpen: control)?.contains("Pin paused")
                            == true)
            }
            #expect(scene.window.title == "Unbound")
            for id in ["reader.passage", "page.current", "toolbar.find", "toolbar.typography"] {
                #expect(scene.element(id, windowRoot: true) == nil)
            }
            #expect(reader.display.reading?.anchor.page == 2)
            try scene.snapshotWindow("window-library-\(width)")
        }
        try scene.pressLibraryKey(.escape)
        try await scene.settle { reader.libraryID == nil && scene.window.title == survey.name }
        #expect(reader.display.reading?.anchor.page == 2)
        #expect(fixture.server.requests.count == 4)
    }
}
