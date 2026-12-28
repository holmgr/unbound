import AppKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@MainActor private func press(_ id: String, in scene: OrdinaryScene) throws {
    let button = try #require(scene.element(id))
    #expect(button.accessibilityRole?() == .button)
    let available = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
    let frame = try #require(button.accessibilityFrame?())
    #expect(available.contains(frame))
    #expect(button.accessibilityPerformPress?() == true)
}

@Test(.hostedScene) @MainActor
func ordinarySceneUpdateKeepsTheViewportAndOffersExplicitChoicesInBothAppearances() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Guide.pdf")
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420)
        defer { scene.close() }
        try ReferenceManual.pdf(.original).write(to: file)
        await scene.reader.openFile(file).value
        try await scene.reader.display.go(to: 1)
        try await scene.settle { scene.child(NativeReader.self)?.selectionStart?.page == 1 }
        let anchor = scene.reader.display.reading?.anchor
        let view = try #require(scene.child(NativeReader.self))
        let visible = try #require(view.visiblePosition)
        let top = view.convert(view.bounds, to: nil).maxY
        let first = try #require(scene.reader.display.reading?.revision)
        try ReferenceManual.pdf(.inserted).write(to: file, options: .atomic)
        await scene.reader.changes.check()?.value
        try await scene.settle { scene.element("change.view") != nil }
        try scene.snapshot("update")
        #expect(scene.reader.display.reading?.anchor == anchor)
        #expect(scene.child(NativeReader.self)?.visiblePosition == visible)
        #expect(view.convert(view.bounds, to: nil).maxY == top)
        try press("change.later", in: scene)
        try await scene.settle { scene.element("change.view") == nil }
        #expect(scene.reader.display.reading?.revision == first)
        #expect(scene.reader.changes.notice == .later)
        try scene.checkVisibleButtons(["change.deferred"])
        #expect(scene.child(NativeReader.self)?.visiblePosition == visible)
        try scene.snapshot("update-deferred")
        try ReferenceManual.pdf(.duplicated).write(to: file, options: .atomic)
        await scene.reader.changes.check()?.value
        try await scene.settle { scene.element("change.view") != nil }
        try press("change.view", in: scene)
        try await scene.settle { scene.element("change.match.1") != nil }
        #expect(scene.reader.display.reading?.revision == first)
        try scene.snapshot("matches")
        try press("change.match.1", in: scene)
        try await scene.settle {
            scene.reader.display.reading?.anchor.page == 2 && scene.reader.changes.isMonitoring
        }
        #expect(scene.reader.display.reading?.revision != first)
        #expect(scene.reader.changes.notice == .none)
        #expect(!scene.reader.isOpening && scene.reader.problem == nil)
        #expect(scene.reader.display.progress.status == .inactive)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneUpdateExplainsADeletedFileAndRelinksTheActiveWindow() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let bytes = ReferenceManual.pdf(.original)
    for dark in [false, true] {
        let store = LibraryStore(root: directory.appending(component: UUID().uuidString), scope: .ordinary)
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, store: store)
        defer { scene.close() }
        let file = directory.appending(component: UUID().uuidString + ".pdf")
        let chosen = directory.appending(component: UUID().uuidString + ".pdf")
        try bytes.write(to: file)
        await scene.reader.openFile(file).value
        try await scene.reader.display.go(to: 1)
        await scene.reader.remember()?.value
        let doc = try #require(scene.reader.display.progress.document)
        try FileManager.default.removeItem(at: file)
        await scene.reader.changes.check()?.value
        try await scene.settle { scene.element("change.locate") != nil }
        try scene.snapshot("deleted")
        #expect(scene.reader.display.reading?.anchor.page == 1)
        #expect(scene.reader.relinkTarget == doc)
        try bytes.write(to: chosen)
        await scene.reader.relink(doc, to: chosen)?.value
        try await scene.settle { scene.element("change.locate") == nil }
        #expect(scene.reader.display.fileName == chosen.lastPathComponent)
        #expect(scene.reader.display.reading?.anchor.page == 1)
        #expect(scene.reader.display.progress.document == doc)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneUpdateOffersTheBeginningWhenThePassageIsGone() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420)
        defer { scene.close() }
        let file = directory.appending(component: UUID().uuidString + ".pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        await scene.reader.openFile(file).value
        try await scene.reader.display.go(to: 1)
        let first = try #require(scene.reader.display.reading?.revision)
        try Data([0]).write(to: file, options: .atomic)
        await scene.reader.changes.check()?.value
        try await scene.settle { scene.element("change.retry") != nil }
        try scene.snapshot("invalid-change")
        try ReferenceManual.pdf(.deleted).write(to: file, options: .atomic)
        try press("change.retry", in: scene)
        try await scene.settle { scene.element("change.view") != nil }
        try press("change.view", in: scene)
        try await scene.settle { scene.element("change.beginning") != nil }
        try scene.snapshot("missing-passage")
        #expect(scene.reader.display.reading?.revision == first)
        try press("change.beginning", in: scene)
        try await scene.settle {
            scene.reader.display.reading?.anchor.page == 0 && scene.reader.changes.isMonitoring
        }
        #expect(scene.reader.display.reading?.revision != first)
    }
}
