import AppKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@Test(.hostedScene) @MainActor
func ordinarySceneToolbarNavigatesBetweenPagesAndHidesWhenCovered() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    let file = root.appending(component: "Guide.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let store = LibraryStore(root: root.appending(component: "library"), scope: .ordinary)
    let scene = OrdinaryScene(dark: false, width: 1200, store: store, toolbar: true)
    defer { scene.close() }
    let reader = scene.reader
    func control(_ id: String) -> AnyObject? { scene.element(id, windowRoot: true) }

    try await scene.settle { scene.element("welcome.open") != nil }
    #expect(control("toolbar.find") == nil)
    await reader.openFile(file).value
    try await scene.settle { control("page.current") != nil }
    #expect(control("page.previous")?.isAccessibilityEnabled?() == false)
    #expect(control("toolbar.open") != nil)
    let firstPage: Any? = control("page.current")?.accessibilityValue?()
    #expect(firstPage as? String == "1 of 4")
    #expect(control("toolbar.find") != nil)
    #expect(control("toolbar.contents") != nil)
    #expect(control("toolbar.typography") != nil)
    try #require(control("page.next")?.accessibilityPerformPress?() == true)
    try await scene.settle {
        let page: Any? = control("page.current")?.accessibilityValue?()
        return reader.display.reading?.anchor.page == 1 && page as? String == "2 of 4"
    }
    #expect(control("page.previous")?.isAccessibilityEnabled?() == true)
    try #require(control("page.previous")?.accessibilityPerformPress?() == true)
    try await scene.settle { reader.display.reading?.anchor.page == 0 }
    try await reader.display.go(to: 3)
    try await scene.settle { control("page.next")?.isAccessibilityEnabled?() == false }

    #expect(control("toolbar.bookmarks")?.isAccessibilityEnabled?() == true)
    // The native toolbar item can report false even when it opens the panel.
    _ = control("toolbar.bookmarks")?.accessibilityPerformPress?()
    try await scene.settle { scene.element("bookmarks.done") != nil && control("page.current") == nil }
    #expect(control("toolbar.find") == nil)
    try #require(scene.element("bookmarks.done")?.accessibilityPerformPress?() == true)
    try await scene.settle { control("toolbar.find") != nil }
    #expect(reader.display.reading?.anchor.page == 3)
}

@Test(.hostedScene) @MainActor
func ordinarySceneRecoveryMovesFocusToRetryAndBackToThePassage() async throws {
    let scene = OrdinaryScene(dark: true)
    defer { scene.close() }
    let reader = scene.reader
    try await reader.session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await reader.display.presentCurrent()
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart != nil }
    let passage = try #require(scene.child(NSTextView.self))
    try #require(scene.window.makeFirstResponder(passage))
    let missing = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString + ".pdf")
    await reader.openFile(missing).value
    try await scene.settle { scene.element("open.retry")?.isAccessibilityFocused?() == true }
    try #require(scene.element("open.dismiss")?.accessibilityPerformPress?() == true)
    try await scene.settle { scene.window.firstResponder === passage && reader.problem == nil }
}
