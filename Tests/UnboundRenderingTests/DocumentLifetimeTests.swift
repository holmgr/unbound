import AppKit
import PDFKit
import Testing
import UnboundCore
import UnboundRendering
import os

@testable import UnboundFixtures

private final class ByteLifetime: Sendable {
    private let outstanding = OSAllocatedUnfairLock(initialState: 0)
    var count: Int { outstanding.withLock { $0 } }

    func tracked() -> Data {
        var page = ProofPage()
        page.line("Draw the chart.", y: 680)
        let bytes = SyntheticPDF.render([page], charts: true)
        let copy = UnsafeMutableRawPointer.allocate(byteCount: bytes.count, alignment: 16)
        bytes.copyBytes(to: copy.assumingMemoryBound(to: UInt8.self), count: bytes.count)
        outstanding.withLock { $0 += 1 }
        return Data(
            bytesNoCopy: copy, count: bytes.count,
            deallocator: .custom { [self] storage, _ in
                storage.deallocate()
                outstanding.withLock { $0 -= 1 }
            })
    }
}

@MainActor
private func renderTracked(_ lifetime: ByteLifetime, original: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let reading = try await owner.open(OpenPDF(data: lifetime.tracked()))
    guard original else { return }
    let bounds = NSRect(x: 0, y: 0, width: 820, height: 740)
    let view = OriginalReader(frame: bounds, owner: owner)
    let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    defer { window.close() }
    try view.display(reading.revision, at: reading.anchor, scheme: .dark)
    try autoreleasepool {
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: bounds))
        view.cacheDisplay(in: bounds, to: rep)
    }
}

@Test @MainActor
func closingEveryReaderReleasesAllSnapshotBackingStores() async throws {
    _ = NSApplication.shared
    for original in [false, true] {
        let tracker = ByteLifetime()
        for _ in 1...4 {
            try await renderTracked(tracker, original: original)
        }
        let start = ContinuousClock.now
        while tracker.count > 0 && ContinuousClock.now - start < .seconds(2) {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(tracker.count == 0, "Original requested \(original)")
    }
}

@Test @MainActor
func documentGestureRecognizersAreReleasedWithTheSurfaces() async throws {
    _ = NSApplication.shared
    let reflow = NSHashTable<NSGestureRecognizer>.weakObjects()
    let page = NSHashTable<NSGestureRecognizer>.weakObjects()
    func track(_ view: NSView, in table: NSHashTable<NSGestureRecognizer>) {
        for input in view.gestureRecognizers { table.add(input) }
        for child in view.subviews { track(child, in: table) }
    }
    let bytes = ReferenceManual.pdf(.original)
    for _ in 1...4 {
        let owner = WindowSession(scope: .ordinary)
        let reading = try await owner.open(OpenPDF(data: bytes))
        let slice = try await owner.slice(pages: 0..<4, for: reading.revision)
        try autoreleasepool {
            let frame = NSRect(x: 0, y: 0, width: 820, height: 740)
            let window = NSWindow(
                contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let reader = NativeReader(frame: frame, owner: owner)
            let original = OriginalReader(frame: frame, owner: owner)
            window.contentView = reader
            try reader.display(slice, scheme: .dark, increasedContrast: false)
            reader.layoutSubtreeIfNeeded()
            track(reader, in: reflow)
            window.contentView = original
            try original.display(reading.revision, at: reading.anchor, scheme: .dark)
            original.layoutSubtreeIfNeeded()
            track(original, in: page)
            owner.close()
            window.close()
        }
    }
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while (!reflow.allObjects.isEmpty || !page.allObjects.isEmpty) && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
    }
    let readerInputs = reflow.allObjects.count
    let originalInputs = page.allObjects.count
    #expect(readerInputs == 0)
    #expect(originalInputs == 0)
}
