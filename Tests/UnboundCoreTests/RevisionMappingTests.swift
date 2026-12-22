import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

/// A live acceptance must check the same source position after extraction.
/// Opening an unavailable previous position must never select page one.
@Test @MainActor
func revisionMappingUsesOnlyVerifiedPositionsAndExplicitDecisions() async throws {
    let owner = WindowSession(scope: .ordinary)
    let opened = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    defer { owner.close() }
    let position = SourcePosition(page: 1, offset: 334)
    try await owner.showPage(1, at: position)
    let record = try owner.captureProgress(.restoreWindow).record
    let context = RevisionContext(
        permit: try owner.permit(), window: owner.id, document: opened.document, displayed: opened.revision)

    func map(
        _ bytes: Data, _ choice: RevisionResolution = .automatic, prior: SourcePosition? = nil
    ) async throws -> RevisionTarget {
        try await owner.mapRevision(record, in: bytes, context: context, resolution: choice, prior: prior)
    }

    let inserted = ReferenceManual.pdf(.inserted)
    let duplicated = ReferenceManual.pdf(.duplicated)
    let missing = ReferenceManual.pdf(.deleted)
    guard case .position(let exact) = try await map(inserted),
        case .position(nil) = try await map(duplicated, .beginning),
        case .position(let returned) = try await map(duplicated, .previousPosition, prior: position),
        case .needsChoice(.ambiguous(let matches)) = try await map(duplicated),
        let last = matches.last, case .position(let picked) = try await map(duplicated, .match(last)),
        case .needsChoice(.missing) = try await map(missing)
    else {
        Issue.record("A revision resolution changed unexpectedly")
        return
    }
    #expect(exact == SourcePosition(page: 2, offset: 334))
    #expect(returned == position && matches.count == 2 && last == picked)
    await #expect(throws: ReadingError.invalidPosition) {
        _ = try await map(duplicated, .previousPosition)
    }
    await #expect(throws: ReadingError.invalidPosition) {
        _ = try await map(duplicated, .match(SourcePosition(page: 0, offset: 0)))
    }
    #expect(try owner.perform(.read).anchor == position)
    try await owner.showPage(2)
    await #expect(throws: ReadingError.stale) { _ = try await map(inserted) }
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await owner.showPage(1, at: position)
    await #expect(throws: ReadingError.stale) { _ = try await map(inserted) }
}
