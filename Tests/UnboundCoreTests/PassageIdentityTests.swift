import Foundation
import Testing

@testable import UnboundCore
@testable import UnboundFixtures

private func originalRecord(_ passage: Passage) throws -> Passage {
    let encoded = try JSONEncoder().encode(passage)
    var row = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    let context = try #require(row["context"] as? [String: Any])
    row["context"] = context.filter { ["quote", "offset", "section", "before", "after"].contains($0.key) }
    return try JSONDecoder().decode(Passage.self, from: JSONSerialization.data(withJSONObject: row))
}

@Test(arguments: [1, 2, 3], [false, true]) @MainActor
func promotingASubheadingCannotSendTheReaderToAnotherInlet(depth: Int, reverse: Bool) async throws {
    for paragraphs in depth == 1 ? [1, 4] : [4] {
        try await checkInlets(depth: depth, paragraphs: paragraphs, reverse: reverse)
    }
}

@MainActor private func checkInlets(depth: Int, paragraphs: Int, reverse: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    func inlet(_ name: String, styled: Bool, separate: Bool = false) -> ProofPage {
        var page = ProofPage()
        page.line("Pump installation", y: 722, size: 22, face: .heading)
        page.line(name, y: 692, size: 11)
        if separate { page.line("Replacement", y: 664, size: 15, face: .heading) }
        let headings = ["Inspection", "Maintenance", "Calibration"].suffix(depth)
        for (i, label) in headings.enumerated() {
            let y = 580 + (depth - 1 - i) * 28
            page.line(label, y: y, size: styled ? 15 : 11, face: styled ? .heading : .serif)
        }
        for i in 0..<paragraphs { page.line("Check gauge \(i).", y: 540 - 38 * i, size: 11) }
        page.line("Record the pressure.", y: 380, size: 11)
        page.line("Close the valve.", y: 340, size: 11)
        return page
    }
    func edition(promoted: Bool, separate: Bool = false) -> Data {
        let north = inlet("North inlet.", styled: promoted)
        let south = inlet("South inlet.", styled: !promoted, separate: separate)
        return SyntheticPDF.render(reverse ? [south, north] : [north, south])
    }
    let original = SourcePDF(data: edition(promoted: false), permit: permit)
    let change = edition(promoted: true)
    let swapped = SourcePDF(data: change, permit: permit)
    let separate = SourcePDF(data: edition(promoted: false, separate: true), permit: permit)
    let north = reverse ? 1 : 0
    var choices: [SourcePosition] = []
    for index in 0...1 {
        let old = try await original.readingPage(at: index)
        let new = try await swapped.readingPage(at: index)
        try #require(old.hasCompleteText && new.hasCompleteText)
        try #require(old.blocks.map(\.text) == new.blocks.map(\.text))
        let labels = try #require(new.blocks.firstIndex { $0.text == "Calibration" })
        let promoted = new.blocks[...labels].suffix(depth)
        try #require(promoted.allSatisfy { $0.kind == (index == north ? .heading : .body) })
        let step = try #require(new.blocks.first { $0.text == "Record the pressure." })
        let point = step.position(atUTF16: 7)
        let section = try new.passage(at: point).section
        try #require(section == (index == north ? "Calibration" : "Pump installation"))
        choices.append(point)
    }
    let saved = try await original.readingPage(at: north).passage(at: choices[north])
    try #require(saved.section == "Pump installation" && saved.quote == "Record the pressure.")
    for record in [saved, try originalRecord(saved)] {
        let result = try await swapped.resolve(record)
        #expect(result != .exact(choices[1 - north]))
        #expect(result == .ambiguous(choices))
        #expect(try await separate.resolve(record) == .exact(choices[north]))
    }
}

private enum EnclosingTitle: CaseIterable, Sendable {
    case body, belowChapter, belowChapterWithLongNeighbor, runningHeader
}

@Test(arguments: EnclosingTitle.allCases, [false, true]) @MainActor
private func aPromotedHeadingCanObscureAnEnclosingTitle(title: EnclosingTitle, reverse: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let nested = title == .belowChapter || title == .belowChapterWithLongNeighbor
    let closing =
        title == .belowChapterWithLongNeighbor ? String(repeating: "i", count: 97) : "Close the cap."
    func line(_ name: String, promoted: Bool) -> ProofPage {
        var page = ProofPage()
        if nested { page.line("Service manual", y: 730, size: 16, face: .heading) }
        let plain = promoted && title != .runningHeader
        page.line(
            "Supply valves", y: promoted && title == .runningHeader ? 750 : 680,
            size: plain ? 8 : 11, face: plain ? .serif : .heading)
        page.line(name, y: 630, size: 8)
        page.line("Adjustment", y: 580, size: promoted ? 11 : 8, face: promoted ? .heading : .serif)
        page.line("Read the meter.", y: 530, size: 8)
        page.line("Record the flow.", y: 480, size: 8)
        page.line(closing, y: 430, size: 8)
        return page
    }
    let offset = nested ? 75 : 60
    let first = SourcePosition(page: 0, offset: offset)
    let last = SourcePosition(page: 2, offset: offset)
    func saved(_ name: String) async throws -> Passage {
        let pdf = SourcePDF(data: SyntheticPDF.render([line(name, promoted: false)]), permit: permit)
        return try await pdf.readingPage(at: 0).passage(at: first)
    }
    let upper = try await saved("Upper line.")
    let lower = try await saved("Lower line.")
    try #require(upper == lower && upper.section == "Supply valves" && upper.quote == "Record the flow.")

    var divider = ProofPage()
    divider.line("Supply valves", y: 750, size: 11, face: .heading)
    divider.line("Inspect the piping.", y: 640, size: 8)
    let pages = [line("Upper line.", promoted: true), divider, line("Lower line.", promoted: false)]
    let bytes = SyntheticPDF.render(reverse ? Array(pages.reversed()) : pages)
    let update = SourcePDF(data: bytes, permit: permit)
    let point = reverse ? last : first
    let changed = try await update.readingPage(at: point.page)
    try #require(changed.runningHeader == (title == .runningHeader ? upper.section : nil))
    try #require(try changed.passage(at: point).section == "Adjustment")
    for record in [upper, try originalRecord(upper)] {
        #expect(try await update.resolve(record) == .ambiguous([first, last]))
    }
}

@Test(arguments: [0, 7], [ReadingBlock.Kind.body, .heading, nil]) @MainActor
func aLegacyParagraphMustCoverTheOriginalSourceBeforeTheQuote(delta: Int, following: ReadingBlock.Kind?)
    async throws
{
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let entire = "N" + String(repeating: "i", count: 95)
    func page(_ text: String, introduction: Bool = false) -> ProofPage {
        var page = ProofPage()
        if introduction { page.line("Just added.", y: 715, size: 3) }
        page.line(text, y: 680, size: 3)
        page.line("Record the water level at noon.", y: 560, size: 3)
        if following == .body { page.line("Close the cover.", y: 500, size: 3) }
        if following == .heading { page.line("Closing the cover", y: 500, size: 4, face: .heading) }
        return page
    }
    func saved(_ page: ProofPage) async throws -> Passage {
        let pdf = SourcePDF(data: SyntheticPDF.render([page]), permit: permit)
        let first = try await pdf.readingPage(at: 0)
        let step = try #require(first.blocks.first { $0.text == "Record the water level at noon." })
        try #require(first.blocks.first { $0.id > step.id }?.kind == following)
        return try originalRecord(first.passage(at: step.position(atUTF16: delta)))
    }
    func updated(_ page: ProofPage) -> SourcePDF {
        SourcePDF(data: SyntheticPDF.render([ProofPage(), page]), permit: permit)
    }
    let complete = try await saved(page(entire))
    let clipped = try await saved(page("S" + entire))
    let later = try await saved(page(entire, introduction: true))
    try #require(complete.section == nil && complete.block?.offset == 97 && clipped.block?.offset == 98)
    try #require(complete.position.offset == 97 + delta && later.block?.offset == 109)
    let moved = updated(page(entire, introduction: true))
    #expect(try await moved.resolve(complete) == .exact(SourcePosition(page: 1, offset: 109 + delta)))
    #expect(try await moved.resolve(clipped) == .missing(section: nil))
    #expect(try await moved.resolve(later) == .missing(section: nil))
    #expect(try await updated(page("S" + entire)).resolve(complete) == .missing(section: nil))
    #expect(try await updated(page("S" + entire.dropFirst())).resolve(complete) == .missing(section: nil))
    let copies = SyntheticPDF.render([page(entire), page(entire, introduction: true)])
    let repeated = SourcePDF(data: copies, permit: permit)
    let choices = [complete.position, SourcePosition(page: 1, offset: 109 + delta)]
    #expect(try await repeated.resolve(complete) == .ambiguous(choices))
}

@Test(arguments: [false, true], [0, 7]) @MainActor
func aProvenLegacyParagraphCanBecomeAHeadingOnOneCopy(reverse: Bool, delta: Int) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let entire = "A" + String(repeating: "i", count: 95)
    func page(_ text: String, promoted: Bool) -> ProofPage {
        var page = ProofPage()
        page.line(text, y: 680, size: promoted ? 8 : 6, face: promoted ? .heading : .serif)
        page.line("Return the probe to the stand.", y: 630, size: 6)
        return page
    }
    func source(_ pages: [ProofPage]) -> SourcePDF {
        SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
    }
    let plain = page(entire, promoted: false)
    let heading = page(entire, promoted: true)
    let first = SourcePosition(page: 0, offset: 97 + delta)
    let second = SourcePosition(page: 1, offset: first.offset)
    let original = try await source([plain]).readingPage(at: 0)
    let saved = try original.passage(at: first)
    try #require(original.blocks.first?.kind == .body && saved.section == nil && saved.block?.offset == 97)
    let legacy = try originalRecord(saved)
    let update = source(reverse ? [plain, heading] : [heading, plain])
    let changed = try await update.readingPage(at: reverse ? 1 : 0)
    try #require(changed.blocks.first?.kind == .heading && changed.blocks.first?.text == entire)
    for record in [saved, legacy] {
        #expect(try await update.resolve(record) == .ambiguous([first, second]))
        #expect(try await source([heading]).resolve(record) == .missing(section: nil))
    }
    #expect(try await source([heading, heading]).resolve(legacy) == .missing(section: nil))

    // Sharing only the saved ending cannot establish the same promotion.
    let longer = page("B" + entire, promoted: true)
    let other = source(reverse ? [plain, longer] : [longer, plain])
    #expect(try await other.resolve(legacy) == .ambiguous([reverse ? first : second]))
    let clipped = try await source([page("B" + entire, promoted: false)]).readingPage(at: 0)
    let old = try originalRecord(clipped.passage(at: SourcePosition(page: 0, offset: 98 + delta)))
    try #require(old.block?.offset == 98)
    #expect(try await update.resolve(old) == .missing(section: nil))
}

@Test @MainActor
func synthesizedCodeIndentationCannotProveLegacySourceCoverage() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let last = String(repeating: "i", count: 87)
    func page(_ first: String, styled: Bool) -> ProofPage {
        var page = ProofPage()
        page.line(first, y: 680, x: 72, size: 8, face: .code)
        page.line(last, y: 668, x: 86, size: 8, face: .code)
        page.line("Record the pressure.", y: 615, size: 8)
        page.line("Shutdown", y: 560, size: styled ? 13 : 8, face: styled ? .heading : .serif)
        page.line("Close the valve.", y: 500, size: 8)
        return page
    }
    let original = SourcePDF(data: SyntheticPDF.render([page("NorthXYZ", styled: true)]), permit: permit)
    let selected = try await original.readingPage(at: 0)
    try #require(selected.blocks[0].text == "NorthXYZ\n   " + last)
    let saved = try originalRecord(selected.passage(at: selected.blocks[1].id))
    try #require(saved.section == nil && saved.block?.offset == 97)
    let update = SourcePDF(data: SyntheticPDF.render([page("thXYZ", styled: false)]), permit: permit)
    let current = try await update.readingPage(at: 0)
    let before = current.blocks[0].text
    try #require(before == "thXYZ\n   " + last && before == selected.blocks[0].text.suffix(96))
    try #require(before.utf16.count + 1 == saved.block?.offset)
    #expect(try await update.resolve(saved) == .missing(section: nil))
}
