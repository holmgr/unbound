import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

@Test(.hostedScene, arguments: [false, true]) @MainActor
func readingControlsStayVisibleWhenTheWindowNarrows(increasedRTL: Bool) async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    let file = root.appending(component: String(repeating: "A Field Guide to Tides ", count: 5) + ".pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let store = LibraryStore(root: root.appending(component: "library"), scope: .ordinary)
    for dark in [false, true] {
        let scene = OrdinaryScene(
            dark: dark, width: 880, store: store, increased: increasedRTL, toolbar: true,
            rightToLeft: increasedRTL)
        defer { scene.close() }
        scene.window.styleMask.formUnion([.closable, .miniaturizable])
        await scene.reader.openFile(file).value
        try await scene.settle { scene.window.title == file.lastPathComponent }
        for width in [480, 880, 1200] {
            let size = NSSize(width: width, height: width == 480 ? 420 : 720)
            scene.window.setContentSize(size)
            try await scene.settle { scene.view.bounds.size == size }
            for mode in [ReadingMode.reader, .original] {
                try await scene.reader.display.go(to: 1, mode: mode)
                try await scene.settle {
                    if mode == .original { return scene.child(OriginalReader.self)?.pageIndex == 1 }
                    return scene.child(NativeReader.self)?.selectionStart?.page == 1
                }
                if width == 480 {
                    let picker = try #require(scene.child(NSSegmentedControl.self))
                    #expect(picker.segmentCount == 2 && picker.selectedSegment == (mode == .reader ? 0 : 1))
                    #expect(!picker.visibleRect.isEmpty)
                }
                let prefix = increasedRTL ? "rtl-increased" : "controls"
                try scene.snapshotWindow("\(prefix)-\(mode)-\(width)")
                for id in [
                    "page.previous", "page.current", "page.next", "toolbar.find", "toolbar.typography",
                ] {
                    let control = try #require(scene.element(id, windowRoot: true))
                    let frame = try #require(control.accessibilityFrame?())
                    #expect(!frame.isEmpty && scene.window.frame.contains(frame))
                }
            }
        }
    }
}

@Test(.hostedScene) @MainActor
func compactControlsRouteInputToTheReader() async throws {
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary))
    try await reader.session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await reader.display.presentCurrent()
    let reading = try #require(reader.display.reading)
    var appearanceRequested = false
    var request: ReadingJump?
    // Observe the request without displaying a popover outside the offscreen host.
    let appearance = Binding(get: { false }, set: { appearanceRequested = $0 })
    let host = ShieldedHost(dark: false) {
        CompactReadingControls(reader: reader, reading: reading, showingAppearance: appearance) {
            request = $0
        }
    }
    defer {
        reader.close()
        host.window.close()
    }
    try await host.settle { host.element("page.next") != nil }
    try #require(host.press("page.next"))
    guard case .page(1) = request else {
        Issue.record("Next should request the second page")
        return
    }
    let picker = try #require(host.child(NSSegmentedControl.self))
    try #require(picker.isEnabled && picker.isEnabled(forSegment: 1))
    picker.selectedSegment = 1
    try #require(picker.sendAction(picker.action, to: picker.target))
    guard case .mode(.original) = request else {
        Issue.record("Original should request a mode switch")
        return
    }
    try #require(host.press("toolbar.typography"))
    #expect(appearanceRequested)
    try #require(host.press("toolbar.find"))
    #expect(reader.finder.focus != nil)
}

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

    #expect(control("toolbar.bookmarks") == nil)
    reader.showLibrary()
    try await scene.settle { control("library.done") != nil && control("page.current") == nil }
    #expect(control("toolbar.find") == nil)
    try await scene.settle {
        (scene.window.firstResponder as? NSButton)?.accessibilityIdentifier() == "library.done"
    }
    try scene.pressLibraryKey(.escape)
    try await scene.settle { reader.libraryID == nil && control("page.current") != nil }
    try await scene.settle { control("toolbar.find") != nil }
    #expect(reader.display.reading?.anchor.page == 3)
}

@Test(.hostedScene) @MainActor
func ordinarySceneRecoveryMovesFocusToRetryAndBackToThePassage() async throws {
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary))
    let scene = ShieldedHost(dark: true, width: 840, height: 680) {
        ReaderScene(reader: reader).buttonStyle(KeyboardButtonStyle())
    }
    defer {
        reader.close()
        scene.window.close()
    }
    try await reader.session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await reader.display.presentCurrent()
    try await scene.settle {
        let passage = scene.window.firstResponder as? NSTextView
        return (passage?.enclosingScrollView as? NativeReader)?.selectionStart != nil
    }
    let passage = try #require(scene.window.firstResponder as? NSTextView)
    let missing = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString + ".pdf")
    await reader.openFile(missing).value
    try #require(reader.problem == .missing && reader.canRetry)
    try await scene.settle { scene.element("open.retry")?.isAccessibilityEnabled?() == true }
    try await scene.settle { scene.element("open.retry")?.isAccessibilityFocused?() == true }
    #expect(scene.element("open.choose")?.accessibilityLabel?() == "Open PDF…")
    #expect(scene.window.firstResponder !== passage)
    try #require(scene.element("open.dismiss")?.accessibilityPerformPress?() == true)
    try await scene.settle { scene.window.firstResponder === passage && reader.problem == nil }
}

// Ordinary buttons can be excluded from keyboard navigation by the Mac's
// settings. Make them eligible in this host without choosing the focus target.
// The scene still has to request focus and bind it to the correct button.
private struct KeyboardButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).buttonStyle(.automatic).focusable(true, interactions: .edit)
    }
}
