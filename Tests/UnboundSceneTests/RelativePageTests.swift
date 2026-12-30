import AppKit
import PDFKit
import Testing
import UnboundFixtures
import UnboundRendering

@testable import UnboundCore
@testable import UnboundViews

extension OrdinaryScene {
    fileprivate func pageCounter() -> String? {
        let value: Any? = element("page.current", windowRoot: true)?.accessibilityValue?()
        return value as? String
    }
}

@Test(.hostedScene, arguments: [1040, 580], [-1, 1]) @MainActor
func relativeNavigationStartsFromTheVisibleOriginalPage(width: Int, step: Int) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Guide.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let root = directory.appending(component: "library")
    let store = LibraryStore(root: root, scope: .ordinary)
    let scene = OrdinaryScene(dark: false, width: CGFloat(width), height: 632, store: store, toolbar: true)
    defer { scene.close() }
    let reader = scene.reader
    func control(_ id: String) -> AnyObject? { scene.element(id, windowRoot: true) }
    await reader.openFile(file).value
    try await reader.display.go(to: 1, mode: .original)
    await reader.remember()?.value
    let document = try #require(reader.rememberedDocument)
    try await scene.settle {
        scene.child(OriginalReader.self)?.pageIndex == 1 && scene.pageCounter() == "2 of 4"
            && control("file.saved") != nil
    }
    reader.checkFocus { true }
    let original = try #require(scene.child(OriginalReader.self))
    let pdf = try #require(scene.child(PDFView.self))
    let third = try #require(pdf.document?.page(at: 2))
    let focus = try #require(reader.display.focus)
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        pdf.go(to: third)
        try await scene.settle { original.pageIndex == 2 && control("file.saving") != nil }
        try #require(reader.display.hasPendingOriginalPosition)
        #expect(try reader.session.perform(.read).anchor.page == 1)
        #expect(scene.pageCounter() == "3 of 4")
        let button = step > 0 ? "page.next" : "page.previous"
        try #require(control(button)?.accessibilityPerformPress?() == true)
    }
    try await scene.settle {
        guard let page = reader.display.reading?.anchor.page else { return false }
        return reader.display.focus?.id != focus.id && !reader.display.hasPendingOriginalPosition
            && original.pageIndex == page && scene.pageCounter() == "\(page + 1) of 4"
    }
    try #require(await reader.finishWrites())
    let expected = 2 + step
    #expect(original.pageIndex == expected)
    #expect(scene.pageCounter() == "\(expected + 1) of 4")
    let fresh = WindowSession(scope: .ordinary)
    defer { fresh.close() }
    let restored = try await fresh.reopenLocal(
        document, from: LibraryStore(root: root, scope: .ordinary), using: LocalFiles())
    #expect(restored.anchor.page == expected)
}

@Test(.hostedScene) @MainActor
func originalPageControlsFollowTheCenterThroughCancellationFailureAndAcceptance() async throws {
    let scene = OrdinaryScene(dark: true, width: 1040, toolbar: true)
    defer { scene.close() }
    let display = scene.reader.display
    try await display.session.open(OpenPDF(data: ReferenceManual.pdf(.original), mode: .original))
    try await display.presentCurrent()
    func checkPage(_ index: Int) async throws {
        try await scene.settle {
            scene.pageCounter() == "\(index + 1) of 4"
                && scene.element("page.previous", windowRoot: true)?.isAccessibilityEnabled?() == (index > 0)
                && scene.element("page.next", windowRoot: true)?.isAccessibilityEnabled?() == (index < 3)
        }
    }
    try await checkPage(0)
    let pdf = try #require(scene.child(PDFView.self))
    let start = try #require(pdf.document?.page(at: 0))
    let end = try #require(pdf.document?.page(at: 3))
    let focus = try #require(display.focus)
    let selection = try #require(try await display.session.find("station log")).position
    try #require(selection.page == 3)
    var failed = false
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        // A selection can arrive before the center moves. Only the center
        // changes the counter while that same selection is still mapping.
        try display.selectInOriginal(selection, from: focus) { _ in Issue.record("Cancelled selection") }
        try #require(display.hasPendingOriginalPosition && display.visiblePage == 0)
        pdf.go(to: end)
        try #require(scene.child(OriginalReader.self)?.pageIndex == 3 && display.hasPendingOriginalPosition)
        try await checkPage(3)
        pdf.go(to: start)
        try #require(!display.hasPendingOriginalPosition)
        try await checkPage(0)
        // Simulate a reported center whose source position fails to map.
        display.observeOriginalPage(SourcePosition(page: 3, offset: -1), from: focus) { failed = true }
        try await checkPage(3)
        #expect(display.reading?.anchor.page == 0)
    }
    await display.waitForOriginalPosition()
    #expect(failed && display.reading?.anchor.page == 0)
    try await checkPage(0)
    pdf.go(to: end)
    await display.waitForOriginalPosition()
    #expect(display.reading?.anchor.page == 3)
    try await checkPage(3)
    try await display.setMode(.reader)
    try await checkPage(3)
}

@Test(.hostedScene, arguments: [1, 3]) @MainActor
func originalPageCommandUsesTheLatestCenterBeforeRedraw(center: Int) async throws {
    let scene = OrdinaryScene(dark: false, width: 1040, toolbar: true)
    defer { scene.close() }
    let display = scene.reader.display
    try await display.session.open(OpenPDF(data: ReferenceManual.pdf(.original), mode: .original))
    try await display.presentCurrent()
    try await scene.settle {
        scene.child(OriginalReader.self)?.pageIndex == 0 && scene.pageCounter() == "1 of 4"
    }
    let pdf = try #require(scene.child(PDFView.self))
    let page = try #require(pdf.document?.page(at: center))
    let next = try #require(scene.element("page.next", windowRoot: true))
    let focus = try #require(display.focus)
    // Keep the Go menu actions from the first page, just like the toolbar button.
    var destinations: [Int] = []
    let commands = PageNavigation(display: display) {
        if case .page(let page) = $0 { destinations.append(page) }
    }
    #expect(commands.destination(.previous) == nil)
    pdf.go(to: page)
    try #require(display.hasPendingOriginalPosition)
    commands.turn(.previous)
    commands.turn(.next)
    #expect(destinations == (center == 3 ? [2] : [0, 2]))
    try #require(next.accessibilityPerformPress?() == true)
    // At the last page an obsolete enabled button must leave the turn alone.
    await display.waitForOriginalPosition()
    try await scene.settle {
        (center == 3 || display.focus?.id != focus.id)
            && scene.child(OriginalReader.self)?.pageIndex == display.reading?.anchor.page
    }
    #expect(display.reading?.anchor.page == min(center + 1, 3))
    #expect((display.focus?.id == focus.id) == (center == 3))
}
