import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@Test @MainActor
func benchmarkManualIncludesThreeHundredPositionedTextPages() async throws {
    let owner = WindowSession(scope: .ordinary)
    let data = ScaleManual.text()
    #expect(data.count < 25_000_000)
    let reading = try await owner.open(OpenPDF(data: data))
    try #require(reading.summary.pageCount == 300)
    #expect(reading.page.warning == nil)
    #expect(reading.page.blocks.first?.text == "Station 1")
    let last = try await owner.showPage(299)
    #expect(last.page.blocks.first?.text == "Station 300")
    #expect(last.page.warning == nil)
    #expect(last.page.blocks.count >= 8)
    let batch = try await owner.slice(pages: 267..<299, for: reading.revision)
    #expect(try owner.read(batch).text.contains("Station 299"))
    await #expect(throws: PDFReadError.tooLarge) {
        try await owner.slice(pages: 267..<300, for: reading.revision)
    }
    owner.close()
}

@Test @MainActor
func illustratedBenchmarkContainsRealImageObjectsAcrossOneHundredMiB() async throws {
    let owner = WindowSession(scope: .ordinary)
    let data = ScaleManual.illustrated()
    try #require((104_857_600...105_906_176).contains(data.count))
    let reading = try await owner.open(OpenPDF(data: data))
    #expect(reading.summary.pageCount == 32)
    #expect(reading.page.warning == .graphics)
    let last = try await owner.showPage(31)
    #expect(last.page.warning == .graphics)
    #expect(last.page.blocks.first?.text == "Chart 32")
    owner.close()
}
