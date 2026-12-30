import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

extension LibraryStore {
    func refreshManual(
        _ id: UUID, _ revision: ReferenceManual, response: Representation, permit: SessionPermit
    ) async throws -> RefreshResult {
        let attempt = try await prepareRefresh(id, permit: permit)
        let transfer = try startResponse(attempt, response: response)
        try append(ReferenceManual.pdf(revision), to: transfer.ticket)
        return try await finishResponse(transfer)
    }
}

@Test(.libraryFixture) @MainActor
func changedBodyBecomesPublisherWithoutMovingEitherReaderOrFreshOpens() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let one = WindowSession(scope: .ordinary)
    let two = WindowSession(scope: .ordinary)
    let permit = try one.permit()
    let first = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    try await one.openSaved(first.id, from: store)
    try await two.openSaved(first.id, from: store)
    let position = SourcePosition(page: 1, offset: 334)
    try await one.showPage(1, at: position)
    dates.advance(500)
    let response = try dates.response("max-age=90", etag: "\"b\"")
    let result = try await store.refreshManual(first.id, .inserted, response: response, permit: permit)
    let item = try await store.item(first.id, permit: permit)
    #expect(result == .candidate(item.publisher))
    #expect(item.publisher != first.revision)
    #expect(item.revision == first.revision)
    #expect(item.verifiedAt == first.verifiedAt)
    #expect(item.publisherVerifiedAt == dates.now)
    #expect(try one.perform(.read).anchor == position)
    #expect(try two.perform(.read).revision == first.revision)
    let third = WindowSession(scope: .ordinary)
    #expect(try await third.openSaved(first.id, from: store).revision == first.revision)
    let latest = try await store.prepareRefresh(first.id, permit: permit)
    #expect(latest.conditions(for: response.effective)["If-None-Match"] == "\"b\"")
    #expect(latest.conditions(for: latest.source).isEmpty)
    #expect(space.files.filter { $0.pathExtension == "body" }.count == 2)
    one.close()
    two.close()
    third.close()
}

@Test(.libraryFixture) @MainActor
func identicalBytesUpdateMetadataWithoutAllocatingRevisionOrTrustingAChangedValidator() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    let permit = try reader.permit()
    let first = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    let originalBody = try #require(space.files.first { $0.pathExtension == "body" })
    dates.advance(10)
    let missing = Representation(
        effective: try PublisherURL("https://cdn.example.com/guide.pdf"), headers: [:], requested: dates.now,
        received: dates.now)
    let result = try await store.refreshManual(first.id, .original, response: missing, permit: permit)
    #expect(result == .unchanged)
    let updated = try await store.item(first.id, permit: permit)
    #expect(updated.publisher == first.revision)
    #expect(updated.verifiedAt == dates.now)
    #expect(space.files.filter { $0.pathExtension == "body" } == [originalBody])
    let attempt = try await store.prepareRefresh(first.id, permit: permit)
    #expect(attempt.conditions(for: missing.effective).isEmpty)
    try FileManager.default.removeItem(at: originalBody)
    dates.advance(10)
    let same = try await store.refreshManual(
        first.id, .original, response: dates.response("no-cache"), permit: permit)
    #expect(same == .unchanged)
    let repaired = try await store.item(first.id, permit: permit)
    #expect(repaired.publisher == first.revision)
    #expect(repaired.byteCount == first.byteCount)
    #expect(repaired.reuse == .connectionRequired)
    #expect(space.files.filter { $0.pathExtension == "body" }.count == 1)
    reader.close()
}

@Test(.libraryFixture) @MainActor
func supersededAttemptCannotOverwriteNewerResultsEvenAcrossStoreInstances() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let other = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    let permit = try reader.permit()
    let first = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    let old = try await store.prepareRefresh(first.id, permit: permit)
    let transfer = try await store.startResponse(old, response: dates.response("private"))
    try await store.append(ReferenceManual.pdf(.inserted), to: transfer.ticket)
    dates.advance(10)
    let latest = try await other.refreshManual(
        first.id, .deleted, response: dates.response("public", etag: "\"c\""), permit: permit)
    await #expect(throws: ReadingError.stale) { try await store.finishResponse(transfer) }
    await #expect(throws: ReadingError.stale) {
        try await store.startResponse(old, response: dates.response("public"))
    }
    let entry = try await store.item(first.id, permit: permit)
    #expect(latest == .candidate(entry.publisher))
    #expect(!space.files.contains { $0.pathExtension == "partial" })
    #expect(space.files.filter { $0.pathExtension == "body" }.count == 2)
    reader.close()
}

@Test(.libraryFixture) @MainActor
func preparedViewsLoseReusePermissionWhenAnIdenticalResponseNowRequiresValidation() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    let permit = try reader.permit()
    let id = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item.id
    try await reader.openSaved(id, from: store)
    let position = SourcePosition(page: 1, offset: 334)
    try await reader.showPage(1, at: position)
    try await store.save(reader.captureProgress(.focusedNavigation))
    let pending = try await store.reopen(id, permit: permit)
    dates.advance(10)
    _ = try await store.refreshManual(id, .original, response: dates.response("no-cache"), permit: permit)
    await #expect(throws: ReadingError.restricted) { try await reader.open(pending) }
    #expect(try reader.perform(.read).anchor == position)
    let metadata = try space.files.filter { $0.pathExtension != "body" }.map { try Data(contentsOf: $0) }
    #expect(metadata.allSatisfy { $0.range(of: Data("Compare the two readings".utf8)) == nil })
}
