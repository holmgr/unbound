import AppKit
import PDFKit
import Testing
import UnboundCore

@testable import UnboundFixtures
@testable import UnboundRendering

@Test @MainActor
func originalUsesTheAuthorizedSnapshotAndDropsItsDocumentAndSelection() async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    let request = OpenPDF(data: ReferenceManual.pdf(.original))
    let reading = try await owner.open(request)
    let reader = OriginalReader(frame: NSRect(x: 0, y: 0, width: 850, height: 680), owner: owner)
    let window = NSWindow(
        contentRect: reader.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer { window.close() }
    let gauge = SourcePosition(page: 2, offset: 0)
    #expect(throws: ReadingError.stale) { try reader.display(UUID(), at: gauge, scheme: .light) }
    try reader.display(reading.revision, at: gauge, scheme: .dark)
    #expect(reader.isAccessibilityElement())
    #expect(reader.accessibilityRole() == .group)
    #expect(reader.accessibilityIdentifier() == "original.pages")
    #expect(reader.accessibilityLabel() == String(localized: "Original PDF"))
    #expect(reader.accessibilityChildren()?.isEmpty == false)
    #expect(!reader.pdf.acceptsDraggedFiles)
    #expect(
        reader.pdf.delegate?.responds(to: #selector(PDFViewDelegate.pdfViewOpenPDF(_:forRemoteGoToAction:)))
            == true)
    #expect(
        reader.pdf.delegate?.responds(to: #selector(PDFViewDelegate.pdfViewWillClick(onLink:with:))) == true)
    #expect(reader.pageIndex == 2)
    let displayed = try #require(reader.pdf.document)
    #expect(displayed.pageCount == 4)
    let first = try #require(displayed.page(at: 0))
    reader.pdf.perform(PDFActionGoTo(destination: PDFDestination(page: first, at: .zero)))
    #expect(reader.pageIndex == 2)
    reader.isDimmed = true
    let passage = SourcePosition(page: 1, offset: 322)
    try reader.display(reading.revision, at: passage, scheme: .light)
    #expect(reader.pdf.document === displayed)
    #expect(reader.pageIndex == 1)
    reader.pdf.currentSelection = displayed.page(at: 1)?.selection(for: NSRange(location: 322, length: 42))
    #expect(reader.pdf.currentSelection?.string == "Compare the two readings before you leave.")
    for badLength in [-1, Int.max] {
        #expect(throws: ReadingError.invalidPosition) {
            try reader.display(reading.revision, at: passage, scheme: .dark, selecting: badLength)
        }
        #expect(reader.pdf.currentSelection?.string == "Compare the two readings before you leave.")
    }
    #expect(try owner.originalBytes(for: reading.revision) == request.data)
    #expect(throws: ReadingError.invalidPosition) {
        try reader.display(reading.revision, at: SourcePosition(page: 9, offset: 0), scheme: .light)
    }
    #expect(reader.pageIndex == 1)
    owner.close()
    #expect(!reader.isAccessibilityElement())
    #expect(reader.pdf.document == nil)
    #expect(reader.pdf.currentSelection == nil)
    #expect(reader.pageIndex == nil)
    #expect(throws: ReadingError.closed) { try reader.display(reading.revision, at: gauge, scheme: .dark) }
}

@Test @MainActor
func restoringTheReaderAnchorDoesNotEnableIndependentPDFKitHistory() async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    let reading = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let reader = OriginalReader(frame: NSRect(x: 0, y: 0, width: 820, height: 610), owner: owner)
    let window = NSWindow(
        contentRect: reader.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer {
        owner.close()
        window.close()
    }
    for (index, offset) in [(0, 0), (3, 0), (1, 322), (0, 0)] {
        let anchor = SourcePosition(page: index, offset: offset)
        try reader.display(reading.revision, at: anchor, scheme: .dark)
        #expect(reader.pageIndex == index)
        #expect(!reader.pdf.canGoBack)
        #expect(!reader.pdf.canGoForward)
        reader.pdf.goBack(nil)
        #expect(reader.pageIndex == index)
        reader.pdf.goForward(nil)
        #expect(reader.pageIndex == index)
        if offset > 0 {
            let page = try #require(reader.pdf.document?.page(at: index))
            let selection = try #require(page.selection(for: NSRange(location: offset, length: 42)))
            let rect = reader.pdf.convert(selection.bounds(for: page), from: page)
            #expect(reader.pdf.visibleRect.contains(rect))
            #expect(rect.midY > reader.pdf.bounds.midY)
        }
    }
}

@Test(arguments: [0, 2]) @MainActor
func scrollingToTheDiagramActuallyPaintsTheExpectedPage(index: Int) async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    var diagram = ProofPage()
    diagram.content = "q 0.18 0.36 0.62 rg 72 310 420 125 re f Q\n"
    var pages = Array(repeating: ProofPage(), count: 3)
    pages[index] = diagram
    let reading = try await owner.open(OpenPDF(data: SyntheticPDF.render(pages)))
    let reader = OriginalReader(frame: NSRect(x: 0, y: 0, width: 820, height: 740), owner: owner)
    let window = NSWindow(
        contentRect: reader.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer {
        owner.close()
        window.close()
    }
    let position = SourcePosition(page: index, offset: 0)
    try reader.display(reading.revision, at: position, scheme: .dark)
    #expect(reader.pageIndex == position.page)
    reader.layoutSubtreeIfNeeded()
    reader.displayIfNeeded()
    let rep = try #require(reader.bitmapImageRepForCachingDisplay(in: reader.bounds))
    let context = try #require(NSGraphicsContext(bitmapImageRep: rep))
    // On virtual Macs, cacheDisplay leaves out the page content that PDFView draws.
    let drawing = try #require(NSPDFImageRep(data: reader.dataWithPDF(inside: reader.bounds)))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let drawn = drawing.draw(in: reader.bounds)
    NSGraphicsContext.restoreGraphicsState()
    #expect(drawn)
    #expect(reader.pageIndex == position.page)
    var pixel = [Int](repeating: 255, count: 4)
    rep.getPixel(&pixel, atX: rep.pixelsWide / 4, y: rep.pixelsHigh * 7 / 10)
    #expect(pixel[2] > pixel[0] + 60)
    #expect(pixel[2] > pixel[1] + 30)
}

@Test @MainActor
func originalKeepsTheChosenPageAtTheCenterWhenTheWindowSpansSeveralPages() async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    let opened = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let frame = NSRect(x: 0, y: 0, width: 480, height: 1180)
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    let reader = OriginalReader(frame: frame, owner: owner)
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer {
        owner.close()
        window.close()
    }
    for position in [
        SourcePosition(page: 1, offset: 322), SourcePosition(page: 2, offset: 0),
        SourcePosition(page: 0, offset: 0), SourcePosition(page: 3, offset: 0),
    ] {
        try reader.display(opened.revision, at: position, scheme: .dark)
        reader.layoutSubtreeIfNeeded()
        #expect(reader.pageIndex == position.page)
        let page = try #require(reader.pdf.document?.page(at: position.page))
        let selection = try #require(page.selection(for: NSRange(location: position.offset, length: 1)))
        let line = reader.pdf.convert(selection.bounds(for: page), from: page)
        #expect(reader.pdf.visibleRect.contains(line))
    }
}
