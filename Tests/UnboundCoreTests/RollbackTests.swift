import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func rollbackChangesOnlyTheConsentingReaderAndFutureOpensLeavingPublisherValidatorsOnB() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let one = WindowSession(scope: .ordinary)
    let other = WindowSession(scope: .ordinary)
    let permit = try one.permit()
    let first = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    try await one.openSaved(first.id, from: store)
    try await one.showPage(1, at: SourcePosition(page: 1, offset: 334))
    let response = try dates.response("public", etag: "\"b\"")
    _ = try await store.refreshManual(first.id, .inserted, response: response, permit: permit)
    let b = try #require(try await one.revisionChoices(in: store).first)
    try await one.activate(b, in: store)
    try await other.openSaved(first.id, from: store)
    try one.perform(.move(revision: b.id, to: SourcePosition(page: 2, offset: 337)))
    let prior = try #require(try await one.revisionChoices(in: store).first)
    #expect(prior.action == .rollback && prior.id == first.revision && prior.hasPreviousPosition)
    await #expect(throws: ReadingError.stale) { try await one.later(prior, in: store) }
    #expect(try await one.activate(prior, in: store) == .displayed(first.revision))
    #expect(try one.perform(.read).anchor == SourcePosition(page: 1, offset: 337))
    #expect(try other.perform(.read).revision == b.id)
    #expect(try await one.revisionChoices(in: store).first?.id == b.id)
    let status = try await store.item(first.id, permit: permit)
    #expect(status.revision == first.revision && status.publisher == b.id)
    let attempt = try await store.prepareRefresh(first.id, permit: permit)
    #expect(attempt.conditions(for: response.effective)["If-None-Match"] == "\"b\"")
    let fresh = WindowSession(scope: .ordinary)
    let reading = try await fresh.openSaved(first.id, from: store)
    #expect(reading.revision == first.revision && reading.anchor.offset == 337)
    one.close()
    other.close()
    fresh.close()
}

@Test(.libraryFixture) @MainActor
func explicitReturnToPriorCoordinatesWorksAfterThePassageWasDeleted() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    let permit = try reader.permit()
    let first = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    let original = SourcePosition(page: 1, offset: 333)
    try await reader.openSaved(first.id, from: store)
    try await reader.showPage(1, at: original)
    _ = try await store.refreshManual(first.id, .deleted, response: dates.response("public"), permit: permit)
    let update = try #require(try await reader.revisionChoices(in: store).first)
    await #expect(throws: ReadingError.invalidPosition) {
        try await reader.activate(update, in: store, resolution: .previousPosition)
    }
    try await reader.activate(update, in: store, resolution: .beginning)
    reader.close()
    let restored = WindowSession(scope: .ordinary, id: reader.id)
    try await restored.openSaved(first.id, from: store, restoring: true)
    let previous = try #require(try await restored.revisionChoices(in: store).first)
    #expect(
        try await restored.activate(previous, in: store, resolution: .previousPosition)
            == .displayed(first.revision))
    #expect(try restored.perform(.read).anchor == original)
    restored.close()
}

@Test(.libraryFixture) @MainActor
func retentionOfAnOlderBodyCannotGrantPermissionToRollBackAfterExpiry() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    let permit = try reader.permit()
    let first = try await store.saveTestManual(
        .original, response: dates.response("max-age=20, must-revalidate"), permit: permit
    ).item
    try await reader.openSaved(first.id, from: store)
    _ = try await store.refreshManual(
        first.id, .inserted, response: dates.response("private"), permit: permit)
    let update = try #require(try await reader.revisionChoices(in: store).first)
    try await reader.activate(update, in: store, resolution: .beginning)
    let previous = try #require(try await reader.revisionChoices(in: store).first)
    dates.advance(20)
    await #expect(throws: ReadingError.restricted) { try await reader.activate(previous, in: store) }
    #expect(try await store.item(first.id, permit: permit).revision == update.id)
    reader.close()
}
