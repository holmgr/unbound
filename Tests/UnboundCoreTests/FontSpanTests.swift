import Foundation
import Testing
import UnboundCore

@testable import UnboundFixtures

@Test @MainActor
func inlineEmphasisAndSpacedGlyphsKeepTheirOwnSourceRanges() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    var page = ProofPage()
    page.line("A footnote printed first", y: 120, size: 10, face: .italic)
    page.content += """
        BT /F1 14 Tf 72 650 Td [(A) 15 ( calm )] TJ
        /F5 14 Tf (morning) Tj /F1 14 Tf ( and ) Tj /F4 14 Tf (evening) Tj ET

        """
    page.line("A short log", y: 700, size: 23, face: .heading)
    let doc = try SourcePDF(data: SyntheticPDF.render([page]), permit: owner.permit())
    let positioned = try await doc.page(at: 0)
    #expect(positioned.warning == nil)
    let line = try #require(positioned.lines.first { $0.text.contains("morning") })
    #expect(line.text == "A calm morning and evening")
    for (word, bold, italic) in [
        ("calm", false, false), ("morning", true, false), ("and", false, false), ("evening", false, true),
    ] {
        let start = (line.text as NSString).range(of: word).location + line.range.location
        let span = try #require(line.styles.first { NSLocationInRange(start, $0.range) })
        #expect(span.isBold == bold)
        #expect(span.isItalic == italic)
        #expect(abs(span.size - 14) < 0.1)
    }
    let heading = try #require(positioned.lines.first { $0.text.contains("log") }?.styles.first)
    #expect(heading.isBold)
    #expect(abs(heading.size - 23) < 0.1)
    let footnote = try #require(positioned.lines.first { $0.text.contains("footnote") }?.styles.first)
    #expect(footnote.isItalic)
    #expect(abs(footnote.size - 10) < 0.1)
}
