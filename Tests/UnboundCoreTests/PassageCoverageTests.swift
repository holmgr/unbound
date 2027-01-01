import PDFKit
import Testing

@testable import UnboundCore
@testable import UnboundFixtures

private enum PageLimit: CaseIterable, Sendable { case characters, lines }

@Test(arguments: PageLimit.allCases) @MainActor
private func skippedDenseTextCannotProveAUniquePassageOrSection(limit: PageLimit) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    func source(_ pages: [ProofPage]) -> SourcePDF {
        SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
    }

    var visible = ProofPage()
    visible.line("Harbor", y: 680, size: 24, face: .heading)
    visible.line("Wait.", y: 620)
    visible.line("Read the gauge.", y: 560)
    var original = visible
    original.line("Log the result.", y: 500)
    let saved = try await source([original]).readingPage(at: 0)
    let short = SourcePosition(page: 0, offset: 9)
    let long = SourcePosition(page: 0, offset: 18)
    let contextual = try saved.passage(at: short)
    let standalone = try saved.passage(at: long)
    let removed = try saved.passage(at: SourcePosition(page: 0, offset: 33))
    try #require(contextual.quote == "Wait." && standalone.quote == "Read the gauge.")
    try #require(removed.quote == "Log the result." && removed.section == "Harbor")

    // A diagram and a page without selectable text leave the search complete.
    visible.content += "q 72 310 420 125 re S Q\n"
    var other = ProofPage()
    other.line("Wait.", y: 640)
    let control = source([visible, ProofPage(), other])
    try #require(try await control.readingPage(at: 0).warning == .graphics)
    try #require(try await control.readingPage(at: 1).warning == .noText)
    #expect(try await control.resolve(standalone) == .exact(long))
    #expect(try await control.resolve(contextual) == .exact(short))
    #expect(try await control.resolve(removed) == .missing(section: SourcePosition(page: 0, offset: 0)))

    // A second copy of the whole passage exceeds one extraction limit at a time.
    var dense = original
    switch limit {
    case .characters:
        let row = String(repeating: "i", count: 800)
        for index in 0..<100 { dense.line(row, y: 450 - index * 4, size: 1) }
    case .lines:
        dense.content += "BT /F1 0.12 Tf 72 450 Td 0.2 TL "
        dense.content += String(repeating: "(Z) ' ", count: 2_001) + "ET\n"
    }
    let update = source([visible, dense, other])
    let skipped = try await update.readingPage(at: 1)
    try #require(skipped.warning == .tooDense && skipped.blocks.isEmpty)
    #expect(try await update.resolve(standalone) == .ambiguous([long]))
    #expect(try await update.resolve(contextual) == .ambiguous([short, SourcePosition(page: 2, offset: 2)]))
    #expect(try await update.resolve(removed) == .missing(section: nil))
}

@Test @MainActor
func partialLayoutOffersOnlyMappedPositionsForAnExplicitChoice() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    var page = ProofPage()
    page.line("Read the gauge.", y: 680)
    let saved = SourcePosition(page: 0, offset: 5)
    let opened = try await owner.open(OpenPDF(data: SyntheticPDF.render([page]), position: saved))
    let record = try owner.captureProgress(.restoreWindow).record
    let context = RevisionContext(
        permit: permit, window: owner.id, document: opened.document, displayed: opened.revision)

    // A zero-height text matrix leaves a second copy in PDFKit's text layer
    // without usable selection bounds. Only the first copy can be offered.
    page.content += "BT /F1 14 Tf 1 0 0 0 72 560 Tm (Read the gauge.) Tj ET\n"
    let update = SyntheticPDF.render([ProofPage(), page])
    let pdf = try #require(PDFDocument(data: update))
    try #require(pdf.page(at: 1)?.string == "Read the gauge.\nRead the gauge.")
    let partial = try await SourcePDF(data: update, permit: permit).readingPage(at: 1)
    try #require(partial.warning == .complexLayout && partial.blocks.count == 1)
    func map(_ choice: RevisionResolution) async throws -> RevisionTarget {
        try await owner.mapRevision(record, in: update, context: context, resolution: choice, prior: nil)
    }

    let visible = SourcePosition(page: 1, offset: 5)
    guard case .needsChoice(.ambiguous(let choices)) = try await map(.automatic) else {
        Issue.record("Incomplete text cannot establish a unique position")
        return
    }
    #expect(choices == [visible])
    guard case .position(let chosen) = try await map(.match(visible)) else {
        Issue.record("The visible passage must remain selectable")
        return
    }
    #expect(chosen == visible)
    await #expect(throws: ReadingError.invalidPosition) {
        _ = try await map(.match(SourcePosition(page: 1, offset: 21)))
    }
    #expect(try owner.perform(.read).anchor == saved)
}

@Test @MainActor
func unmappedTextAndStyleWarningsHaveDifferentRecoveryDecisions() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    var visible = ProofPage()
    visible.line("Harbor", y: 680, size: 24, face: .heading)
    visible.line("Read the gauge.", y: 620)
    var original = visible
    original.line("Log the result.", y: 560)
    let saved = try await SourcePDF(data: SyntheticPDF.render([original]), permit: permit).readingPage(at: 0)
    let position = SourcePosition(page: 0, offset: 12)
    let retained = try saved.passage(at: position)
    let missing = try saved.passage(at: SourcePosition(page: 0, offset: 28))
    try #require(retained.quote == "Read the gauge." && missing.section == "Harbor")

    // With no usable bounds at all, the same warning as a scan can hide a duplicate.
    let unmapped = ProofPage(content: "BT /F1 14 Tf 1 0 0 0 72 560 Tm (Read the gauge.) Tj ET\n")
    let bytes = SyntheticPDF.render([visible, unmapped])
    let pdf = try #require(PDFDocument(data: bytes))
    try #require(pdf.page(at: 1)?.string == "Read the gauge.")
    let incomplete = SourcePDF(data: bytes, permit: permit)
    let skipped = try await incomplete.readingPage(at: 1)
    try #require(skipped.warning == .noText && skipped.blocks.isEmpty)
    #expect(try await incomplete.resolve(retained) == .ambiguous([position]))
    #expect(try await incomplete.resolve(missing) == .missing(section: nil))

    // Raised text needs a layout warning, but every word still has a source position.
    var raised = ProofPage()
    raised.line("Harbor", y: 680, size: 24, face: .heading)
    raised.content += "BT /F1 14 Tf 72 620 Td 2 Ts (Read the gauge.) Tj ET\n"
    let diagram = ProofPage(content: "q 72 310 420 125 re S Q\n")
    let complete = SourcePDF(data: SyntheticPDF.render([raised, diagram]), permit: permit)
    let mapped = try await complete.readingPage(at: 0)
    try #require(mapped.warning == .complexLayout)
    try #require(mapped.blocks.map(\.text) == ["Harbor", "Read the gauge."])
    try #require(try await complete.readingPage(at: 1).warning == .noText)
    #expect(try await complete.resolve(retained) == .exact(position))
    #expect(try await complete.resolve(missing) == .missing(section: SourcePosition(page: 0, offset: 0)))
}

@Test(arguments: [560, 765]) @MainActor
func aFirstLineAtAnotherHeightCannotHideTheIntendedPassage(neighborY: Int) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let instruction = "Record the water level at noon."
    let follow = "Place the sensor in the south basin."
    func page(_ y: Int, intended: Bool) -> ProofPage {
        var page = ProofPage()
        page.line(instruction, y: y, size: 10)
        if intended { page.line(follow, y: y - 45, size: 10) }
        return page
    }
    // The other copy is either in the body or at a different height in the top margin.
    let other = page(neighborY, intended: false)
    let original = SourcePDF(data: SyntheticPDF.render([other, page(680, intended: true)]), permit: permit)
    let correct = SourcePosition(page: 1, offset: 0)
    let saved = try await original.readingPage(at: 1).passage(at: correct)
    try #require(saved.quote == instruction)
    try #require(try await original.resolve(saved) == .exact(correct))
    let update = SourcePDF(data: SyntheticPDF.render([other, page(735, intended: true)]), permit: permit)
    #expect(try await update.readingPage(at: 0).blocks.map(\.text) == [instruction])
    #expect(try await update.readingPage(at: 1).blocks.map(\.text) == [instruction, follow])
    #expect(try await update.resolve(saved) == .exact(correct))
}

@Test @MainActor
func movingTextIntoTheTopMarginCannotMakeAShortPassageOrSectionUnique() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    func page(_ y: Int, title: Bool, includeExtra: Bool = false) -> ProofPage {
        var page = ProofPage()
        page.line(title ? "Harbor" : "Wait.", y: y, size: title ? 10 : 6, face: title ? .heading : .serif)
        page.line("Read the instrument.", y: y - 45, size: 6)
        page.line("Write down the result.", y: y - 90, size: 6)
        if includeExtra { page.line("Close the cover.", y: y - 135, size: 6) }
        return page
    }
    let title = page(560, title: true)
    let original = SourcePDF(
        data: SyntheticPDF.render([page(560, title: true, includeExtra: true)]), permit: permit)
    let oldPage = try await original.readingPage(at: 0)
    let fromSection = try oldPage.passage(at: #require(oldPage.blocks.last?.id))
    try #require(fromSection.section == "Harbor" && fromSection.quote == "Close the cover.")
    let control = SourcePDF(data: SyntheticPDF.render([title, page(680, title: true)]), permit: permit)
    try #require(try await control.resolve(fromSection) == .missing(section: nil))
    let update = SourcePDF(data: SyntheticPDF.render([title, page(735, title: true)]), permit: permit)
    let raw = try await update.page(at: 1)
    try #require(raw.lines.first?.text == "Harbor" && raw.hasCompleteText)
    let fallback = try await update.resolve(fromSection)
    #expect(fallback == .missing(section: nil))

    let short = page(560, title: false)
    let before = SourcePDF(data: SyntheticPDF.render([short, page(680, title: false)]), permit: permit)
    let first = SourcePosition(page: 0, offset: 0)
    let second = SourcePosition(page: 1, offset: 0)
    let brief = try await before.readingPage(at: 1).passage(at: second)
    try #require(brief.quote == "Wait." && brief.section == nil)
    try #require(try await before.resolve(brief) == .ambiguous([first, second]))
    let after = SourcePDF(data: SyntheticPDF.render([short, page(735, title: false)]), permit: permit)
    try #require(try await after.page(at: 1).lines.first?.text == "Wait.")
    #expect(try await after.resolve(brief) == .ambiguous([first, second]))
}

@Test(arguments: ["Wait.", "Measure the current.", "Hold " + String(repeating: "i", count: 390)]) @MainActor
func aRunningHeaderLeavesIdenticalBodyTextMappedForExplicitRecovery(label: String) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    // Fit the deliberately clipped quote on one line, including on the mirrored page.
    let size = label.count > 384 ? 2 : 9
    var original = ProofPage()
    original.line(label, y: 680, size: size)
    original.line("Record the time.", y: 600)
    let before = SourcePDF(data: SyntheticPDF.render([original]), permit: permit)
    let saved = try await before.readingPage(at: 0).passage(at: SourcePosition(page: 0, offset: 0))
    try #require(saved.quote == String(label.prefix(384)))

    var first = ProofPage()
    first.line(label, y: 765, size: size)
    first.line("Previous reading.", y: 610)
    var second = ProofPage()
    second.line(label, y: 765, x: 310, size: size)
    second.line(label, y: 730, size: size)
    second.line("Record the time.", y: 650)
    let source = SourcePDF(data: SyntheticPDF.render([first, second]), permit: permit)
    let raw = try await source.page(at: 1)
    try #require(raw.lines.map(\.text) == [label, label, "Record the time."])
    #expect(try await source.readingPage(at: 0).blocks.map(\.text) == ["Previous reading."])
    let page = try await source.readingPage(at: 1)
    #expect(page.blocks.map(\.text) == [label, "Record the time."])
    let visible = SourcePosition(page: 1, offset: label.utf16.count + 1)
    #expect(page.blocks.first?.id == visible)
    #expect(try await source.resolve(saved) == .ambiguous([visible]))
}

@Test(arguments: [40, 750]) @MainActor
func aPageNumberCanHideASecondNumericPassage(y: Int) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    func page(numberAt height: Int) -> ProofPage {
        var page = ProofPage()
        page.line("Record the time.", y: 440)
        page.line("1", y: height, size: 9)
        return page
    }
    let visible = page(numberAt: y < 440 ? 300 : 600)
    let original = SourcePDF(data: SyntheticPDF.render([visible]), permit: permit)
    let before = try await original.readingPage(at: 0)
    let number = try #require(before.blocks.first { $0.text == "1" }?.id)
    let saved = try before.passage(at: number)
    try #require(try await original.resolve(saved) == .exact(number))
    let update = SourcePDF(data: SyntheticPDF.render([page(numberAt: y), visible]), permit: permit)
    try #require(try await update.readingPage(at: 0).blocks.map(\.text) == ["Record the time."])
    let choice = SourcePosition(page: 1, offset: number.offset)
    #expect(try await update.resolve(saved) == .ambiguous([choice]))
}

@Test @MainActor
func aSuppressedLabelOnlyRulesOutTheMatchingSection() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    var visible = ProofPage()
    visible.line("Harbor", y: 680, size: 24, face: .heading)
    visible.line("Check instrument 1.", y: 620)
    var original = visible
    original.line("Log the result.", y: 560)
    let before = SourcePDF(data: SyntheticPDF.render([original]), permit: permit)
    let oldPage = try await before.readingPage(at: 0)
    let retained = try oldPage.passage(at: SourcePosition(page: 0, offset: 7))
    let missing = try oldPage.passage(at: #require(oldPage.blocks.last?.id))
    try #require(retained.section == "Harbor" && missing.section == "Harbor")
    try #require(retained.quote == "Check instrument 1." && missing.quote == "Log the result.")

    func update(header: String) -> SourcePDF {
        var intro = ProofPage()
        intro.line(header, y: 750, size: 9)
        intro.line("Introduction", y: 650)
        intro.line("1", y: 40, size: 9)
        var chapter = visible
        chapter.line(header, y: 750, size: 9)
        chapter.line("2", y: 40, size: 9)
        return SourcePDF(data: SyntheticPDF.render([intro, chapter]), permit: permit)
    }
    let collision = update(header: "Harbor")
    let chapter = try await collision.readingPage(at: 1)
    try #require(chapter.blocks.map(\.text) == ["Harbor", "Check instrument 1."])
    #expect(try await collision.resolve(missing) == .missing(section: nil))
    #expect(try await collision.resolve(retained) == .exact(SourcePosition(page: 1, offset: 14)))

    let unrelated = update(header: "Harbor study")
    #expect(try await unrelated.resolve(missing) == .missing(section: SourcePosition(page: 1, offset: 13)))
    #expect(try await unrelated.resolve(retained) == .exact(SourcePosition(page: 1, offset: 20)))
}

private enum MarginLine: CaseIterable, Sendable { case header, indentedHeader, pageNumber }

@Test(arguments: MarginLine.allCases) @MainActor
private func aMarginLineCannotHidePartOfAWrappedInstruction(margin: MarginLine) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let pageNumber = margin == .pageNumber
    let start = "Move the dial to"
    let end = pageNumber ? "1" : "the next stop."
    func instruction(_ y: Int, intended: Bool, aligned: Bool = true) -> ProofPage {
        var page = ProofPage()
        page.line(start, y: y, size: 10)
        let indent = intended && margin == .indentedHeader ? 14 : 0
        page.line(end, y: y - 14, x: aligned ? 72 + indent : 310, size: 10)
        if intended {
            page.line("Wait for the light.", y: y - 50)
            if margin == .indentedHeader {
                // A 14-point indent fits the body measure but exceeds the small print's own size.
                page.line("Write down the result.", y: y - 100)
                page.line("Close the cover.", y: y - 150)
            }
        }
        return page
    }

    var neighbor = ProofPage()
    neighbor.line(start, y: 750, size: 10)
    neighbor.line("Other settings.", y: 600, size: 10)
    let other = instruction(550, intended: false)
    func source(_ y: Int) -> SourcePDF {
        let first = instruction(y, intended: true)
        return SourcePDF(data: SyntheticPDF.render([first, neighbor, other]), permit: permit)
    }
    let before = source(680)
    let intended = SourcePosition(page: 0, offset: 0)
    let saved = try await before.readingPage(at: 0).passage(at: intended)
    try #require(saved.quote == "\(start) \(end)")
    try #require(try await before.resolve(saved) == .exact(intended))
    // The top line now looks like the facing header or the last line like a page number.
    let height = pageNumber ? 78 : 750
    let separate = instruction(height, intended: false, aligned: false)
    let control = SourcePDF(data: SyntheticPDF.render([separate, neighbor]), permit: permit)
    try #require(try await control.page(at: 0).lines.map(\.text) == [start, end])
    #expect(try await control.readingPage(at: 0).blocks.map(\.text) == [pageNumber ? start : end])
    let update = source(height)
    #expect(try await update.readingPage(at: 0).blocks.first?.text == saved.quote)
    #expect(try await update.resolve(saved) == .exact(intended))
}
