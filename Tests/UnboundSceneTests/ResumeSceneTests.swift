import AppKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

extension OrdinaryScene {
    // SwiftUI publishes accessibility elements through Objective-C selectors.
    // They are not NSView subclasses or formal NSAccessibilityProtocol instances.
    func element(_ identifier: String, windowRoot: Bool = false) -> AnyObject? {
        var queue: [AnyObject] = windowRoot ? [window] : [view]
        var seen = Set<ObjectIdentifier>()
        while let node = queue.popLast(), seen.count < 1024 {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == identifier { return node }
            // Follow only the navigation tree, including named content groups.
            // Reaching into backing subviews would bypass modal hiding.
            if let children = node.accessibilityChildrenInNavigationOrder?() as NSArray? {
                for child in children.reversed() { queue.append(child as AnyObject) }
            }
        }
        return nil
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneContinueReadingShowsActualRecordsAndReopensTheSelectedPassage() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(root: directory.appending(component: "store"), scope: .ordinary)
    let setup = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    var selected: UUID?
    for name in [
        "The Harbor Almanac", "Open Water",
        "Tide tables for the coming season, the west coast and adjacent islands",
        "Vid vattnet", "A Field Guide to Tides",
    ] {
        let file = directory.appending(component: name + ".pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        await setup.openFile(file).value
        try await setup.display.go(to: 1)
        await setup.remember()?.value
        let current = try #require(setup.display.progress.document)
        selected = current
    }
    setup.close()
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, store: store)
        defer { scene.close() }
        try await scene.settle { scene.reader.localItems.count == 5 }
        try await scene.settle { scene.element("resume.file.3") != nil }
        #expect(scene.element("resume.file.4") == nil)
        let available = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
        for index in 0..<4 {
            let item = try #require(scene.element("resume.file.\(index)"))
            #expect(item.accessibilityLabel?() == scene.reader.localItems[index].name)
            let bounds = try #require(item.accessibilityFrame?())
            #expect(available.contains(bounds))
            #expect(bounds.height >= 22)
        }
        let resume = try #require(scene.element("resume.file.0"))
        #expect(resume.accessibilityRole?() == .button)
        #expect(resume.accessibilityHelp?() == "A Field Guide to Tides.pdf")
        #expect(resume.accessibilityLabel?() == "A Field Guide to Tides.pdf")
        try scene.snapshot("resume")
        #expect(resume.accessibilityPerformPress?() == true)
        try await scene.settle { scene.reader.display.reading?.document == selected }
        #expect(scene.reader.display.reading?.anchor.page == 1)
        #expect(scene.reader.display.progress.status == .saved)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneContinueReadingShowsRelinkAndEveryVisibleRecordInsideTheMinimumWindow() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(root: directory.appending(component: "library"), scope: .ordinary)
    let setup = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    for name in ["Harbors", "Winter tides", "By the ocean", "Gauges"] {
        let file = directory.appending(component: name + ".pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        await setup.openFile(file).value
        await setup.remember()?.value
        try FileManager.default.removeItem(at: file)
    }
    let missing = try #require(setup.display.progress.document)
    setup.close()
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, store: store)
        defer { scene.close() }
        try await scene.settle { scene.element("resume.file.3") != nil }
        await scene.reader.reopenLocal(missing).value
        try await scene.settle { scene.element("open.problem") != nil }
        try scene.snapshot("relocate")
        let available = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
        #expect(scene.view.bounds.size == NSSize(width: 480, height: 420))
        for id in ["open.relink", "open.retry", "open.dismiss", "welcome.open", "resume.file.3"] {
            let item = try #require(scene.element(id))
            #expect(item.accessibilityRole?() == .button)
            let bounds = try #require(item.accessibilityFrame?())
            #expect(available.contains(bounds))
        }
        let locate = try #require(scene.element("open.relink"))
        #expect(locate.accessibilityLabel?() == "Locate PDF…")
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLibraryOffersEverySavedFileInBothAppearances() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(root: directory.appending(component: "library"), scope: .ordinary)
    let setup = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    for name in [
        "A guide to tides and tide tables for the complete western coastline of Sweden",
        "Harbor maps", "Årets sista resa", "The wind at sea", "A Field Guide to Tides",
    ] {
        let file = directory.appending(component: name + ".pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        await setup.openFile(file).value
        await setup.remember()?.value
    }
    setup.close()
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, store: store)
        defer { scene.close() }
        try await scene.settle { scene.element("resume.file.3") != nil }
        let all = try #require(scene.element("resume.all"))
        #expect(all.accessibilityRole?() == .button)
        try scene.snapshot("resume-all")
        try #require(all.accessibilityPerformPress?() == true)
        try await scene.settle { scene.element("library.done") != nil }
        let done = try #require(scene.element("library.done"))
        #expect(done.accessibilityLabel?() == "Done")
        try scene.snapshot("library")
        try #require(done.accessibilityPerformPress?() == true)
        try await scene.settle { scene.element("resume.file.3") != nil }
        #expect(scene.element("library.done") == nil)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLibraryRetriesStorageAndKeepsItsHeaderFixed() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    for dark in [false, true] {
        let root = directory.appending(component: UUID().uuidString)
        try Data([1]).write(to: root)
        let store = LibraryStore(root: root, scope: .ordinary)
        let scene = OrdinaryScene(dark: dark, store: store)
        defer { scene.close() }
        try await scene.settle { scene.element("save.retry") != nil && scene.reader.filesUnavailable }
        scene.reader.showLibrary()
        try await scene.settle { scene.element("library.retry") != nil }
        let top = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil)).maxY
        let heading = try #require(scene.element("library.title")?.accessibilityFrame?())
        #expect(top - heading.maxY < 30)
        for source in LibrarySource.allCases {
            #expect(scene.reader.library.count(source) == nil)
            #expect(scene.documentValue("library.filter.\(source.rawValue)") == "Unavailable")
        }
        try scene.snapshot("library-unavailable")
        let retry = try #require(scene.element("library.retry"))
        try FileManager.default.removeItem(at: root)
        try #require(retry.accessibilityPerformPress?() == true)
        try await scene.settle { !scene.reader.filesUnavailable && scene.element("library.retry") == nil }
        #expect(scene.element("library.empty") != nil)
        #expect(scene.element("library.title")?.accessibilityFrame?() == heading)
        try scene.checkVisibleButtons(["library.open", "library.link"])
        try scene.snapshot("library-empty")
        let done = try #require(scene.element("library.done"))
        try #require(done.accessibilityPerformPress?() == true)
        try await scene.settle { scene.element("welcome.open") != nil }
        #expect(scene.element("save.retry") == nil)
    }
}
