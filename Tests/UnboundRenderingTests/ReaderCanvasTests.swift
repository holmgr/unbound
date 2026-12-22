import AppKit
import PDFKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@MainActor
private func child<T: NSView>(of type: T.Type, in view: NSView) -> T? {
    if let match = view as? T { return match }
    for subview in view.subviews {
        if let match = child(of: type, in: subview) { return match }
    }
    return nil
}

@Test @MainActor
func hostedCanvasDisplaysTheCurrentReadingInEitherModeAndClearsOnClose() async throws {
    _ = NSApplication.shared
    let frame = CGRect(x: 0, y: 0, width: 820, height: 720)
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isRestorable = false
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let owner = WindowSession(scope: .ordinary)
    let display = ReadingPresentation(session: owner)
    var failures = 0
    var requestedPage: Int?
    let view = ReaderCanvas(
        display: display, dimOriginal: false, onOriginal: { requestedPage = $0 },
        onFailure: { failures += 1 })
    let host = NSHostingView(rootView: view.preferredColorScheme(.dark))
    host.frame = frame
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = host
    func settle(until ready: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        repeat {
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            if ready() { return }
            try await Task.sleep(for: .milliseconds(16))
        } while ContinuousClock.now < deadline
        Issue.record("The hosted reading view did not settle")
        throw ReadingError.stale
    }
    host.layoutSubtreeIfNeeded()
    #expect(!host.bounds.isEmpty)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    try await settle {
        child(of: NativeReader.self, in: host)?.text.string.contains("Keeping a notebook") == true
    }
    let reader = try #require(child(of: NativeReader.self, in: host))
    #expect(reader.frame.size == frame.size)
    #expect(reader.isUsingTextKit2)
    #expect(reader.text.string.contains("A Field Guide to Tides"))
    #expect(reader.text.string.contains("Keeping a notebook"))
    #expect(reader.text.backgroundColor.usingColorSpace(.sRGB)?.brightnessComponent ?? 1 < 0.26)
    let hit = try #require(try await owner.find("Compare the two readings"))
    try await display.visit(hit)
    try await settle { reader.selectionStart == hit.position }
    #expect(reader.selectionStart == hit.position)
    #expect(reader.text.selectedRange().length == hit.utf16Count)
    let slice = try #require(display.slice)
    let link = try #require(try owner.read(slice).items.first { $0.warning == .graphics })
    let index = link.range.location
    try #require(index < reader.text.string.utf16.count)
    let value = try #require(reader.text.textStorage?.attribute(.link, at: index, effectiveRange: nil))
    reader.text.clicked(onLink: value, at: index)
    let destination = try #require(requestedPage)
    #expect(destination == 2)
    try await display.go(to: destination, mode: .original)
    try await settle {
        child(of: OriginalReader.self, in: host)?.pageIndex == 2 && reader.text.string.isEmpty
    }
    let original = try #require(child(of: OriginalReader.self, in: host))
    #expect(original.pageIndex == 2)
    #expect(reader.text.string.isEmpty)
    owner.close()
    #expect(original.pageIndex == nil)
    #expect(failures == 0)
}
