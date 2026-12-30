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

@Test(arguments: [1, 4], [false, true]) @MainActor
func promotingASubheadingCannotSendTheReaderToAnotherInlet(paragraphs: Int, reverse: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    func inlet(_ name: String, styled: Bool, separate: Bool = false) -> ProofPage {
        var page = ProofPage()
        page.line("Pump installation", y: 698, size: 22, face: .heading)
        page.line(name, y: 657, size: 11)
        if separate { page.line("Maintenance", y: 618, size: 15, face: .heading) }
        page.line("Calibration", y: 580, size: styled ? 15 : 11, face: styled ? .heading : .serif)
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
        let step = try #require(new.blocks.first { $0.text == "Record the pressure." })
        let point = step.position(atUTF16: 7)
        let section = try new.passage(at: point).section
        try #require(section == (index == north ? "Calibration" : "Pump installation"))
        choices.append(point)
    }
    let saved = try await original.readingPage(at: north).passage(at: choices[north])
    try #require(saved.section == "Pump installation" && saved.quote == "Record the pressure.")
    for record in [saved, try originalRecord(saved)] {
        #expect(try await swapped.resolve(record) == .ambiguous(choices))
        #expect(try await separate.resolve(record) == .exact(choices[north]))
    }
}
