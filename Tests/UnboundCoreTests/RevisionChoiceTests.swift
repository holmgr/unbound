import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func laterBelongsToOneWindowAndOnlyToTheCandidateTheReaderSaw() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let one = WindowSession(scope: .ordinary)
    let two = WindowSession(scope: .ordinary)
    let permit = try one.permit()
    let item = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    try await one.openSaved(item.id, from: store)
    try await two.openSaved(item.id, from: store)
    #expect(try await one.revisionChoices(in: store).isEmpty)
    dates.advance(60)
    _ = try await store.refreshManual(item.id, .inserted, response: dates.response("private"), permit: permit)
    let update = try #require(try await one.revisionChoices(in: store).first)
    #expect(!update.isDeferred && update.action == .viewUpdate && update.reuse == .offline)
    #expect(update.verifiedAt == dates.now)
    await #expect(throws: ReadingError.stale) { try await two.later(update, in: store) }
    try await one.later(update, in: store)
    #expect(try await one.revisionChoices(in: store).first?.isDeferred == true)
    #expect(try await two.revisionChoices(in: store).first?.isDeferred == false)
    one.close()
    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let restored = WindowSession(scope: .ordinary, id: one.id)
    try await restored.openSaved(item.id, from: cold, restoring: true)
    #expect(try restored.perform(.read).revision == item.revision)
    let offered = try #require(try await restored.revisionChoices(in: cold).first)
    #expect(offered.isDeferred && offered.id == update.id)
    await #expect(throws: ReadingError.stale) { try await restored.later(update, in: cold) }
    dates.advance(60)
    _ = try await cold.refreshManual(
        item.id, .deleted, response: dates.response("max-age=20,must-revalidate"), permit: restored.permit())
    let next = try #require(try await restored.revisionChoices(in: cold).first)
    #expect(next.id != offered.id && !next.isDeferred)
    #expect(next.reuse == .offlineUntil(dates.now.addingTimeInterval(20)))
    await #expect(throws: ReadingError.stale) { try await restored.later(offered, in: cold) }
    dates.advance(20)
    #expect(try await restored.revisionChoices(in: cold).first?.reuse == .connectionRequired)
    two.close()
    restored.close()
}

@Test(.libraryFixture) @MainActor
func lockedReadersAndAnOnlineOnlyChangeCannotExposeAPreviousUpdateOffer() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let reader = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await reader.unlock()
    let permit = try reader.permit()
    let item = try await store.saveTestManual(.original, response: dates.response("private"), permit: permit)
        .item
    try await reader.openSaved(item.id, from: store)
    _ = try await store.refreshManual(item.id, .inserted, response: dates.response("private"), permit: permit)
    let update = try #require(try await reader.revisionChoices(in: store).first)
    let check = try await store.prepareRefresh(item.id, permit: permit)
    _ = try await store.finishOnlineCheck(
        check, response: dates.response("no-store"), bytes: ReferenceManual.pdf(.deleted))
    #expect(try await reader.revisionChoices(in: store).isEmpty)
    await #expect(throws: ReadingError.stale) { try await reader.later(update, in: store) }
    reader.lock()
    await #expect(throws: ReadingError.locked) { try await reader.revisionChoices(in: store) }
    await #expect(throws: ReadingError.locked) { try await reader.later(update, in: store) }
    reader.close()
}
