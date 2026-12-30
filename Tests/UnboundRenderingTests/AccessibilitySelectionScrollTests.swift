import AppKit
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@Test(.readerFixture) @MainActor
func revealingAnAccessibilitySelectionStillAllowsTheNextScrollToMoveTheReader() async throws {
    _ = NSApplication.shared
    let session = WindowSession(scope: .ordinary)
    let reader = NativeReader(frame: NSRect(x: 0, y: 0, width: 820, height: 480), owner: session)
    let window = NSWindow(
        contentRect: reader.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isRestorable = false
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer {
        session.close()
        window.close()
    }
    let reading = try await session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let slice = try await session.slice(pages: 0..<4, for: reading.revision)
    try reader.display(slice, scheme: .light, increasedContrast: false)
    try reader.reveal(reading.anchor)
    let text = reader.text
    let phrase = "the two readings"
    let target = try #require(try await session.find(phrase)).position
    let range = (text.string as NSString).range(of: phrase)
    try #require(range.location != NSNotFound)
    let start = reader.contentView.bounds.origin
    var selections = [SourcePosition]()
    var scrolls = [SourcePosition]()
    var viewportChanged = false
    reader.onSelection = { selections.append($0) }
    reader.onPosition = { scrolls.append($0) }
    reader.onViewportChange = { viewportChanged = true }

    text.setAccessibilitySelectedTextRange(range)
    try #require(reader.contentView.bounds.origin != start && reader.visiblePosition != target)
    #expect(viewportChanged && selections == [target])
    #expect(scrolls.isEmpty)

    // No yield between selection and scrolling. A duplicate notification must
    // not promote the old selection over the reader's new position.
    text.scrollToBeginningOfDocument(nil)
    let first = try #require(reader.visiblePosition)
    NotificationCenter.default.post(name: NSTextView.didChangeSelectionNotification, object: text)
    #expect(first.page == 0 && scrolls.last == first && selections == [target])
    #expect(text.selectedRange() == range)

    // Changing only the length is a new selection. An explicit accessibility
    // scroll can still move away from it without changing the selection.
    scrolls.removeAll()
    text.setAccessibilitySelectedTextRange(NSRange(location: range.location, length: 1))
    #expect(scrolls.isEmpty && selections == [target, target])
    text.setAccessibilityVisibleCharacterRange(NSRange(location: 0, length: 1))
    #expect(scrolls.last == first && reader.visiblePosition == first)
    #expect(reader.selectionStart == target)

    // Revealing a caret has no selected passage to take precedence over scrolling.
    scrolls.removeAll()
    text.setAccessibilitySelectedTextRange(NSRange(location: range.location, length: 0))
    let visible = try #require(reader.visiblePosition)
    #expect(visible != first && scrolls.last == visible && selections == [target, target])
}
