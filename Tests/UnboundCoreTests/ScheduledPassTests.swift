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
    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let server = try await LocalPublisher.start([.init(404), .manual(.inserted, etag: "\"new\"")])
    defer { server.stop() }
    let client = LinkedLibrary(store: cold, route: server.route)
    #expect(try await client.runScheduledChecks(permit: grant, shouldDefer: { true }) == .deferred)
    #expect(server.requests.isEmpty)
    #expect(try await client.runScheduledChecks(permit: grant) == .finished)
    #expect(server.requests.map { $0.fields["if-none-match"] } == ["\"a\"", "\"b\""])
    let failed = try await cold.item(first.id, permit: grant)
    #expect(failed.lastFailure == .notFound && failed.publisherVerifiedAt == first.publisherVerifiedAt)
    let available = try await cold.item(second.id, permit: grant)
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
