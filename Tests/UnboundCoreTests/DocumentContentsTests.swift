import Foundation
import PDFKit
import Testing

@testable import UnboundCore
@testable import UnboundFixtures

private func outlineManual() throws -> Data {
    var firstPage = ProofPage()
    firstPage.line("The table of contents is in the outline.", y: 680)
    var second = ProofPage()
    second.line("Reading the water", y: 674, size: 25, face: .heading)
    second.paragraph(["Watch the painted numbers.", "Write the reading in your notebook."], y: 610)
    second.line("A second observation", y: 535, size: 18, face: .heading)
    second.paragraph(["Wait for the wash.", "Compare the readings."], y: 497)
    // PDFKit's dataRepresentation() discarded the added outline on this OS.
    // Write a real /Dest, an internal GoTo action and a URL action explicitly.
    let data = SyntheticPDF.render(
        [firstPage, second],
        outline: [
            "<< /Type /Outlines /First 13 0 R /Last 15 0 R /Count 3 >>",
            "<< /Parent 12 0 R /Title (  The day\\n begins  ) /Dest [10 0 R /XYZ 0 738 null] /First 14 0 R /Last 14 0 R /Count 1 /Next 15 0 R >>",
            "<< /Parent 13 0 R /Title (A second observation) /A << /S /GoTo /D [10 0 R /XYZ 72 549 null] >> >>",
            "<< /Parent 12 0 R /Prev 13 0 R /Title (Publisher website) /A << /S /URI /URI (https://manual.invalid/) >> >>",
        ])
    let check = try #require(PDFDocument(data: data))
    let first = try #require(check.outlineRoot)
    #expect(first.numberOfChildren == 2)
    let target = try #require(first.child(at: 0)?.destination?.page)
    #expect(target.document === check)
    return data
}

@Test @MainActor
func documentContentsPrefersLocalOutlineDestinationsAndKeepsTheSelectedView() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: outlineManual(), mode: .original))
    try await display.presentCurrent()
    let contents = try await owner.contents()
    #expect(contents.source == .outline)
    #expect(contents.chapters.map(\.title) == ["The day begins", "A second observation"])
    #expect(contents.chapters.map(\.level) == [0, 1])
    #expect(!contents.truncated)
    let nested = try #require(contents.chapters.last)
    try await display.visit(nested)
    let current = try #require(display.reading)
    #expect(current.anchor.page == 1 && current.mode == .original)
    #expect(current.page.blocks.first { $0.text == "A second observation" }?.id == current.anchor)
    try await display.setMode(.reader)
    #expect(display.focus?.position == current.anchor)
}

@Test @MainActor
func documentContentsFindsHeadingsWithoutLosingPlaceAndRejectsStaleDestinations() async throws {
    let owner = WindowSession(scope: .ordinary)
    let other = WindowSession(scope: .ordinary)
    defer {
        owner.close()
        other.close()
    }
    let request = OpenPDF(data: ReferenceManual.pdf(.original))
    let original = try await owner.open(request)
    var progress: [Int] = []
    let contents = try await owner.contents { page, count in
        #expect(count == 4)
        progress.append(page)
    }
    #expect(progress == [1, 2, 3, 4])
    #expect(contents.source == .headings)
    #expect(
        contents.chapters.map(\.title) == [
            "A Field Guide to Tides", "Before you begin", "Reading the water", "A second observation",
            "At the harbor wall", "Keeping a notebook",
        ])
    #expect(contents.chapters.map(\.page) == [0, 0, 1, 1, 2, 3])
    #expect(try owner.perform(.inspect).anchor == original.anchor)
    let selected = try #require(contents.chapters.first { $0.title == "A second observation" })
    let reading = try await owner.visit(selected)
    #expect(reading.anchor == reading.page.blocks.first { $0.text == selected.title }?.id)
    try await other.open(request)
    await #expect(throws: ReadingError.stale) { try await other.visit(selected) }
    try await owner.open(request)
    await #expect(throws: ReadingError.stale) { try await owner.visit(selected) }
    var page = ProofPage()
    page.line("Simple prose.", y: 641)
    try await owner.open(OpenPDF(data: SyntheticPDF.render([page])))
    #expect(try await owner.contents().chapters.isEmpty)
}

@Test @MainActor
func documentContentsChecksForCancellationAndRevocationBetweenPages() async throws {
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { owner.close() }
    await #expect(throws: ReadingError.locked) { try await owner.contents() }
    try await owner.unlock()
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let chapter = try #require(try await owner.contents().chapters.first)
    let task = Task {
        try await owner.contents { _, _ in withUnsafeCurrentTask { $0?.cancel() } }
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    var visited = 0
    await #expect(throws: ReadingError.locked) {
        try await owner.contents { page, _ in
            visited = page
            if page == 2 { owner.lock() }
        }
    }
    #expect(visited == 2)
    await #expect(throws: ReadingError.locked) { try await owner.visit(chapter) }
}

@Test @MainActor
func documentContentsBoundsAnOversizedOutlineAndUsesCoordinatesForAnUnnamedHeading() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    var page = ProofPage()
    page.line("Earlier text", y: 680)
    page.line("A point of interest", y: 535)
    let count = 2049
    let first = 11
    let last = first + count - 1
    var entries = ["<< /Type /Outlines /First \(first) 0 R /Last \(last) 0 R /Count \(count) >>"]
    for index in first...last {
        let next = index == last ? "" : "/Next \(index + 1) 0 R"
        let prev = index == first ? "" : "/Prev \(index - 1) 0 R"
        entries.append(
            "<< /Parent 10 0 R /Title (Record \(index)) /Dest [8 0 R /XYZ 72 549 null] \(prev) \(next) >>")
    }
    try await owner.open(OpenPDF(data: SyntheticPDF.render([page], outline: entries)))
    let contents = try await owner.contents()
    #expect(contents.source == .outline && contents.truncated)
    #expect(contents.chapters.count == 2048)
    let chapter = try #require(contents.chapters.last)
    let reading = try await owner.visit(chapter)
    let line = try #require(reading.page.blocks.first { $0.text == "A point of interest" })
    #expect(reading.anchor == line.id)
}
