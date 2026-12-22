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

@Test @MainActor
func fontMeasurementsFollowTextAndPageTransformsAndLeading() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    var page = ProofPage()
    page.content += """
        q 2 0 0 2 22 40 cm
        BT /F4 6 Tf 1 0 0 1 25 300 Tm 12 TL (North) Tj
        /F5 6 Tf (South) ' T* /F3 6 Tf (East) Tj ET Q

        """
    page.line("West", y: 440)
    let doc = try SourcePDF(data: SyntheticPDF.render([page]), permit: owner.permit())
    let positioned = try await doc.page(at: 0)
    #expect(positioned.warning == nil)
    #expect(positioned.lines.map(\.text) == ["North", "South", "East", "West"])
    let styles = positioned.lines.compactMap { $0.styles.first }
    #expect(styles.map(\.size) == [12, 12, 12, 14])
    #expect(styles.map(\.isItalic) == [true, false, false, false])
    #expect(styles.map(\.isBold) == [false, true, false, false])
    #expect(styles.map(\.isCode) == [false, false, true, false])
}

@Test @MainActor
func textRiseAndInvisibleCharactersNeedAnOriginalComparison() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    var exponent = ProofPage()
    exponent.content = "BT /F1 14 Tf 72 600 Td (Area = radius) Tj 5 Ts /F1 9 Tf (2) Tj ET\n"
    var invisible = ProofPage()
    invisible.content = "BT /F1 14 Tf 72 600 Td (Visible) Tj 3 Tr ( hidden) Tj ET\n"
    let source = try SourcePDF(data: SyntheticPDF.render([exponent, invisible]), permit: owner.permit())
    for i in 0..<2 {
        let page = try await source.readingPage(at: i)
        #expect(page.warning == .complexLayout)
    }
}
