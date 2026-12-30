import Foundation
import Testing

@testable import UnboundCore
@testable import UnboundFixtures

@Test(arguments: [false, true]) @MainActor
func aChangedLabelCannotConfirmTheOnlyCopyLeft(after: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let instruction = "Record the water level at noon."
    let common = String(repeating: "i", count: 96)
    func page(_ quay: String) -> ProofPage {
        var p = ProofPage()
        if !after { p.line(quay + common, y: 680, size: 6) }
        p.line(instruction, y: 610, size: 6)
        if after { p.line(common + quay, y: 540, size: 6) }
        return p
    }
    let north = page("North")
    let south = page("South")
    let original = SourcePDF(data: SyntheticPDF.render([north, south]), permit: permit)
    let selected = try await original.readingPage(at: 0)
    try #require(selected.hasCompleteText && selected.blocks.count == 2)
    let point = try #require(selected.blocks.first { $0.text == instruction }?.id)
    let passage = try selected.passage(at: point)
    try #require(passage.section == nil)
    #expect(try await original.resolve(passage) == .exact(point))
    let changed = SourcePDF(data: SyntheticPDF.render([south]), permit: permit)
    let other = try await changed.readingPage(at: 0)
    try #require(other.hasCompleteText && other.blocks.count == 2)
    try #require(other.blocks.first { $0.text == instruction }?.id == point)
    #expect(try await changed.resolve(passage) == .missing(section: nil))
    var row = try #require(
        JSONSerialization.jsonObject(with: JSONEncoder().encode(passage)) as? [String: Any])
    var context = try #require(row["context"] as? [String: Any])
    context["beforeParagraphDigest"] = nil
    context["afterDigest"] = nil
    row["context"] = context
    let older = try JSONDecoder().decode(Passage.self, from: JSONSerialization.data(withJSONObject: row))
    #expect(try await changed.resolve(older) == .missing(section: nil))
    let retained = SourcePDF(data: SyntheticPDF.render([ProofPage(), north]), permit: permit)
    let moved = SourcePosition(page: 1, offset: point.offset)
    #expect(try await retained.resolve(passage) == .exact(moved))
}

@Test(arguments: [false, true], [false, true]) @MainActor
func aHeadingCannotCorroborateAnIncompleteLegacyNeighbor(preceding: Bool, keepRoles: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let instruction = "Record the pressure."
    let common = String(repeating: "i", count: 96)
    func page(_ station: String, heading: Bool) -> ProofPage {
        var p = ProofPage()
        let label = "Calibration"
        let size = heading ? 10 : 6
        if preceding {
            p.line(station + common, y: 680, size: 6)
        } else {
            p.line(label, y: 680, size: size, face: heading ? .heading : .serif)
        }
        p.line(instruction, y: 620, size: 6)
        if preceding {
            p.line(label, y: 560, size: size, face: heading ? .heading : .serif)
        } else {
            p.line(common + station, y: 560, size: 6)
        }
        p.line("Close the valve.", y: 500, size: 6)
        return p
    }
    for heading in [false, true] {
        let north = page("North", heading: heading)
        let south = page("South", heading: heading)
        let old = SourcePDF(data: SyntheticPDF.render([north, south]), permit: permit)
        let selected = try await old.readingPage(at: 0)
        try #require(selected.blocks.count == 4 && selected.blocks[1].text == instruction)
        let label = selected.blocks[preceding ? 2 : 0]
        try #require((label.kind == .heading || label.kind == .title) == heading)
        let saved = try selected.passage(at: selected.blocks[1].id)
        var row = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        var context = try #require(row["context"] as? [String: Any])
        context["beforeParagraphDigest"] = nil
        context["afterDigest"] = nil
        if !keepRoles {
            context["beforeIsHeading"] = nil
            context["afterIsHeading"] = nil
        }
        row["context"] = context
        let older = try JSONDecoder().decode(Passage.self, from: JSONSerialization.data(withJSONObject: row))
        let changed = SourcePDF(data: SyntheticPDF.render([ProofPage(), south]), permit: permit)
        let other = try await changed.readingPage(at: 1)
        let destination = other.blocks[1].id
        let section = !preceding && heading ? other.blocks[0].id : nil
        let expected: PassageMatch = heading ? .missing(section: section) : .exact(destination)
        // Without roles, only a predecessor on an unheaded page is known
        // to be independent. The next line could have been a heading.
        let legacy: PassageMatch = preceding && !keepRoles ? .missing(section: nil) : expected
        #expect(try await changed.resolve(older) == legacy)
        #expect(try await changed.resolve(saved) == expected)
    }
}
