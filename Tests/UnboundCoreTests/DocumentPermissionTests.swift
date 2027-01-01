import Foundation
import PDFKit
import Testing
import UnboundFixtures

@testable import UnboundCore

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

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [200, 304]) @MainActor
func aNoCopyEditionCanMatchAWithdrawalWithoutExtractingText(scope: Protection, status: Int) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let bytes = try limitedPDF(locked: false)
    let link = try PublisherURL("https://manuals.example.com/limited")
    let pending = try await p.store.startLink(link, response: p.dates.response("public"), permit: p.permit)
    try await p.store.append(bytes, to: pending.ticket)
    let original = try await p.store.finishLink(pending).item
    try await p.reader.openSaved(original.id, from: p.store)
    let reading = try await p.reader.showPage(2)
    try #require(!reading.summary.allowsCopy && reading.page.warning == .restricted)
    let first = try await p.store.prepareRefresh(original.id, permit: p.permit)
    defer { first.activity.finish() }
    _ = try await p.store.validateFixture(first, dates: p.dates, headers: ["Cache-Control": "no-store"])

    p.dates.advance(60)
    let restored = try await p.store.prepareRefresh(original.id, permit: p.permit)
    defer { restored.activity.finish() }
    let transfer = try await p.store.startResponse(restored, response: p.dates.response("public"))
    try await p.store.append(bytes, to: transfer.ticket)
    guard case .candidate(let next) = try await p.store.finishResponse(transfer) else {
        Issue.record("The new download needs an independent revision")
        return
    }

    p.dates.advance(60)
    let check = try await p.store.prepareRefresh(original.id, permit: p.permit)
    defer { check.activity.finish() }
    if status == 304 {
        _ = try await p.store.validateFixture(check, dates: p.dates, headers: ["Cache-Control": "no-store"])
    } else {
        _ = try await p.store.finishOnlineCheck(check, response: p.dates.response("no-store"), bytes: bytes)
    }
    let record = try await p.store.storedLink(original.id, permit: p.permit)
    #expect(record.onlineMatches == [next, original.revision])
    #expect(record.defaultRevision == original.revision && record.publisher == next)
    #expect(!record.hasOnlineUpdate(for: original.revision))
    #expect(
        record.revisions.values.allSatisfy {
            $0.body == nil && $0.detached == nil && $0.title == nil && !$0.response.policy.allowsStorage
        })
    let view = try p.reader.perform(.read)
    #expect(view.anchor == reading.anchor && view.mode == .original && view.page.blocks.isEmpty)
    #expect(throws: ReadingError.restricted) { try p.reader.perform(.copy) }
}
