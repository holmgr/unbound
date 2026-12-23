import AppKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

@Test(.hostedScene, arguments: [ReadingMode.reader, .original]) @MainActor
func ordinarySceneHidesTheAppKitReaderWhileCoveredAndPreservesItsSelection(mode: ReadingMode) async throws {
    let fixture = try await PublisherScene(
        dark: true,
        replies: [
            .init(200, body: ReferenceManual.pdf(.original))
        ])
    defer { fixture.close() }
    let scene = fixture.scene
    let reader = fixture.reader
    try await fixture.open()
    try await reader.display.go(to: 1, mode: mode)
    try await scene.settle {
        if mode == .original { return scene.child(OriginalReader.self)?.pageIndex == 1 }
        return scene.child(NativeReader.self)?.selectionStart?.page == 1
    }
    let area: NSView
    if mode == .original {
        area = try #require(scene.child(OriginalReader.self))
    } else {
        area = try #require(scene.child(NativeReader.self))
    }
    let passage = (area as? NativeReader)?.documentView as? NSTextView
    if let passage {
        passage.setSelectedRange(NSRange(location: 12, length: 8))
        #expect(passage.accessibilityValue() != nil)
    }
    let focus = try #require(reader.display.focus)
    let anchor = try #require(reader.display.reading?.anchor)
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    try await scene.settle { scene.element("library.done") != nil }
    #expect(area.isHiddenOrHasHiddenAncestor)
    if let passage { #expect(passage.accessibilityValue() == nil) }
    try #require(reader.dismissLibrary(token))
    try await scene.settle { scene.element("link.status") != nil }
    #expect(area.window === scene.window && !area.isHiddenOrHasHiddenAncestor)
    if let passage {
        #expect(passage.accessibilityValue() != nil)
        #expect(passage.selectedRange() == NSRange(location: 12, length: 8))
    }
    #expect(reader.display.focus?.id == focus.id && reader.display.reading?.anchor == anchor)
    #expect(reader.display.reading?.mode == mode)
}
