import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func recoveryReplacesTheLastOfflineRollbackWithAnExplicitReconnect(scope: Protection) async throws {
    let updates: [ReferenceManual] = [.inserted, .duplicated, .deleted]
    let replies = updates.map {
        LocalPublisher.Reply(
            200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"\($0.rawValue)\""],
            body: ReferenceManual.pdf($0))
    }
    let fixture = try await SavedReader(replies + [.init(304)], scope: scope, policy: "public")
    defer { fixture.close() }
    fixture.clock.withLock { $0 = Date(timeIntervalSince1970: 1_744_170_000) }
    let first = try await fixture.save()
    let reader = try await fixture.cold(UUID())
    defer { reader.close() }
    let store = try #require(reader.library.store)
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    let holder = try await fixture.manager()
    defer { holder.close() }
    try await holder.openSaved(first.document, from: store)
    let writer = try await fixture.manager()
    defer { writer.close() }
    let permit = try writer.permit()
    try await writer.openSaved(first.document, from: store)
    for _ in updates {
        let result = try await client.check(first.document, permit: permit)
        let choice = try #require(try await writer.revisionChoices(in: store).first)
        try #require(result == .candidate(choice.id))
        let accepted = try await writer.activate(choice, in: store, resolution: .beginning)
        try #require(accepted == .displayed(choice.id))
    }
    let latest = try writer.perform(.inspect).revision
    // A is held beyond the two rollback slots. B, C and D all expire together.
    fixture.clock.withLock { $0?.addTimeInterval(60) }
    await reader.checkLibrary()
    let row = try #require(reader.library.linkedItems.first)
    try await #require(reader.openEntry(row)).value
    let rollback = try #require(reader.savedUpdate)
    try #require(rollback.isPreviousVersion && rollback.id == first.revision && rollback.reuse == .offline)
    try #require(reader.savedChange == .available && reader.savedOnline == nil)
    try #require(try await store.downloadUsage(permit: permit).count == 4)
    try #require(reader.display.reading == nil && fixture.server.requests.count == 4)
    let routes = fixture.server.activity.routed

    holder.close()
    _ = try await store.recover(permit: permit)
    try #require(try await store.downloadUsage(permit: permit).count == 3)
    try #require(!rollback.isCurrent)
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while reader.isOpening || reader.problem == nil, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(reader.savedUpdate == nil && reader.savedChange == nil && reader.savedOnline == nil)
    #expect(reader.acceptSavedUpdate(rollback) == nil && reader.reconnectInstead(of: rollback) == nil)
    #expect(!reader.isOpening && reader.display.reading == nil && reader.transfer == nil)
    #expect(fixture.server.activity.routed == routes && fixture.server.requests.count == 4)
    #expect(reader.reconnectHost == "manuals.example.com")
    #expect(reader.publisherRecoveryDocument == first.document)
    #expect(reader.problem == .publisher(.restricted))
    try #require(reader.canRetry)
    try await #require(reader.retry()).value
    #expect(reader.display.reading?.revision == latest && reader.problem == nil)
    #expect(fixture.server.requests.count == 5)
}
