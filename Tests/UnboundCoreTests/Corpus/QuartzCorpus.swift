import CoreGraphics
import CoreText
import Foundation
import Testing
import UnboundCore

/// A second PDF producer for embedded fonts, ligatures and bitmap-only pages.
enum QuartzPages {
    static func render(count: Int, _ draw: (CGContext, Int) throws -> Void) throws -> Data {
        let bytes = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try #require(CGDataConsumer(data: bytes as CFMutableData))
        let pdf = try #require(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        for index in 0..<count {
            pdf.beginPDFPage(nil)
            try draw(pdf, index)
            pdf.endPDFPage()
        }
        pdf.closePDF()
        return bytes as Data
    }

    @discardableResult
    static func draw(
        _ string: String, on surface: CGContext, x: CGFloat = 72, y: CGFloat,
        font: String = "TimesNewRomanPSMT", size: CGFloat = 15
    ) -> Int {
        let face = CTFontCreateWithName(font as CFString, size, nil)
        let text = NSAttributedString(
            string: string,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): face,
                NSAttributedString.Key(kCTLigatureAttributeName as String): 2,
            ])
        let line = CTLineCreateWithAttributedString(text)
        surface.textMatrix = .identity
        surface.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, surface)
        return CTLineGetGlyphCount(line)
    }
}

@Test @MainActor
func embeddedLigaturesCorpus() async throws {
    let source = try QuartzPages.render(count: 1) { context, _ in
        let first = "The first flight left the field at five."
        let count = QuartzPages.draw(first, on: context, y: 615, font: "Times-Roman")
        try #require(count < first.utf16.count, "The fixture must exercise actual ligatures.")
        QuartzPages.draw(
            "Office lights flickered briefly, then went out.", on: context, y: 593, font: "Times-Roman")
        QuartzPages.draw("A flock of finches followed the fence.", on: context, y: 492, font: "Times-Roman")
    }
    try await verifyDocuments([
        DocumentProof(
            "D09", source,
            [
                .text([
                    Mark("The first flight", 615), Mark("Office lights flickered", 593),
                    Mark("A flock of finches", 492),
                ])
            ],
            text: """
                The first flight left the field at five.
                Office lights flickered briefly, then went out.
                A flock of finches followed the fence.
                """)
    ])
}

@Test @MainActor
func mixedScansCorpus() async throws {
    let source = try mixedScanPDF()
    try await verifyDocuments([
        DocumentProof(
            "D10", source,
            [
                .text([Mark("Diary of a pear tree", 680), Mark("Two pages from a garden notebook", 548)]),
                .gap(.noText, []),
                .gap(.graphics, [Mark("Plate 2. A second impression.", 242)]),
            ])
    ])
}

func mixedScanPDF() throws -> Data {
    let bitmap = try #require(
        CGContext(
            data: nil, width: 780, height: 480,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    bitmap.setFillColor(red: 0.96, green: 0.92, blue: 0.78, alpha: 1)
    bitmap.fill(CGRect(x: 0, y: 0, width: 780, height: 480))
    QuartzPages.draw("May 14. The first bud opened.", on: bitmap, y: 330, size: 36)
    QuartzPages.draw("May 15. Two more today.", on: bitmap, y: 262, size: 36)
    let image = try #require(bitmap.makeImage())
    return try QuartzPages.render(count: 3) { context, index in
        if index == 0 {
            QuartzPages.draw("Diary of a pear tree", on: context, y: 680, size: 26)
            QuartzPages.draw("Two pages from a garden notebook follow.", on: context, y: 548)
        } else {
            context.draw(image, in: CGRect(x: 72, y: 300, width: 468, height: 288))
            if index == 2 { QuartzPages.draw("Plate 2. A second impression.", on: context, y: 242) }
        }
    }
}
