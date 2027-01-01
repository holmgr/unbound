import Testing

@testable import UnboundCore
@testable import UnboundFixtures

private struct NumberedPage {
    let top: Bool
    var words: String { top ? "bar is the safe limit." : "Disconnect pump" }

    func page(
        _ number: String, mirrored: Bool = false, shift: Int = 0, size: Int = 12, extraRow: Bool = false
    ) -> ProofPage {
        var page = ProofPage()
        page.line("Pump installation", y: top ? 768 : 20, size: 9)
        if extraRow { page.line("Guide", y: top ? 754 : 34, size: 8) }
        page.line(number, y: (top ? 740 : 48) + shift, x: mirrored && top ? 510 : 72, size: size)
        page.line(
            mirrored ? "Check the gauge." : words, y: top ? 724 : 64, x: mirrored && !top ? 310 : 72, size: 12
        )
        return page
    }
}

@Test(arguments: [false, true], [false, true]) @MainActor
func aMirroredNumberCanBeTheSecondVisualRowOnEitherNeighbor(top: Bool, previous: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let layout = NumberedPage(top: top)
    let number = previous ? "2" : "1"
    let other = previous ? "1" : "2"
    let current = layout.page(number)
    let adjacent = layout.page(other, mirrored: true)
    var cover = ProofPage()
    cover.line("Pump installation", y: 650, size: 22, face: .heading)
    let bytes = SyntheticPDF.render(previous ? [cover, adjacent, current] : [cover, current, adjacent])
    let source = SourcePDF(data: bytes, permit: permit)
    let index = previous ? 2 : 1
    let neighbor = try await source.page(at: previous ? 1 : 2)
    // On sparse pages PDFKit can put the body before the number counting from the edge.
    let rows = neighbor.lines.sorted { $0.bounds.midY > $1.bounds.midY }
    try #require(rows.count == 3 && rows[1].text == other)
    let raw = try await source.page(at: index)
    let reading = try await source.readingPage(at: index)
    let pair = top ? [number, layout.words] : [layout.words, number]
    let quote = pair.joined(separator: " ")
    let lines = raw.lines.filter { $0.text != "Pump installation" }
    try #require(lines.map(\.text) == pair)
    let blocks = reading.blocks.filter { $0.text != "Pump installation" }
    #expect(blocks.map(\.text) == pair)
    #expect(blocks.flatMap(\.fragments).map(\.sourceRange) == lines.map(\.range))
    #expect(reading.warning == .complexLayout && reading.hasCompleteText)
    #expect(reading.suppressedLines.contains(quote))
    var intact = ProofPage()
    intact.line(quote, y: 650, size: 12)
    let old = SourcePDF(data: SyntheticPDF.render([intact]), permit: permit)
    let saved = try await old.readingPage(at: 0).passage(at: SourcePosition(page: 0, offset: 5))
    #expect(try await source.resolve(saved) == .missing(section: nil))
    try await owner.open(OpenPDF(data: bytes))
    #expect(try await owner.find(quote) == nil)
    #expect(try await owner.find(layout.words)?.position.page == index)
}

@Test(arguments: [false, true]) @MainActor
func aThirdVisualRowOrAnUnmatchedNumberCannotBreakARealWrap(top: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let layout = NumberedPage(top: top)
    let quote = top ? "1 bar is the safe limit." : "Disconnect pump 1"
    let first = layout.page("1")
    // At the bottom PDFKit can also return a third visual row as the last string.
    var third = ProofPage()
    third.line("Pump installation", y: top ? 768 : 20, size: 9)
    third.line("Guide", y: top ? 754 : 34, size: 8)
    third.line("2", y: top ? 740 : 48, x: 310, size: 12)
    third.line("Check the gauge.", y: top ? 724 : 64, size: 12)
    for neighbor in [
        layout.page("3", mirrored: true), layout.page("2", mirrored: true, shift: 6),
        layout.page("2", mirrored: true, size: 8), layout.page("2", extraRow: true), third,
    ] {
        let source = SourcePDF(data: SyntheticPDF.render([ProofPage(), first, neighbor]), permit: permit)
        let reading = try await source.readingPage(at: 1)
        #expect(reading.blocks.contains { $0.text == quote && $0.fragments.count == 2 })
        #expect(reading.warning == nil && reading.hasCompleteText && reading.suppressedLines.isEmpty)
    }
}

@Test @MainActor
func aReorderedLineOnTheCurrentPageStillCountsByItsVerticalPosition() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let layout = NumberedPage(top: true)
    for guide in [710, 754] {
        var current = ProofPage()
        current.line("Pump installation", y: 768, size: 9)
        current.line("Guide", y: guide, size: 8)
        current.line("1", y: 740, x: 310, size: 12)
        current.line(layout.words, y: 724, x: 310, size: 12)
        let pages = [ProofPage(), current, layout.page("2")]
        let source = SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
        let reading = try await source.readingPage(at: 1)
        if guide < 740 {
            #expect(reading.blocks.suffix(2).map(\.text) == ["1", layout.words])
            #expect(reading.suppressedLines.contains("1 bar is the safe limit."))
        } else {
            #expect(reading.blocks.last?.text == "1 bar is the safe limit.")
            #expect(reading.warning == nil && reading.suppressedLines.isEmpty)
        }
    }
}
