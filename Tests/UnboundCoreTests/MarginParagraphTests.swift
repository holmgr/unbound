import Foundation
import Testing

@testable import UnboundCore
@testable import UnboundFixtures

@Test(arguments: [false, true]) @MainActor
func movingTheBottomRowsCannotSplitAnUnchangedIndentedParagraph(isolated: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let quote = "Move the lever to the right stop."
    let point = SourcePosition(page: 0, offset: 22)
    func source(footer: Int) -> SourcePDF {
        var page = ProofPage()
        page.line("Move the lever to", y: 430, size: 10)
        page.line("the right stop.", y: 416, x: 83, size: 10)
        page.line("Check the gauge.", y: 240, size: 8)
        page.line("Set the indicator to", y: isolated ? 102 : footer + 12, size: 8)
        page.line("1", y: footer, size: 10)
        var duplicate = ProofPage()
        duplicate.line(quote, y: 440, size: 10)
        return SourcePDF(data: SyntheticPDF.render([page, duplicate]), permit: permit)
    }

    let original = source(footer: 90)
    let saved = try await original.readingPage(at: 0).passage(at: point)
    try #require(saved.quote == quote)
    try #require(try await original.resolve(saved) == .exact(point))

    // Excluding the last 10-point line leaves two 8s and two 10s.
    // The 11-point indent still belongs to the unchanged 10-point paragraph.
    let update = source(footer: 48)
    let raw = try await update.page(at: 0)
    try #require(raw.lines.map { $0.styles.first?.size } == [10, 10, 8, 8, 10])
    let page = try await update.readingPage(at: 0)
    let block = try #require(page.blocks.first)
    #expect(block.text == quote && block.kind == .body)
    #expect(block.fragments.map(\.sourceRange) == raw.lines.prefix(2).map(\.range))
    #expect(block.fragments.map(\.bounds) == raw.lines.prefix(2).map(\.bounds))
    #expect(block.position(atUTF16: 22) == point && block.offset(of: point) == 22)
    #expect(page.hasCompleteText)
    #expect(try await update.resolve(saved) == .exact(point))
}

private enum InstructionMargin: CaseIterable, Sendable { case header, headerAndFooter, pageNumber }

@Test(arguments: InstructionMargin.allCases) @MainActor
private func movingAWrappedInstructionToAMarginCannotTurnItIntoTwoTitles(margin: InstructionMargin)
    async throws
{
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let top = margin != .pageNumber
    let quote = top ? "Move the dial to the next stop." : "Move the dial to 1"
    func source(at y: Int) -> SourcePDF {
        var page = ProofPage()
        page.line("Move the dial to", y: y, size: 10)
        page.line(top ? "the next stop." : "1", y: y - 14, size: 10)
        page.line("Observe the indicator.", y: top ? 430 : 550, size: 6)
        // Counting every margin together can hide the effect of just the first line.
        if margin == .headerAndFooter { page.line("1", y: 40, size: 6) }
        var neighbor = ProofPage()
        neighbor.line("Move the dial to", y: 750, size: 10)
        neighbor.line("Other settings.", y: 590, size: 10)
        var duplicate = ProofPage()
        duplicate.line(quote, y: 550, size: 10)
        return SourcePDF(data: SyntheticPDF.render([page, neighbor, duplicate]), permit: permit)
    }

    let point = SourcePosition(page: 0, offset: top ? 4 : 27)
    let original = source(at: 480)
    let saved = try await original.readingPage(at: 0).passage(at: point)
    try #require(saved.quote == quote)
    try #require(try await original.resolve(saved) == .exact(point))
    let update = source(at: top ? 750 : 78)
    let page = try await update.readingPage(at: 0)
    #expect(page.blocks.map(\.kind) == [.body, .body])
    #expect(page.warning == nil && page.hasCompleteText)
    #expect(page.suppressedLines == (margin == .headerAndFooter ? ["1"] : []))
    #expect(try await update.resolve(saved) == .exact(point))
    let block = try #require(page.blocks.first { $0.text == quote })
    #expect(block.fragments.count == 2 && block.position(atUTF16: 4) == point)
}

@Test @MainActor
func aLargerPossibleBodySizeCannotDemoteAHeadingOrExtendAListItem() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    var page = ProofPage()
    page.line("Inlet pressure", y: 680, size: 10, face: .heading)
    page.line("1. Check the inlet.", y: 620, size: 10)
    page.line("Check the gauge.", y: 606, size: 8)
    page.line("Wait for the light.", y: 550, size: 8)
    page.line("1", y: 48, size: 10)
    let source = try SourcePDF(data: SyntheticPDF.render([page]), permit: owner.permit())
    let reading = try await source.readingPage(at: 0)
    #expect(reading.blocks.map(\.kind) == [.heading, .listItem, .body, .body])
    #expect(reading.suppressedLines == ["1"] && reading.warning == nil)
}

@Test(arguments: [12, 13]) @MainActor
func anUncertainHeadingWrapStopsAtTheOriginalIndentLimit(indent: Int) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    var page = ProofPage()
    page.line("Review the regulator.", y: 710, size: 8)
    page.line("North inlet", y: 680, size: 10, face: .heading)
    page.line("Pressure-", y: 666, x: 72 + indent, size: 10, face: .heading)
    page.line("relief settings", y: 652, size: 10, face: .heading)
    page.line("Check the gauge.", y: 580, size: 8)
    page.line("Wait for the light.", y: 520, size: 8)
    page.line("1", y: 48, size: 10)
    let quote = "North inlet Pressure-relief settings"
    var copy = ProofPage()
    copy.line(quote, y: 610, size: 10)
    let original = SourcePDF(data: SyntheticPDF.render([copy]), permit: permit)
    let saved = try await original.readingPage(at: 0).passage(at: SourcePosition(page: 0, offset: 4))

    let update = SourcePDF(data: SyntheticPDF.render([page, copy]), permit: permit)
    let reading = try await update.readingPage(at: 0)
    #expect(reading.blocks.map(\.kind) == [.body, .heading, .heading, .heading, .body, .body])
    let other = SourcePosition(page: 1, offset: 4)
    if indent == 12 {
        #expect(reading.suppressedLines == ["1", quote] && reading.warning == .complexLayout)
        #expect(try await update.resolve(saved) == .ambiguous([other]))
    } else {
        #expect(reading.suppressedLines == ["1"] && reading.warning == nil)
        #expect(try await update.resolve(saved) == .exact(other))
    }
}

@Test(arguments: [false, true]) @MainActor
func aPossibleJoinAtTheOriginalBodySizeOnlyCountsAgainstUniqueness(aligned: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let quote = "1 bar is the safe limit."
    var intact = ProofPage()
    intact.line(quote, y: 580, size: 10)
    let original = SourcePDF(data: SyntheticPDF.render([intact]), permit: permit)
    let saved = try await original.readingPage(at: 0).passage(at: SourcePosition(page: 0, offset: 5))
    try #require(saved.quote == quote)

    var page = ProofPage()
    page.line("1", y: 750, size: 10, face: aligned ? .serif : .italic)
    page.line("bar is the safe limit.", y: 736, size: 10)
    page.line("Check the inlet.", y: 520, size: 6)
    var neighbor = ProofPage()
    neighbor.line("2", y: aligned ? 750 : 740, size: 10)
    neighbor.line("Close the valve.", y: 640, size: 10)
    let update = SourcePDF(data: SyntheticPDF.render([page, neighbor, intact]), permit: permit)
    let reading = try await update.readingPage(at: 0)
    let raw = try await update.page(at: 0)
    #expect(reading.blocks.map(\.text) == ["1", "bar is the safe limit.", "Check the inlet."])
    #expect(reading.blocks.flatMap(\.fragments).map(\.sourceRange) == raw.lines.map(\.range))
    #expect(reading.warning == .complexLayout && reading.hasCompleteText)
    #expect(reading.suppressedLines == [quote])
    #expect(try await update.resolve(saved) == .ambiguous([SourcePosition(page: 2, offset: 5)]))
}
