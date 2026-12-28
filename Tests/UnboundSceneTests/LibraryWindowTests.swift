import AppKit
import Testing
import UnboundCore
import UnboundRendering

extension OrdinaryScene {
    /// Cache only the frame of this hidden, synthetic ordinary window.
    /// No screen capture or access to other windows is needed.
    fileprivate func snapshotWindow(_ name: String) throws {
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
    let fixture = try await PublisherScene.libraryCollection()
    defer { fixture.close() }
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 880, height: 720, client: fixture.client, toolbar: true)
        defer { scene.close() }
        let reader = scene.reader
        scene.window.styleMask.formUnion([.closable, .miniaturizable])
        func sizeWindow(_ width: Int, actions: [String]) async throws {
            let size = NSSize(width: width, height: width == 480 ? 420 : 720)
            scene.window.setContentSize(size)
            try await scene.settle {
                guard let toolbar = scene.window.toolbar, toolbar.isVisible else { return false }
                return scene.view.bounds.size == size && toolbar.items.count == toolbar.visibleItems?.count
            }
            for id in actions {
                let item = try #require(scene.element(id, windowRoot: true))
                let frame = try #require(item.accessibilityFrame?())
                #expect(!frame.isEmpty && scene.window.frame.contains(frame))
                #expect(item.isAccessibilityEnabled?() == true)
                // Allow native padding variations but do not collapse to an unlabeled icon.
                if id != "library.done" { #expect(frame.width >= 70) }
            }
        }
        try await scene.waitForRecentCovers()
        for width in [880, 480] {
            try await sizeWindow(width, actions: ["welcome.open", "welcome.link"])
            #expect(scene.window.title == "Unbound")
            try scene.snapshotWindow("window-continue-\(width)")
        }
        let survey = try #require(reader.localItems.first)
        await reader.reopenLocal(survey.id).value
        try await scene.settle { scene.window.title == survey.name }
        reader.showLibrary()
        try await scene.settle { scene.element("library.search") != nil }
        for width in [480, 880] {
            try await sizeWindow(width, actions: ["library.storage", "library.done"])
            try await scene.waitForLibraryRowHeight(width == 480 ? 60 : 72)
            try await scene.settle {
                let row = scene.listRow("library.link.0", whenOpen: "library.search")
                let value: Any? = row?.accessibilityValue?()
                return (value as? String)?.contains("Page 3 of 4") == true
            }
            #expect(scene.window.title == "Unbound")
            #expect(scene.element("reader.passage", windowRoot: true) == nil)
            try scene.snapshotWindow("window-library-\(width)")
        }
        try scene.pressLibraryKey(.escape)
        try await scene.settle { reader.libraryID == nil && scene.window.title == survey.name }
        #expect(reader.display.reading?.anchor.page == 2 && fixture.server.requests.count == 4)
    }
}
