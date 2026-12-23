import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func acceptBInOneReaderCloseALastValidateBAndRestoreEachWindowOffline() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let one = WindowSession(scope: .ordinary)
    let other = WindowSession(scope: .ordinary)
    let grant = try one.permit()
    let item = try await store.saveTestManual(.original, response: dates.response("public"), permit: grant)
        .item
    try await one.openSaved(item.id, from: store)
    try await other.openSaved(item.id, from: store)
    let original = SourcePosition(page: 1, offset: 334)
    let inserted = SourcePosition(page: 2, offset: 334)
    try await one.showPage(1, at: original)
    var style = ReaderStyle()
    style.pointSize = 23
    try one.perform(.style(style))
    try one.perform(.appearance(.dark))
    try one.perform(.mode(.original))
    try await other.showPage(3)
    let late = try other.captureProgress(.focusedNavigation)
    dates.advance(500)
    _ = try await store.refreshManual(
        item.id, .inserted, response: dates.response("public", etag: "\"b\""), permit: grant)
    let offered = try #require(try await one.revisionChoices(in: store).first)
    await #expect(throws: ReadingError.stale) { try await other.activate(offered, in: store) }
    let result = try await one.activate(offered, in: store)
    #expect(result == .displayed(offered.id))
    let reading = try one.perform(.inspect)
    #expect(reading.anchor == inserted)
    #expect(reading.revision == offered.id)
    #expect(reading.style == style && reading.appearance == .dark && reading.mode == .original)
    #expect(try other.perform(.inspect).revision == item.revision)
    #expect(try await store.item(item.id, permit: grant).revision == offered.id)
    let next = SourcePosition(page: 2, offset: 336)
    try one.perform(.move(revision: offered.id, to: next))
    try await store.save(one.captureProgress(.focusedNavigation))
    one.close()
    try await store.save(late)
    try await store.save(other.captureProgress(.restoreWindow))
    let validation = try await store.prepareRefresh(item.id, permit: other.permit())
    #expect(validation.publisher == offered.id)
    dates.advance(500)
    #expect(try await store.validateFixture(validation, dates: dates) == .unchanged)
    other.close()
    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let fresh = WindowSession(scope: .ordinary)
    let resumed = try await fresh.openSaved(item.id, from: cold)
    #expect(resumed.revision == offered.id && resumed.anchor == next)
    let restored = WindowSession(scope: .ordinary, id: other.id)
    let older = try await restored.openSaved(item.id, from: cold, restoring: true)
    #expect(older.revision == item.revision && older.page.index == 3)
    #expect(try await restored.revisionChoices(in: cold).first?.id == offered.id)
    restored.close()
    fresh.close()
}

@Test(.libraryFixture) @MainActor
func duplicatedAndDeletedPassagesRequireConsentBeforeChangingTheDefault() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    let grant = try reader.permit()
    let item = try await store.saveTestManual(.original, response: dates.response("public"), permit: grant)
        .item
    try await reader.openSaved(item.id, from: store)
    let anchor = SourcePosition(page: 1, offset: 334)
    try await reader.showPage(1, at: anchor)
    _ = try await store.refreshManual(item.id, .duplicated, response: dates.response("public"), permit: grant)
    let duplicated = try #require(try await reader.revisionChoices(in: store).first)
    let choices = [anchor, SourcePosition(page: 2, offset: 334)]
    #expect(try await reader.activate(duplicated, in: store) == .needsChoice(.ambiguous(choices)))
    #expect(try reader.perform(.read).anchor == anchor)
    #expect(try await store.item(item.id, permit: grant).revision == item.revision)
    await #expect(throws: ReadingError.invalidPosition) {
        try await reader.activate(
            duplicated, in: store, resolution: .match(SourcePosition(page: 1, offset: 0)))
    }
    _ = try await store.refreshManual(item.id, .deleted, response: dates.response("public"), permit: grant)
    await #expect(throws: ReadingError.stale) {
        try await reader.activate(duplicated, in: store, resolution: .match(anchor))
    }
    let deleted = try #require(try await reader.revisionChoices(in: store).first)
    #expect(try await reader.activate(deleted, in: store) == .needsChoice(.missing(section: nil)))
    #expect(try reader.perform(.read).revision == item.revision)
    #expect(try await reader.activate(deleted, in: store, resolution: .beginning) == .displayed(deleted.id))
    #expect(try reader.perform(.read).page.index == 0)
    reader.close()
}

@Test(.libraryFixture) @MainActor
func expiredCandidateAndLockCannotChangeTheDisplayedOrDefaultRevision() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let reader = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await reader.unlock()
    let grant = try reader.permit()
    let item = try await store.saveTestManual(.original, response: dates.response("private"), permit: grant)
        .item
    try await reader.openSaved(item.id, from: store)
    _ = try await store.refreshManual(
        item.id, .inserted, response: dates.response("max-age=20,must-revalidate"), permit: grant)
    let offer = try #require(try await reader.revisionChoices(in: store).first)
    dates.advance(20)
    await #expect(throws: ReadingError.restricted) { try await reader.activate(offer, in: store) }
    #expect(try reader.perform(.read).revision == item.revision)
    #expect(try await store.item(item.id, permit: grant).revision == item.revision)
    reader.lock()
    await #expect(throws: ReadingError.locked) { try await reader.activate(offer, in: store) }
    reader.close()
}

@Test(.libraryFixture) @MainActor
func readerMayChooseOneOfTheVerifiedPassagesButCannotInventADestination() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    let grant = try reader.permit()
    let item = try await store.saveTestManual(.original, response: dates.response("public"), permit: grant)
        .item
    try await reader.openSaved(item.id, from: store)
    try await reader.showPage(1, at: SourcePosition(page: 1, offset: 334))
    _ = try await store.refreshManual(item.id, .duplicated, response: dates.response("public"), permit: grant)
    let choice = try #require(try await reader.revisionChoices(in: store).first)
    let second = SourcePosition(page: 2, offset: 334)
    let nearby = SourcePosition(page: 2, offset: 335)
    await #expect(throws: ReadingError.invalidPosition) {
        try await reader.activate(choice, in: store, resolution: .match(nearby))
    }
    #expect(try reader.perform(.read).revision == item.revision)
    #expect(try await reader.activate(choice, in: store, resolution: .match(second)) == .displayed(choice.id))
    #expect(try reader.perform(.read).anchor == second)
    reader.close()
}
