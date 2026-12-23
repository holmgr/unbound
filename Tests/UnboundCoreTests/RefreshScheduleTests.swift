import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func automaticChecksRespectPublisherFreshnessOnOpenAndWhenCatchingUp() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let server = try await LocalPublisher.start([
        .manual(.original, policy: "max-age=3600", etag: "\"a\""),
        .manual(.inserted, policy: "max-age=100000", etag: "\"b\""),
        .init(304, headers: ["Cache-Control": "max-age=60"]), .init(304),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let first = try await reader.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
        .reading
    let id = first.document
    dates.advance(3599)
    #expect(try await store.dueDocuments(permit: grant).isEmpty)
    #expect(try await client.checkIfDue(id, on: .opened, permit: grant) == nil)
    dates.advance(1)
    #expect(try await client.checkIfDue(id, on: .scheduled, permit: grant) == nil)
    #expect(server.requests.count == 1)
    let result = try await client.checkIfDue(id, on: .opened, permit: grant)
    let b = try #require(try await reader.revisionChoices(in: store).first)
    #expect(result == .candidate(b.id))
    try await reader.later(b, in: store)
    dates.advance(86_400)
    #expect(try await store.dueDocuments(permit: grant).isEmpty)
    #expect(try await client.checkIfDue(id, on: .opened, permit: grant) == nil)
    #expect(try await client.checkIfDue(id, on: .scheduled, permit: grant) == nil)
    dates.advance(13_600)
    #expect(try await store.dueDocuments(permit: grant) == [id])
    #expect(try await client.checkIfDue(id, on: .scheduled, permit: grant) == .unchanged)
    #expect(try await store.dueDocuments(permit: grant).isEmpty)
    dates.advance(60)
    #expect(try await client.checkIfDue(id, on: .opened, permit: grant) == .unchanged)
    #expect(try await reader.revisionChoices(in: store).first?.isDeferred == true)
    #expect(try reader.perform(.read).revision == first.revision)
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"b\"", "\"b\""])
}

@Test(.libraryFixture) @MainActor
func failedChecksBackOffAcrossRestartAndResetAfterAValidatedResponse() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""), .init(404), .init(404), .init(304), .init(404), .init(304),
    ])
    defer { server.stop() }
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let a = try await reader.openLink(
        PublisherURL("https://manuals.example.com/current"),
        using: LinkedLibrary(store: store, route: server.route)
    ).reading
    let id = a.document
    dates.advance(86_399)
    #expect(try await store.dueDocuments(permit: grant).isEmpty)
    dates.advance(1)
    for (index, interval) in [300, 600].enumerated() {
        let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
        let client = LinkedLibrary(store: cold, route: server.route)
        #expect(try await cold.dueDocuments(permit: grant) == [id])
        await #expect(throws: TransportFailure.notFound) {
            try await client.checkIfDue(id, on: .scheduled, permit: grant)
        }
        let failed = try await cold.item(id, permit: grant)
        #expect(failed.lastFailure == .notFound && failed.revision == a.revision)
        dates.advance(TimeInterval(interval - 1))
        #expect(try await store.dueDocuments(permit: grant).isEmpty)
        #expect(try await client.checkIfDue(id, on: .opened, permit: grant) == nil)
        #expect(try await client.checkIfDue(id, on: .scheduled, permit: grant) == nil)
        #expect(try await cold.item(id, permit: grant).lastAttempt == failed.lastAttempt)
        #expect(server.requests.count == index + 2)
        dates.advance(1)
    }
    let client = LinkedLibrary(store: store, route: server.route)
    #expect(try await client.checkIfDue(id, on: .scheduled, permit: grant) == .unchanged)
    #expect(try await store.item(id, permit: grant).lastFailure == nil)
    dates.advance(1)
    await #expect(throws: TransportFailure.notFound) {
        try await client.checkIfDue(id, on: .opened, permit: grant)
    }
    dates.advance(300)
    #expect(try await store.dueDocuments(permit: grant) == [id])
    #expect(try await client.check(id, permit: grant) == .unchanged)
    #expect(server.requests.count == 6)
}

@Test(.libraryFixture) @MainActor
func scheduledChecksRecheckConsentAndAuthorizationAfterEnumerating() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let server = try await LocalPublisher.start([
        .manual(.original), .manual(.inserted, policy: "no-store"),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let reader = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { reader.close() }
    try await reader.unlock()
    let grant = try reader.permit()
    let id = try await reader.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
        .reading.document
    dates.advance(86_400)
    #expect(try await store.dueDocuments(permit: grant) == [id])
    try await store.setUpdates(.manualOnly, for: id, permit: grant)
    #expect(try await store.dueDocuments(permit: grant).isEmpty)
    #expect(try await client.checkIfDue(id, on: .scheduled, permit: grant) == nil)
    try await store.setUpdates(.automatic, for: id, permit: grant)
    reader.lock()
    await #expect(throws: ReadingError.stale) { try await store.dueDocuments(permit: grant) }
    await #expect(throws: ReadingError.stale) {
        try await client.checkIfDue(id, on: .scheduled, permit: grant)
    }
    #expect(server.requests.count == 1)
    try await reader.unlock()
    let fresh = try reader.permit()
    #expect(try await client.checkIfDue(id, on: .scheduled, permit: fresh) == .onlineOnly)
    dates.advance(100_000)
    #expect(try await store.dueDocuments(permit: fresh).isEmpty)
    #expect(try await client.checkIfDue(id, on: .opened, permit: fresh) == nil)
    #expect(server.requests.count == 2)
}

@Test(.libraryFixture) @MainActor
func interruptedAttemptsHaveABoundedDelayAndManualRetryStillWorks() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""), .init(304),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let id = try await reader.openLink(
        PublisherURL("https://manuals.example.com/current"), using: client
    ).reading.document
    dates.advance(86_400)
    for seconds in [300, 600, 1200, 2400, 4800, 9600, 19200, 38400, 76800, 86400, 86400] {
        let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
        #expect(try await cold.dueDocuments(permit: grant) == [id])
        _ = try await cold.prepareRefresh(id, permit: grant, automatic: true, trigger: .scheduled)
        dates.advance(TimeInterval(seconds - 1))
        #expect(try await store.dueDocuments(permit: grant).isEmpty)
        dates.advance(1)
    }
    _ = try await store.prepareRefresh(id, permit: grant, automatic: true, trigger: .scheduled)
    dates.advance(-10)
    #expect(try await client.checkIfDue(id, on: .opened, permit: grant) == nil)
    #expect(try await client.check(id, permit: grant) == .unchanged)
    #expect(server.requests.count == 2)
    #expect(try await store.item(id, permit: grant).lastFailure == nil)
}
