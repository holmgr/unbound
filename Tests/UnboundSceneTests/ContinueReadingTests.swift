import AppKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

extension OrdinaryScene {
    func documentValue(_ id: String) -> String? {
        let value: Any? = element(id)?.accessibilityValue?()
        return value as? String
    }

    func checkVisibleButtons(_ ids: [String], at location: SourceLocation = #_sourceLocation) throws {
        let bounds = window.convertToScreen(view.convert(view.bounds, to: nil))
        var previous = [NSRect]()
        for id in ids {
            let item = try #require(element(id), sourceLocation: location)
            #expect(item.accessibilityRole?() == .button, sourceLocation: location)
            let frame = try #require(item.accessibilityFrame?(), sourceLocation: location)
            #expect(bounds.contains(frame) && frame.height >= 20, sourceLocation: location)
            #expect(!previous.contains { $0.intersects(frame) }, sourceLocation: location)
            previous.append(frame)
        }
    }

    func waitForRecentCovers() async throws {
        try await settle {
            self.documentValue("resume.link.0")?.contains("Page 412 of 700") == true
                && self.documentValue("resume.link.2")?.contains("Pinned offline") == true
                && self.documentValue("resume.link.3")?.contains("Offline ready") == true
        }
    }
}

private let recentActions = [
    "welcome.open", "welcome.link", "resume.all", "resume.link.0", "resume.file.1",
    "resume.link.2", "resume.link.3",
]

@Test(.hostedScene) @MainActor
func ordinarySceneFeaturesTheSavedAlmanacAndDistinguishesIdenticalManuals() async throws {
    let fixture = try await LibraryCollection()
    defer { fixture.close() }
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 880, height: 720, client: fixture.client)
        defer { scene.close() }
        try await scene.waitForRecentCovers()
        let resume = try #require(scene.element("resume.link.0"))
        #expect(resume.accessibilityLabel?() == "Harbor Almanac")
        let detail = try #require(scene.documentValue("resume.link.0"))
        #expect(detail.contains("almanacs.example.com") && detail.contains("Pinned offline"))
        #expect(!detail.contains("Update") && !detail.contains("private="))
        if let heading = scene.reader.library.recents.first?.position?.section {
            #expect(detail.contains(heading))
        }
        #expect(scene.documentValue("resume.file.1")?.contains("Page 3") == true)
        #expect(scene.documentValue("resume.file.1")?.contains(" of ") == false)
        for (index, host, page) in [(2, "west", 2), (3, "east", 3)] {
            let id = "resume.link.\(index)"
            #expect(scene.element(id)?.accessibilityLabel?() == "Station Manual")
            let value = try #require(scene.documentValue(id))
            #expect(value.contains("\(host).example.com") && value.contains("Page \(page) of 4"))
        }
        #expect(scene.element("resume.link.4") == nil && scene.element("resume.file.4") == nil)
        #expect(scene.element("resume.all")?.accessibilityLabel?() == "View Library")
        for (width, height) in [(880, 720), (480, 420), (1200, 900)] {
            let size = NSSize(width: width, height: height)
            scene.window.setContentSize(size)
            try await scene.settle { scene.view.bounds.size == size }
            try await scene.waitForRecentCovers()
            try scene.checkVisibleButtons(recentActions)
            let pixels = try scene.snapshot("continue-\(width)")
            let button = try #require(scene.element("resume.link.0")?.accessibilityFrame?())
            // The leading padding is solid fill. The icon and label sit further in.
            try scene.checkInk(
                in: button, against: pixels, excludingLeading: 3, trailing: button.width - 9, minimum: 3)
            let frame = scene.view.convert(scene.window.convertFromScreen(button), from: nil)
            let y = scene.view.isFlipped ? frame.minY : scene.view.bounds.height - frame.maxY
            let scale = CGFloat(pixels.pixelsWide) / scene.view.bounds.width
            let label = CGRect(x: frame.minX, y: y, width: frame.width, height: frame.height)
                .insetBy(dx: 8, dy: 5)
                .applying(CGAffineTransform(scaleX: scale, y: scale))
            let text = try #require(pixels.cgImage?.cropping(to: label))
            #expect(try NSBitmapImageRep(cgImage: text).textContrast() >= 4.5)
        }
        let action = try #require(scene.element("resume.link.0"))
        try #require(action.accessibilityPerformPress?() == true)
        try await scene.settle { scene.reader.display.reading?.anchor.page == 411 }
        let passage = try #require(
            try await scene.reader.session.find("Count the ripples beneath the eastern pier."))
        #expect(scene.reader.display.reading?.anchor == passage.position)
        #expect(fixture.server.requests.count == 4)
    }
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinarySceneKeepsTheEntireMixedListReachableDuringRecovery(toolbar: Bool) async throws {
    for dark in [false, true] {
        let fixture = try await LibraryCollection()
        defer { fixture.close() }
        let source = fixture.root.appending(component: "Headland Survey.pdf")
        let replacement = fixture.root.appending(component: "A new location.pdf")
        try LibrarySample.survey.data.write(to: replacement, options: .withoutOverwriting)
        try FileManager.default.removeItem(at: source)
        let scene = OrdinaryScene(
            dark: dark, width: 480, height: 420, client: fixture.client, toolbar: toolbar)
        defer { scene.close() }
        try await scene.waitForRecentCovers()
        if toolbar { try await scene.fitToolbar() }
        let reader = scene.reader
        let missing = try #require(reader.library.recents.dropFirst().first?.id)
        try #require(scene.element("resume.file.1")?.accessibilityPerformPress?() == true)
        try await scene.settle { scene.element("open.relink") != nil }
        #expect(reader.relinkTarget == missing)
        #expect(scene.view.bounds.size == NSSize(width: 480, height: 420))
        let recovery = ["open.relink", "open.retry", "open.dismiss"]
        if toolbar {
            try scene.checkVisibleButtons(Array(recentActions.dropFirst(2)) + recovery)
            try await scene.fitToolbar(actions: Array(recentActions.prefix(2)))
            try scene.snapshotWindow("window-recover-480")
        } else {
            try scene.checkVisibleButtons(recentActions + recovery)
            try scene.snapshot("recover-480")
        }
        try #require(scene.element("open.retry")?.accessibilityPerformPress?() == true)
        try await scene.settle { !reader.isOpening && reader.relinkTarget == missing }
        try #require(scene.element("open.dismiss")?.accessibilityPerformPress?() == true)
        try await scene.settle { scene.element("open.relink") == nil }
        await reader.reopenLocal(missing).value
        try await #require(reader.relink(missing, to: replacement)).value
        #expect(reader.rememberedDocument == missing && reader.display.reading?.anchor.page == 2)
        #expect(fixture.server.requests.count == 4)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneExplainsOptInBeforeSavingAnything() async throws {
    for dark in [false, true] {
        let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let scene = OrdinaryScene(
            dark: dark, width: 480, height: 420, store: LibraryStore(root: root, scope: .ordinary))
        defer { scene.close() }
        try await scene.settle { !scene.reader.library.isLoading }
        try scene.checkVisibleButtons(["welcome.open", "welcome.link"])
        let hint = try #require(scene.documentValue("welcome.drop"))
        #expect(hint.contains("Drop") && hint.contains("⌘V"))
        #expect(scene.documentValue("welcome.remember")?.contains("Remember This PDF") == true)
        #expect(scene.element("resume.file.0") == nil)
        try scene.checkTextContrast(
            "continue-empty", labels: ["welcome.drop", "welcome.remember"], minimum: 9)
        let file = root.appending(component: "Unsaved.pdf")
        try LibrarySample.survey.data.write(to: file)
        await scene.reader.openFile(file).value
        await scene.reader.loadRecentFiles()
        #expect(scene.reader.display.reading != nil && scene.reader.library.results.isEmpty)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneContinueReadingWindowToolbarKeepsBothOpenCommands() async throws {
    let fixture = try await LibraryCollection()
    defer { fixture.close() }
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 880, height: 720, client: fixture.client, toolbar: true)
        defer { scene.close() }
        func control(_ id: String) -> AnyObject? { scene.element(id, windowRoot: true) }
        try await scene.waitForRecentCovers()
        try await scene.settle {
            scene.window.toolbar?.isVisible == true
                && control("welcome.open")?.isAccessibilityEnabled?() == true
                && control("welcome.link")?.isAccessibilityEnabled?() == true
        }
        try scene.snapshot("continue-window-880")
        scene.window.setContentSize(NSSize(width: 480, height: 420))
        try await scene.settle { scene.view.bounds.size == NSSize(width: 480, height: 420) }
        try await scene.settle {
            control("welcome.open")?.isAccessibilityEnabled?() == true
                && control("welcome.link")?.isAccessibilityEnabled?() == true
                && scene.window.toolbar?.items.count == scene.window.toolbar?.visibleItems?.count
        }
        try scene.checkVisibleButtons(Array(recentActions.dropFirst(2)))
        #expect(scene.element("welcome.open") == nil && scene.element("welcome.link") == nil)
        for (id, label) in [("welcome.open", "Open PDF…"), ("welcome.link", "Open URL…")] {
            #expect(control(id)?.accessibilityLabel?() == label)
            let frame = try #require(control(id)?.accessibilityFrame?())
            #expect(!frame.isEmpty && scene.window.frame.contains(frame))
        }
        try scene.snapshot("continue-window-480")
        _ = control("welcome.link")?.accessibilityPerformPress?()
        try await scene.settle { scene.element("link.address") != nil && control("welcome.open") == nil }
        #expect(scene.element("resume.link.0") == nil)
        try #require(scene.element("link.cancel")?.accessibilityPerformPress?() == true)
        try await scene.settle { control("welcome.link") != nil && scene.element("resume.link.0") != nil }
        #expect(fixture.server.requests.count == 4)
    }
}
