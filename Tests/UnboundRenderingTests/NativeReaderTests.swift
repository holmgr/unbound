import AppKit
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@Test @MainActor
func textKitSelectionSurvivesAppearanceAndTypeChangesThenClearsOnClose() async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    let reading = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let slice = try await owner.slice(pages: 0..<4, for: reading.revision)
    let reader = NativeReader(frame: NSRect(x: 0, y: 0, width: 900, height: 450), owner: owner)
    let anchor = SourcePosition(page: 1, offset: 322)
    try reader.display(slice, scheme: .light, increasedContrast: false)
    #expect(reader.isUsingTextKit2)
    #expect(reader.text.isSelectable && !reader.text.isEditable)
    #expect(!reader.text.allowsUndo && !reader.text.isAutomaticLinkDetectionEnabled)
    #expect(reader.text.textContainerInset.width >= 110)
    try reader.select(anchor, length: 42)
    #expect(reader.selectionStart == anchor)
    var newStyle = reading.style
    newStyle.pointSize = 25
    newStyle.measure = 520
    try owner.perform(.style(newStyle))
    try reader.display(slice, scheme: .dark, increasedContrast: true)
    #expect(reader.text.textContainerInset.width >= 180)
    #expect(reader.selectionStart == anchor)
    #expect(
        (reader.text.string as NSString).substring(with: reader.text.selectedRange())
            == "Compare the two readings before you leave.")
    #expect(reader.isUsingTextKit2)
    #expect(throws: ReadingError.invalidPosition) { try reader.select(anchor, length: .max) }
    #expect(throws: ReadingError.invalidPosition) { try reader.select(SourcePosition(page: 4, offset: 0)) }
    owner.close()
    #expect(reader.selectionStart == nil)
    #expect(reader.text.string.isEmpty)
    #expect(reader.text.selectedRange().length == 0)
    #expect(throws: ReadingError.closed) { try reader.select(anchor) }
    #expect(throws: ReadingError.closed) {
        try reader.display(slice, scheme: .light, increasedContrast: false)
    }
}

@Test @MainActor
func onlyTheBoundOriginalLinkCanNavigate() async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    let reading = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let reader = NativeReader(frame: NSRect(x: 0, y: 0, width: 530, height: 450), owner: owner)
    let slice = try await owner.slice(pages: 2..<3, for: reading.revision)
    var pages: [Int] = []
    reader.onOriginal = { pages.append($0) }
    try reader.display(slice, scheme: .dark, increasedContrast: false)
    #expect(reader.text.textContainerInset.width >= 20)
    let link = try #require(try owner.read(slice).items.first { $0.warning == .graphics })
    reader.text.clicked(onLink: 4, at: link.range.location)
    reader.text.clicked(onLink: 2, at: NSMaxRange(link.range) + 1)
    reader.text.clicked(onLink: 2, at: link.range.location)
    #expect(pages == [2])
    owner.close()
    reader.text.clicked(onLink: 2, at: link.range.location)
    #expect(pages == [2])
}

@Test @MainActor
func textKitReleasesDrawnLayoutsWhenAReaderWindowCloses() async throws {
    _ = NSApplication.shared
    let fragments = NSHashTable<NSTextLayoutFragment>.weakObjects()
    let layouts = NSHashTable<NSTextLayoutManager>.weakObjects()
    let storage = NSHashTable<NSTextContentManager>.weakObjects()
    for _ in 1...4 {
        let owner = WindowSession(scope: .ordinary)
        let reading = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
        let slice = try await owner.slice(pages: 0..<4, for: reading.revision)
        try autoreleasepool {
            let frame = NSRect(x: 0, y: 0, width: 820, height: 740)
            let window = NSWindow(
                contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let reader = NativeReader(frame: frame, owner: owner)
            window.contentView = reader
            try reader.display(slice, scheme: .dark, increasedContrast: false)
            let manager = try #require(reader.text.textLayoutManager)
            layouts.add(manager)
            let content = try #require(manager.textContentManager)
            storage.add(content)
            let bitmap = try #require(reader.bitmapImageRepForCachingDisplay(in: reader.bounds))
            reader.cacheDisplay(in: reader.bounds, to: bitmap)
            let fragment = try #require(manager.textLayoutFragment(for: content.documentRange.location))
            fragments.add(fragment)
            window.contentView = nil
            owner.close()
            window.close()
        }
    }
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while (!layouts.allObjects.isEmpty || !fragments.allObjects.isEmpty) && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(layouts.allObjects.count == 0)
    #expect(storage.allObjects.count == 0)
    #expect(fragments.allObjects.count == 0)
}

@Test @MainActor
func retainedViewDropsDrawnFragmentsAsSoonAsItsSessionEnds() async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    let reading = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let slice = try await owner.slice(pages: 0..<4, for: reading.revision)
    let reader = NativeReader(frame: NSRect(x: 0, y: 0, width: 820, height: 740), owner: owner)
    let window = NSWindow(
        contentRect: reader.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer { window.close() }
    let fragments = NSHashTable<NSTextLayoutFragment>.weakObjects()
    try autoreleasepool {
        try reader.display(slice, scheme: .dark, increasedContrast: false)
        let bitmap = try #require(reader.bitmapImageRepForCachingDisplay(in: reader.bounds))
        reader.cacheDisplay(in: reader.bounds, to: bitmap)
        let manager = try #require(reader.text.textLayoutManager)
        let content = try #require(manager.textContentManager)
        let previous = try #require(manager.textLayoutFragment(for: content.documentRange.location))
        fragments.add(previous)
        owner.close()
    }
    #expect(reader.text.string.isEmpty)
    #expect(fragments.allObjects.count == 0)
}
