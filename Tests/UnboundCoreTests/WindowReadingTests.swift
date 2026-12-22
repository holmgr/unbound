import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@MainActor
private final class FixtureOwner: SessionAuthenticating {
    func authenticate() async throws -> SymmetricKey { SymmetricKey(size: .bits256) }
    func cancel() {}
}

@Test @MainActor
func firstReadablePageHonorsTheRequestedPositionAndProtectsThePreviousViewOnFailure() async throws {
    let owner = WindowSession(scope: .ordinary)
    let request = OpenPDF(
        data: ReferenceManual.pdf(.original), position: SourcePosition(page: 1, offset: 322))
    let reading = try await owner.open(request)
    #expect(reading.page.index == 1)
    #expect(reading.anchor == SourcePosition(page: 1, offset: 322))
    #expect(reading.summary.pageCount == 4)
    #expect(reading.mode == .reader)
    #expect(try owner.originalBytes(for: reading.revision) == request.data)
    await #expect(throws: PDFReadError.invalid) { try await owner.open(OpenPDF(data: Data())) }
    #expect(try owner.perform(.read).anchor == reading.anchor)
    await #expect(throws: PDFReadError.pageOutOfBounds) { try await owner.showPage(8) }
    #expect(try owner.perform(.read).anchor == reading.anchor)
    let next = try await owner.showPage(2)
    #expect(next.page.warning == .graphics)
    #expect(next.anchor.page == 2)
    #expect(next.revision == reading.revision)
    #expect(throws: ReadingError.stale) { try owner.originalBytes(for: UUID()) }
}

@Test @MainActor
func staleOpenRequestsCannotReplaceTheDisplayedRevision() async throws {
    let window = WindowSession(scope: .ordinary)
    let first = try window.beginOpen()
    let current = try window.beginOpen()
    let book = OpenPDF(data: ReferenceManual.pdf(.original))
    let loaded = try await window.open(book, ticket: current)
    await #expect(throws: ReadingError.stale) { try await window.open(book, ticket: first) }
    await #expect(throws: ReadingError.stale) { try await window.open(book, ticket: current) }
    let pending = try window.beginOpen()
    window.cancelOpen()
    await #expect(throws: ReadingError.stale) { try await window.open(book, ticket: pending) }
    #expect(try window.perform(.inspect).revision == loaded.revision)
}

@Test @MainActor
func relockingInvalidatesTheBodyAndAllReadingQueries() async throws {
    let window = WindowSession(scope: .protected, authenticator: FixtureOwner())
    let request = OpenPDF(data: ReferenceManual.pdf(.original))
    await #expect(throws: ReadingError.locked) { try await window.open(request) }
    try await window.unlock()
    let revision = try await window.open(request).revision
    let ticket = try window.beginOpen()
    window.lock()
    #expect(throws: ReadingError.locked) { try window.originalBytes(for: revision) }
    await #expect(throws: ReadingError.locked) { try await window.showPage(1) }
    try await window.unlock()
    #expect(throws: ReadingError.empty) { try window.perform(.inspect) }
    await #expect(throws: ReadingError.stale) { try await window.open(request, ticket: ticket) }
}
