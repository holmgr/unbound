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
