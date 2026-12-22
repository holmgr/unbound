import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(arguments: [Protection.ordinary, .protected]) @MainActor
func manualOnlyLinksPersistConsentAndRefuseAnAutomaticAttemptBeforeConnecting(scope: Protection) async throws
{
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let owner = StorageOwner()
    let store = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let server = try await LocalPublisher.start([
        .manual(.original, policy: "max-age=1", etag: "\"a\""),
        .init(304), .manual(.inserted, policy: "public", etag: "\"b\""), .init(304),
    ])
    defer { server.stop() }
    let first = WindowSession(scope: scope, authenticator: owner)
    if scope == .protected { try await first.unlock() }
    let source = try PublisherURL("https://manuals.example.com/current")
    let opened = try await first.openLink(
        source, using: LinkedLibrary(store: store, route: server.route), updates: .manualOnly)
    let item = try #require(opened.item)
    #expect(item.updates == .manualOnly)
    let old = try first.permit()
    first.close()
    dates.advance(500)
    let cold = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let client = LinkedLibrary(store: cold, route: server.route)
    let reader = WindowSession(scope: scope, authenticator: owner)
    defer { reader.close() }
    if scope == .protected { try await reader.unlock() }
    let grant = try reader.permit()
    await #expect(throws: ReadingError.stale) {
        try await cold.setUpdates(.automatic, for: item.id, permit: old)
    }
    try await reader.openSaved(item.id, from: cold)
    await #expect(throws: ReadingError.restricted) {
        try await client.check(item.id, permit: grant, automatic: true)
    }
    let before = try await cold.item(item.id, permit: grant)
    #expect(
        before.updates == .manualOnly && before.lastAttempt == item.lastAttempt && before.lastFailure == nil)
    #expect(server.requests.count == 1)
    #expect(try await client.check(item.id, permit: grant) == .unchanged)
    #expect(try await cold.item(item.id, permit: grant).updates == .manualOnly)
    dates.advance(6)
    try await cold.setUpdates(.automatic, for: item.id, permit: grant)
    let result = try await client.check(item.id, permit: grant, automatic: true)
    let candidate = try #require(try await reader.revisionChoices(in: cold).first)
    #expect(result == .candidate(candidate.id))
    try await cold.setUpdates(.manualOnly, for: item.id, permit: grant)
    await #expect(throws: ReadingError.restricted) {
        try await client.check(item.id, permit: grant, automatic: true)
    }
    #expect(try await client.check(item.id, permit: grant) == .unchanged)
    #expect(try await store.item(item.id, permit: grant).updates == .manualOnly)
    #expect(try reader.perform(.read).revision == item.revision)
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"a\"", "\"b\""])
}

@Test @MainActor
func updateConsentBelongsToOneLinkAndUnknownConsentIsManualOnly() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let a = try await store.saveTestManual(.original, response: dates.response("public"), permit: grant).item
    let b = try await store.saveTestManual(.inserted, response: dates.response("public"), permit: grant).item
    #expect(a.updates == .automatic && b.updates == .automatic)
    try await store.setUpdates(.manualOnly, for: a.id, permit: grant)
    #expect(try await store.item(a.id, permit: grant).updates == .manualOnly)
    #expect(try await store.item(b.id, permit: grant).updates == .automatic)
    let files = ManagedFiles(root: space.root, scope: .ordinary)
    try CatalogDatabase.transaction(files, .write, permit: grant) { db in
        var record = try db.document(b.id)
        record.updatePreference = nil
        try db.save(record)
    }
    #expect(try await store.item(b.id, permit: grant).updates == .manualOnly)
    await #expect(throws: StorageFailure.notFound) {
        try await store.setUpdates(.automatic, for: UUID(), permit: grant)
    }
    let other = LibraryStore(root: space.root, scope: .protected)
    await #expect(throws: ReadingError.restricted) {
        try await other.setUpdates(.automatic, for: a.id, permit: grant)
    }
}
