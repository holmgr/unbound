import Foundation
import Testing
import UnboundCore
import UnboundFixtures
import os

@testable import UnboundRendering

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func supersededOnlineOpeningRetriesTheNewlyReadableCopyLocally(scope: Protection, restoring: Bool)
    async throws
{
    let fixture = try await SavedReader(
        [
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.inserted)),
            .init(200, headers: ["Cache-Control": "public"], body: ReferenceManual.pdf(.original)),
        ], scope: scope)
    defer { fixture.close() }
    let first = try await fixture.save(check: true)
    let reader = try await fixture.cold(restoring ? fixture.window : UUID())
    defer { reader.close() }
    if restoring {
        await reader.restoreWindow(fixture.window)?.value
    } else {
        await reader.reopenLinked(first.document)?.value
    }
    let online = try #require(reader.savedOnline)
    try #require(reader.display.reading == nil && fixture.server.requests.count == 2)
    try await #require(reader.acceptOnline(online)).value
    #expect(reader.savedOnline == nil && reader.savedUpdate == nil && reader.acceptOnline(online) == nil)
    #expect(reader.display.reading == nil && reader.problem == .savedAccessChanged && reader.canRetry)
    try #require(fixture.server.requests.count == 3)
    try await #require(reader.retry()).value
    #expect(reader.display.reading?.revision == first.revision && reader.problem == nil)
    #expect(reader.display.reading?.anchor == first.anchor && !reader.canRetry)
    #expect(fixture.server.requests.count == 3)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func supersededOnlineOpeningAsksToReconnectIfTheSavedCopyNeedsValidation(scope: Protection, restoring: Bool)
    async throws
{
    let fixture = try await SavedReader(
        [
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.inserted)),
            .init(
                200, headers: ["Cache-Control": "no-cache", "ETag": "\"renewed\""],
                body: ReferenceManual.pdf(.original)),
            .init(304),
        ], scope: scope)
    defer { fixture.close() }
    let first = try await fixture.save(check: true)
    let reader = try await fixture.cold(restoring ? fixture.window : UUID())
    defer { reader.close() }
    if restoring {
        await reader.restoreWindow(fixture.window)?.value
    } else {
        await reader.reopenLinked(first.document)?.value
    }
    let online = try #require(reader.savedOnline)
    try await #require(reader.acceptOnline(online)).value
    #expect(reader.savedOnline == nil && reader.savedUpdate == nil && reader.acceptOnline(online) == nil)
    #expect(reader.display.reading == nil && reader.canRetry && reader.problem == .publisher(.restricted))
    #expect(reader.reconnectHost == "manuals.example.com")
    try #require(fixture.server.requests.count == 3)
    try await #require(reader.retry()).value
    #expect(
        reader.display.reading?.revision == first.revision && reader.display.reading?.anchor == first.anchor)
    #expect(reader.problem == nil && !reader.canRetry)
    #expect(
        fixture.server.requests.count == 4
            && fixture.server.requests.last?.fields["if-none-match"] == "\"renewed\"")
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func savedVerificationThatLosesItsDefaultOffersTheCorrectLocalRetry(
    scope: Protection, restoring: Bool
) async throws {
    let fixture = try await SavedReader(
        [
            .init(
                200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted)),
            .init(
                200, headers: ["Cache-Control": "no-cache", "ETag": "\"c\""],
                body: ReferenceManual.pdf(.deleted)),
            .init(304),
        ], scope: scope, policy: "public")
    defer { fixture.close() }
    let first = try await fixture.expireDefault(online: false)
    let store = LibraryStore(
        root: fixture.root, scope: scope, now: { [clock = fixture.clock] in clock.withLock { $0 ?? Date() } })
    let peer = try await fixture.manager()
    defer { peer.close() }
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    _ = try await client.check(first.document, permit: peer.permit())
    let review = try #require(
        try await peer.reviewSavedUpdate(first.document, in: store, includingPrevious: true))
    let previous = try #require(review.previousVersion)
    try #require(previous.id == first.revision)
    let session = try await fixture.manager(id: restoring ? fixture.window : UUID())
    let route = InterleavedValidation(base: fixture.server.route)
    let reader = ReaderWindow(session: session, client: LinkedLibrary(store: store, route: route))
    defer {
        route.gate.continuation.finish()
        reader.close()
    }
    if restoring {
        await reader.restoreWindow(fixture.window)?.value
    } else {
        await reader.reopenLinked(first.document)?.value
    }
    let update = try #require(reader.savedUpdate)
    try #require(update.reuse == .connectionRequired && update.previousVersion?.id == first.revision)
    try await #require(reader.acceptSavedUpdate(update)).value
    try #require(reader.savedChange == .choose(.missing(section: nil)))
    let checking = try #require(reader.acceptSavedUpdate(update, resolution: .beginning))
    try await route.waitForReservation()
    // Validation has reserved C. Another window chooses A before the 304.
    try await peer.acceptSavedUpdate(previous, resolution: .beginning)
    try #require(reader.isOpening && fixture.server.requests.count == 3)
    route.gate.continuation.finish()
    await checking.value
    try #require(
        fixture.server.requests.count == 4 && fixture.server.requests.last?.fields["if-none-match"] == "\"c\""
    )
    #expect(reader.display.reading == nil && reader.acceptSavedUpdate(update) == nil)
    if restoring {
        // This restored window still targets B, so the change requires a choice.
        let fresh = try #require(reader.savedUpdate)
        #expect(fresh.id == update.id && fresh.previousVersion?.id == first.revision)
    } else {
        #expect(reader.savedUpdate == nil && reader.problem == .savedAccessChanged && reader.canRetry)
        try await #require(reader.retry()).value
        #expect(reader.display.reading?.revision == first.revision && reader.problem == nil)
        await reader.link.inspect()?.value
        #expect(reader.versions.update?.id == update.id)
    }
    #expect(fixture.server.requests.count == 4)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func reconnectDuringPeerRollbackFollowsTheLibraryOrRestoredTarget(scope: Protection, restoring: Bool)
    async throws
{
    let fixture = try await SavedReader(
        [
            .init(
                200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted)),
            .init(304, headers: ["Cache-Control": "no-cache"]),
        ], scope: scope, policy: "public")
    defer { fixture.close() }
    let first = try await fixture.expireDefault(online: false)
    let store = LibraryStore(
        root: fixture.root, scope: scope, now: { [clock = fixture.clock] in clock.withLock { $0 ?? Date() } })
    let peer = try await fixture.manager()
    defer { peer.close() }
    let expired = try await store.item(first.document, permit: peer.permit())
    try #require(expired.revision != first.revision && expired.reuse == .connectionRequired)
    let rollback = try #require(
        try await peer.reviewSavedUpdate(first.document, in: store, includingPrevious: true))
    try #require(rollback.isPreviousVersion && rollback.id == first.revision)
    let route = InterleavedValidation(base: fixture.server.route)
    let session = try await fixture.manager(id: restoring ? fixture.window : UUID())
    let reader = ReaderWindow(session: session, client: LinkedLibrary(store: store, route: route))
    defer {
        route.gate.continuation.finish()
        reader.close()
    }
    if restoring {
        try await #require(reader.restoreWindow(fixture.window)).value
    } else {
        await reader.checkLibrary()
        reader.showLibrary()
        let token = try #require(reader.libraryID)
        let entry = try #require(reader.library.linkedItems.first)
        try await #require(reader.openEntry(entry, from: token)).value
    }
    let previous = try #require(reader.savedUpdate)
    try #require(previous.isPreviousVersion && previous.id == first.revision)
    let checking = try #require(reader.reconnectInstead(of: previous))
    try await route.waitForReservation()
    try await peer.acceptSavedUpdate(rollback, resolution: .beginning)
    try #require(reader.isOpening && reader.display.reading == nil && fixture.server.requests.count == 2)
    route.gate.continuation.finish()
    await checking.value
    try #require(
        fixture.server.requests.count == 3 && fixture.server.requests.last?.fields["if-none-match"] == "\"b\""
    )
    #expect(reader.savedUpdate == nil && reader.savedChange == nil && reader.savedOnline == nil)
    #expect(reader.reconnectInstead(of: previous) == nil)
    if restoring {
        // The reader explicitly reconnected to B in this window. A is still the Library default.
        #expect(reader.display.reading?.revision == expired.revision && reader.problem == nil)
        #expect(!reader.canRetry)
    } else {
        #expect(reader.display.reading == nil && reader.problem == .savedAccessChanged && reader.canRetry)
        try await #require(reader.retry()).value
        #expect(reader.display.reading?.revision == first.revision && reader.problem == nil)
        await reader.link.inspect()?.value
        #expect(reader.versions.update?.id == expired.revision)
        #expect(reader.versions.update?.reuse == .connectionRequired)
    }
    let current = try await store.item(first.document, permit: peer.permit())
    #expect(current.revision == first.revision && current.publisher == expired.revision)
    #expect(fixture.server.requests.count == 3)
}

private struct InterleavedValidation: PublisherRoute {
    let base: FixtureRoute
    private let waiting = OSAllocatedUnfairLock(initialState: false)
    let gate = AsyncStream<Void>.makeStream()

    func waitForReservation() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !waiting.withLock({ $0 }) {
            guard .now < deadline else { throw TransportFailure.timedOut }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func socket(for source: PublisherURL, automatic: Bool, permit: SessionPermit) async throws
        -> PublisherSocket
    {
        let socket = try await base.socket(for: source, automatic: automatic, permit: permit)
        waiting.withLock { $0 = true }
        for await _ in gate.stream { break }
        try Task.checkCancellation()
        try permit.check()
        return socket
    }

    func checkPeer(_ address: String?) throws { try base.checkPeer(address) }
}
