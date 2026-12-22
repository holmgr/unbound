import AppKit
import PDFKit
import Testing
import UnboundCore
import UnboundFixtures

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
    #expect(try owner.originalBytes(for: reading.revision) == request.data)
    #expect(throws: ReadingError.invalidPosition) {
        try reader.display(reading.revision, at: SourcePosition(page: 9, offset: 0), scheme: .light)
    }
    #expect(reader.pageIndex == 1)
    owner.close()
    #expect(reader.pdf.document == nil)
    #expect(reader.pdf.currentSelection == nil)
    #expect(reader.pageIndex == nil)
    #expect(throws: ReadingError.closed) { try reader.display(reading.revision, at: gauge, scheme: .dark) }
}
