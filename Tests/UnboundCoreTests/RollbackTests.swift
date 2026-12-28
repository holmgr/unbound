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

@Test(.libraryFixture, arguments: [true, false]) @MainActor
func acceptedVersionStaysReachableWhenTheNextResponseIsOnlineOnly(rolledBack: Bool) async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    try await p.manager.openSaved(p.first.id, from: p.store)
    let accepted = try await p.publish(.inserted)
    if rolledBack {
        let back = try #require(try await p.reader.revisionChoices(in: p.store).first)
        try await p.reader.activate(back, in: p.store, resolution: .beginning)
    }
    let older = rolledBack ? p.reader : p.manager
    #expect(try older.perform(.read).revision == p.first.revision)
    p.dates.advance(60)
    let server = try await LocalPublisher.start([.manual(.deleted, policy: "no-store")])
    defer { server.stop() }
    let client = LinkedLibrary(store: p.store, route: server.route)
    #expect(try await client.check(p.first.id, permit: p.permit) == .onlineOnly)

    let choices = try await older.revisionChoices(in: p.store)
    #expect(choices.map(\.id) == [accepted] && choices.map(\.action) == [.rollback])
    let choice = try #require(choices.first)
    #expect(try await older.activate(choice, in: p.store, resolution: .beginning) == .displayed(accepted))
}

@Test(.libraryFixture) @MainActor
func withheldPublisherVersionDoesNotReplaceAnEarlierChoice() async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    let ids = (0..<4).map { _ in UUID() }
    var record = try await p.store.storedLink(p.first.id, permit: p.permit)
    let shown = try record.revision(p.first.revision)
    for id in ids {
        record.revisions[id] = StoredRevision(
            id: id, title: nil, response: shown.response, body: shown.body, detached: nil)
    }
    record.defaultRevision = ids[0]
    record.publisher = ids[0]
    record.previousDefaults = [ids[1], ids[2], ids[3]]
    let context = RevisionContext(
        permit: p.permit, window: UUID(), document: record.id, displayed: shown.id)
    #expect(try record.rollbackOptions(for: context) == [ids[1], ids[2]])
    record.onlineChange = p.dates.now
    #expect(try record.rollbackOptions(for: context) == [ids[0], ids[1], ids[2]])
}

@Test(.libraryFixture) @MainActor
func rollbackAfterAnIdenticalWithdrawalKeepsTheListingInSyncWithReaderChoices() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let first = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    try await reader.openSaved(first.id, from: store)
    try await reader.showPage(1, at: SourcePosition(page: 1, offset: 334))
    dates.advance(5)
    _ = try await store.refreshManual(
        first.id, .inserted, response: dates.response("public", etag: "\"b\""), permit: permit)
    let update = try #require(try await reader.revisionChoices(in: store).first)
    try await reader.activate(update, in: store)
    dates.advance(5)
    let attempt = try await store.prepareRefresh(first.id, permit: permit)
    _ = try await store.finishOnlineCheck(
        attempt, response: dates.response("no-store"), bytes: ReferenceManual.pdf(.inserted))
    let previous = try #require(try await reader.revisionChoices(in: store).first)
    try #require(previous.id == first.revision && previous.action == .rollback)
    try await reader.activate(previous, in: store)
    let status = try await store.item(first.id, permit: permit)
    let entry = try #require(try await store.linkedItems(permit: permit).first)
    #expect(entry.revision == first.revision && entry.position?.page == 2)
    #expect(status.revision == first.revision && status.reuse == .offline)
    #expect(!status.hasOnlineUpdate && entry.hasOnlineUpdate == status.hasOnlineUpdate)
    let actions = try await reader.revisionChoices(in: store).map(\.action)
    #expect(!actions.contains(.viewUpdate) && !entry.hasUpdate)
    dates.advance(5)
    let later = try await store.prepareRefresh(first.id, permit: permit)
    _ = try await store.finishOnlineCheck(
        later, response: dates.response("no-store"), bytes: ReferenceManual.pdf(.deleted))
    let offer = try #require(try await store.linkedItems(permit: permit).first)
    #expect(try await store.item(first.id, permit: permit).hasOnlineUpdate)
    #expect(offer.hasOnlineUpdate && !offer.hasUpdate && offer.revision == first.revision)
}
