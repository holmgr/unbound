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

@Test @MainActor
func reflowPreservesTheCurrentLineAcrossNeighborExtractionStyleAndResize() async throws {
    _ = NSApplication.shared
    try await checkReflow(in: NSWindow.self)
    try await checkReflow(in: SingleScaleWindow.self, simulatedScale: 1)
    try await checkReflow(in: DoubleScaleWindow.self, simulatedScale: 2)
}

// Keep the original, unmodified resize sequence on the actual display. Run
// independent controls at both pixel grids with an extra TextKit viewport pass.
private final class SingleScaleWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 1 }
}

private final class DoubleScaleWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
}

@MainActor
private func checkReflow(in window: NSWindow.Type, simulatedScale: CGFloat? = nil) async throws {
    let owner = WindowSession(scope: .ordinary)
    let reading = try await owner.open(OpenPDF(data: ScaleManual.text()))
    let reader = NativeReader(frame: NSRect(x: 0, y: 0, width: 900, height: 640), owner: owner)
    let host = window.init(
        contentRect: reader.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    host.isReleasedWhenClosed = false
    host.contentView = reader
    defer {
        owner.close()
        host.close()
    }
    if let simulatedScale {
        let pixelGrid = reader.text.convertToBacking(CGRect(x: 0, y: 0, width: 1, height: 1))
        try #require(pixelGrid.width == simulatedScale)
    }
    let middle = try await owner.slice(pages: 4..<8, for: reading.revision)
    try reader.display(middle, scheme: .light, increasedContrast: false)
    let flow = try owner.read(middle)
    let anchor = try #require(
        flow.items.first(where: { $0.block?.text.hasPrefix("Record 39.") == true })?.block?.id)
    try reader.reveal(anchor, distanceFromTop: 16)
    let start = reader.visiblePosition
    let initial = try #require(start)
    #expect(initial.page == 5)
    let baseline = try visibleLine(reader, position: initial, flow: flow)
    let around = try await owner.slice(pages: 1..<11, for: reading.revision)
    try reader.display(around, scheme: .light, increasedContrast: false)
    let completed = try owner.read(around)
    let expanded = try visibleLine(reader, position: initial, flow: completed)
    #expect(abs(expanded - baseline) < 3)
    var style = reading.style
    style.pointSize = 25
    style.measure = 570
    style.lineHeight = 1.8
    try owner.perform(.style(style))
    try reader.display(around, scheme: .dark, increasedContrast: true)
    let styled = try visibleLine(reader, position: initial, flow: completed)
    #expect(abs(styled - baseline) < 4)
    for width: CGFloat in [500, 1010] {
        host.setContentSize(NSSize(width: width, height: 590))
        reader.layoutSubtreeIfNeeded()
        let resized = try visibleLine(reader, position: initial, flow: completed)
        let distance = abs(resized - baseline)
        let points = String(format: "%.3f", Double(distance))
        print("Reflow \(Int(host.backingScaleFactor))x width \(Int(width)) delta \(points) pt")
        #expect(distance < 4)
        if let simulatedScale {
            let layout = try #require(reader.text.textLayoutManager)
            layout.textViewportLayoutController.layoutViewport()
            reader.layoutSubtreeIfNeeded()
            let refined = try visibleLine(reader, position: initial, flow: completed)
            let after = abs(refined - baseline)
            let value = String(format: "%.3f", Double(after))
            print("Reflow \(Int(simulatedScale))x width \(Int(width)) refined \(value) pt")
            #expect(after < 4)
        }
    }
    #expect(reader.isUsingTextKit2)
    #expect(reader.text.selectedRange().length == 0)
}

@Test @MainActor
func theTopInsetReportsTheFirstSourcePositionOfTheCurrentSlice() async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    let reading = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let reader = NativeReader(frame: NSRect(x: 0, y: 0, width: 880, height: 640), owner: owner)
    let host = NSWindow(contentRect: reader.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    host.isReleasedWhenClosed = false
    host.contentView = reader
    defer {
        owner.close()
        host.close()
    }
    for lower in [0, 1] {
        let slice = try await owner.slice(pages: lower..<4, for: reading.revision)
        try reader.display(slice, scheme: .dark, increasedContrast: false)
        let flow = try owner.read(slice)
        let first = try #require(flow.position(at: 0))
        let last = try #require(flow.items.last?.block?.id)
        try reader.reveal(last)
        #expect(reader.contentView.bounds.minY > 50)
        var observed: SourcePosition?
        reader.onPosition = { observed = $0 }
        reader.text.scrollToBeginningOfDocument(nil)
        reader.layoutSubtreeIfNeeded()
        #expect(reader.visiblePosition == first)
        #expect(observed == first)
        // AppKit aligns keyboard scrolls to the device pixel. Also exercise an
        // exact zero origin and a partially scrolled inset.
        reader.contentView.setBoundsOrigin(.zero)
        #expect(reader.contentView.bounds.minY == 0)
        #expect(reader.visiblePosition == first)
        #expect(observed == first)
        reader.contentView.scroll(to: NSPoint(x: 0, y: 12))
        #expect(reader.visiblePosition == first)
        #expect(observed == first)
        reader.onPosition = nil
    }
}
