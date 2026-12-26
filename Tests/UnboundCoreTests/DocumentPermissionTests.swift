import Foundation
import PDFKit
import Testing
import UnboundCore
import UnboundFixtures

@MainActor
private func limitedPDF(locked: Bool) throws -> Data {
    let source = try #require(PDFDocument(data: ReferenceManual.pdf(.original)))
    return try #require(
        source.dataRepresentation(options: [
            PDFDocumentWriteOption.ownerPasswordOption: UUID().uuidString,
            PDFDocumentWriteOption.userPasswordOption: locked ? UUID().uuidString : "",
            PDFDocumentWriteOption.accessPermissionsOption: NSNumber(value: 0),
        ]))
}

@Test @MainActor
func restoredReaderModeHonorsTheSourceCopyRestriction() async throws {
    let owner = WindowSession(scope: .ordinary)
    let reading = try await owner.open(OpenPDF(data: limitedPDF(locked: false), mode: .reader))
    try #require(!reading.summary.allowsCopy)
    #expect(reading.page.warning == .restricted)
    #expect(reading.page.blocks.isEmpty)
    #expect(reading.mode == .original)
    #expect(throws: ReadingError.restricted) { try owner.perform(.mode(.reader)) }
    #expect(throws: ReadingError.restricted) { try owner.perform(.copy) }
    await #expect(throws: ReadingError.restricted) { try await owner.find("gauge") }
    await #expect(throws: ReadingError.restricted) { try await owner.contents() }
    let page = try await owner.showPage(2)
    #expect(page.mode == .original && page.page.blocks.isEmpty)
}

@Test @MainActor
func passwordProtectedSourceLeavesTheCurrentReadingIntact() async throws {
    let owner = WindowSession(scope: .ordinary)
    let current = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let locked = try limitedPDF(locked: true)
    await #expect(throws: PDFReadError.passwordRequired) { try await owner.open(OpenPDF(data: locked)) }
    #expect(try owner.perform(.read).revision == current.revision)
}

@Test @MainActor
func surveyHonorsPasswordAndCopyRestrictions() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let locked = try limitedPDF(locked: true)
    await #expect(throws: PDFReadError.passwordRequired) {
        try await SurveyMetrics.measure(locked, permit: permit)
    }
    let report = try await SurveyMetrics.measure(limitedPDF(locked: false), permit: permit)
    #expect(report.pages == 4 && report.warnings == [.restricted: 4])
    #expect(report.source == 0 && report.mapped == 0 && report.blocks.isEmpty)
    #expect(report.hyphens == 0)
}
