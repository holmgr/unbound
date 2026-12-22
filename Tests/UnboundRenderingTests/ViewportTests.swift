import AppKit
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@MainActor
private func visibleLine(_ reader: NativeReader, position: SourcePosition, flow: ReadingFlow) throws
    -> CGFloat
{
    let index = try #require(flow.offset(for: position))
    let window = try #require(reader.window)
    let rect = reader.text.firstRect(
        forCharacterRange: NSRange(location: index, length: 1), actualRange: nil)
    let local = reader.text.convert(window.convertFromScreen(rect), from: nil)
    #expect(local.intersects(reader.text.visibleRect))
    return local.minY - reader.text.visibleRect.minY
}

@Test @MainActor
func revealingAReferenceUsesTextKitTwoAndReportsAVisibleSourceLineWithoutSelectingText() async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    let reading = try await owner.open(OpenPDF(data: ScaleManual.text()))
    let reader = NativeReader(frame: NSRect(x: 0, y: 0, width: 840, height: 610), owner: owner)
    let host = NSWindow(contentRect: reader.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    host.isReleasedWhenClosed = false
    host.contentView = reader
    defer {
        owner.close()
        host.close()
    }
    let slice = try await owner.slice(pages: 0..<8, for: reading.revision)
    try reader.display(slice, scheme: .dark, increasedContrast: false)
    let flow = try owner.read(slice)
    let anchor = try #require(
        flow.items.first(where: { $0.block?.text.hasPrefix("Record 37.") == true })?.block?.id)
    try reader.reveal(anchor, distanceFromTop: 76)
    reader.layoutSubtreeIfNeeded()
    let y = try visibleLine(reader, position: anchor, flow: flow)
    #expect(abs(y - 76) <= 3)
    let current = try #require(reader.visiblePosition)
    #expect(current.page == anchor.page)
    let currentY = try visibleLine(reader, position: current, flow: flow)
    #expect((-40...90).contains(currentY))
    #expect(reader.text.selectedRange().length == 0)
    #expect(reader.isUsingTextKit2)
    #expect(throws: ReadingError.invalidPosition) {
        try reader.reveal(SourcePosition(page: 38, offset: 0))
    }
    #expect(throws: ReadingError.invalidPosition) {
        try reader.reveal(anchor, distanceFromTop: .infinity)
    }
    owner.close()
    #expect(reader.visiblePosition == nil)
    #expect(throws: ReadingError.closed) { try reader.reveal(anchor) }
}
