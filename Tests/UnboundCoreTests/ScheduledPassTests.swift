import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func scheduledPassDoesNotCreateAnUnusedProfileOrReadAnotherScope() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let server = try await LocalPublisher.start([])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let ordinary = WindowSession(scope: .ordinary)
    let other = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer {
        ordinary.close()
        other.close()
    }
    try await other.unlock()
    #expect(try await client.runScheduledChecks(permit: ordinary.permit()) == .finished)
    await #expect(throws: ReadingError.restricted) {
        try await client.runScheduledChecks(permit: other.permit())
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: space.root.path).isEmpty)
    #expect(server.requests.isEmpty)
}

@Test(.libraryFixture) @MainActor
func scheduledPassCatchesUpOldestFirstAndKeepsGoingAfterA404() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let seed = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""), .manual(.original, etag: "\"b\""),
        .manual(.original, etag: "\"c\""),
    ])
    defer { seed.stop() }
    var opening = PublisherRequests(seed)
    defer { opening.expectAtLeast(3) }
    let source = LinkedLibrary(store: store, route: seed.route)
    let first = try #require(
        try await reader.openLink(
            PublisherURL("https://manuals.example.com/a"), using: source
        ).item)
    dates.advance(20)
    let second = try #require(
        try await reader.openLink(
            PublisherURL("https://manuals.example.com/b"), using: source
        ).item)
    let third = try #require(
        try await reader.openLink(
            PublisherURL("https://manuals.example.com/c"), using: source
        ).item)
    try await store.setUpdates(.manualOnly, for: third.id, permit: grant)
    dates.advance(86_400)
    _ = try await store.saveTestManual(.original, response: dates.response("max-age=3600"), permit: grant)
    #expect(dates.now.timeIntervalSince(first.publisherVerifiedAt) == 86_420)
    #expect(dates.now.timeIntervalSince(second.publisherVerifiedAt) == 86_400)
    let due = try await store.dueDocuments(permit: grant)
    let ordered = due == [first.id, second.id]
    #expect(ordered)
    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let server = try await LocalPublisher.start([.init(404), .manual(.inserted, etag: "\"new\"")])
    defer { server.stop() }
    let client = LinkedLibrary(store: cold, route: server.route)
    #expect(try await client.runScheduledChecks(permit: grant, shouldDefer: { true }) == .deferred)
    #expect(server.requests.isEmpty)
    var checks = PublisherRequests(server)
    var opportunities = 0
    let result = try await client.runScheduledChecks(permit: grant) {
        // One energy check before enumeration and one per document. Inspect
        // the first attempt before a later GET can consume its scripted 404.
        opportunities += 1
        if opportunities == 3 {
            checks.expectAtLeast(1)
            let oldest = server.requests.map { $0.fields["if-none-match"] } == ["\"a\""]
            #expect(oldest)
        }
        return false
    }
    #expect(result == .finished)
    #expect(opportunities == 3)
    checks.expectAtLeast(2)
    #expect(server.requests.map { $0.fields["if-none-match"] } == ["\"a\"", "\"b\""])
    let failed = try await cold.item(first.id, permit: grant)
    #expect(failed.lastAttempt == dates.now)
    #expect(failed.lastFailure == .notFound && failed.publisherVerifiedAt == first.publisherVerifiedAt)
    let available = try await cold.item(second.id, permit: grant)
    #expect(available.lastAttempt == dates.now)
    #expect(available.lastFailure == nil && available.publisherVerifiedAt == dates.now)
    #expect(available.publisher != second.publisher && available.defaultRevision == second.revision)
    #expect(try await client.runScheduledChecks(permit: grant) == .finished)
    #expect(server.requests.count == 2)
}

@Test(.libraryFixture) @MainActor
func scheduledPassStopsBetweenDocumentsOnEnergyDeferralAndCanResume() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let seed = try await LocalPublisher.start(Array(repeating: .manual(.original, etag: "\"a\""), count: 3))
    defer { seed.stop() }
    let source = LinkedLibrary(store: store, route: seed.route)
    for index in 0..<3 {
        _ = try await reader.openLink(
            PublisherURL("https://manuals.example.com/\(index)"), using: source)
        dates.advance(1)
    }
    dates.advance(86_400)
    let server = try await LocalPublisher.start([.init(304), .init(304), .init(304)])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let outcome = try await client.runScheduledChecks(permit: grant) { server.requests.count == 1 }
    #expect(outcome == .deferred)
    #expect(server.requests.count == 1)
    #expect(try await store.dueDocuments(permit: grant).count == 2)
    #expect(try await client.runScheduledChecks(permit: grant) == .finished)
    #expect(server.requests.count == 3)
    #expect(try await store.dueDocuments(permit: grant).isEmpty)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func scheduledPassWithdrawsAHeldRequestOnCancellationOrLock(scope: Protection) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let reader = WindowSession(scope: scope, authenticator: StorageOwner())
    defer { reader.close() }
    if scope == .protected { try await reader.unlock() }
    let grant = try reader.permit()
    for _ in 0..<2 {
        _ = try await store.saveTestManual(.original, response: dates.response("max-age=0"), permit: grant)
        dates.advance(1)
    }
    dates.advance(86_400)
    let server = try await LocalPublisher.start([.init(200, hold: true), .init(304)])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let run = Task { try await client.runScheduledChecks(permit: grant) }
    defer { run.cancel() }
    try await server.waitForRequest(1)
    if scope == .protected {
        reader.lock()
        await #expect(throws: ReadingError.stale) { try await run.value }
        await #expect(throws: ReadingError.stale) { try await client.runScheduledChecks(permit: grant) }
    } else {
        run.cancel()
        await #expect(throws: CancellationError.self) { try await run.value }
    }
    #expect(server.requests.count == 1)
}

private struct OfflineDocumentRoute: PublisherRoute {
    let base: FixtureRoute
    let offline: PublisherURL

    func socket(for source: PublisherURL, automatic: Bool, permit: SessionPermit) async throws
        -> PublisherSocket
    {
        let socket = try await base.socket(for: source, automatic: automatic, permit: permit)
        guard source != offline else { throw TransportFailure.offline }
        return socket
    }

    func checkPeer(_ address: String?) throws { try base.checkPeer(address) }
}

@Test(.libraryFixture, arguments: [true, false]) @MainActor
private func scheduledPassRecordsThe404OnlyForTheDocumentWhoseRequestArrived(
    missFirst: Bool
) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let seed = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""), .manual(.original, etag: "\"b\""),
    ])
    defer { seed.stop() }
    let source = LinkedLibrary(store: store, route: seed.route)
    let a = try PublisherURL("https://manuals.example.com/a")
    let b = try PublisherURL("https://manuals.example.com/b")
    let first = try #require(try await reader.openLink(a, using: source).item)
    dates.advance(20)
    let second = try #require(try await reader.openLink(b, using: source).item)
    dates.advance(86_400)

    // Both checks run. Only a GET can consume the listener's first reply.
    let server = try await LocalPublisher.start([.init(404)])
    defer { server.stop() }
    let route = OfflineDocumentRoute(base: server.route, offline: missFirst ? a : b)
    let client = LinkedLibrary(store: store, route: route)
    #expect(try await client.runScheduledChecks(permit: grant) == .finished)
    #expect(server.activity.routed == 2 && server.activity.created == 1)
    #expect(server.requests.map { $0.fields["if-none-match"] } == [missFirst ? "\"b\"" : "\"a\""])

    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    for original in [first, second] {
        let saved = try await cold.item(original.id, permit: grant)
        let missed = original.id == (missFirst ? first.id : second.id)
        #expect(saved.lastFailure == (missed ? .offline : .notFound))
        #expect(saved.lastAttempt == dates.now)
        #expect(saved.publisherVerifiedAt == original.publisherVerifiedAt)
        #expect(saved.defaultRevision == original.defaultRevision)
    }
}
