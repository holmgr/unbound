import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func onlineChangesNeverReuseTheCheckBodyOrItsHeadersEvenOnAnExplicitRecheck(scope: Protection) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let marker = UUID()
    let noStore = LocalPublisher.Reply(
        200,
        headers: [
            "Cache-Control": "no-store", "ETag": "\"\(marker.uuidString)\"",
        ], body: ReferenceManual.pdf(.inserted, sentinel: marker))
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""), noStore, .init(304), noStore,
        .manual(.duplicated, etag: "\"c\""),
    ])
    defer { server.stop() }
    let store = LibraryStore(root: space.root, scope: scope)
    let client = LinkedLibrary(store: store, route: server.route)
    let window = WindowSession(scope: scope, authenticator: StorageOwner())
    defer { window.close() }
    if scope == .protected { try await window.unlock() }
    let grant = try window.permit()
    let url = try PublisherURL("https://manuals.example.com/current")
    let a = try await window.openLink(url, using: client).reading
    let bodies = Set(space.files.filter { $0.pathExtension == "body" })
    #expect(bodies.count == 1)
    #expect(try await client.check(a.document, permit: grant) == .onlineOnly)
    let checked = try await store.item(a.document, permit: grant)
    #expect(checked.hasOnlineUpdate && checked.isFresh == false)
    #expect(try await window.revisionChoices(in: store).isEmpty)
    await #expect(throws: TransportFailure.invalidResponse) {
        try await client.check(a.document, permit: grant)
    }
    let failed = try await store.item(a.document, permit: grant)
    #expect(
        failed.hasOnlineUpdate && failed.lastFailure != nil
            && failed.publisherVerifiedAt == checked.publisherVerifiedAt)
    #expect(try await client.check(a.document, permit: grant) == .onlineOnly)
    #expect(Set(space.files.filter { $0.pathExtension == "body" }) == bodies)
    #expect(try !MarkerCheck(marker).detectsFiles(in: space.root))
    let result = try await client.check(a.document, permit: grant)
    let offer = try #require(try await window.revisionChoices(in: store).first)
    #expect(result == .candidate(offer.id) && offer.id != a.revision)
    #expect(try await !store.item(a.document, permit: grant).hasOnlineUpdate)
    #expect(try window.perform(.inspect).revision == a.revision)
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", nil, nil, nil])
    #expect(try !MarkerCheck(marker).detectsFiles(in: space.root))
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func onlineOpeningFetchesNewBytesForOnlyOneWindowAndLeavesNoDurableRepresentation(scope: Protection)
    async throws
{
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let marker = UUID()
    let freshBytes = ReferenceManual.pdf(.deleted, sentinel: marker)
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""),
        .manual(.inserted, policy: "no-store", etag: "\"b\""),
        .init(
            200, headers: ["Cache-Control": "no-store", "ETag": "\"\(marker.uuidString)\""], body: freshBytes),
    ])
    defer { server.stop() }
    let owner = StorageOwner()
    let store = LibraryStore(root: space.root, scope: scope)
    let client = LinkedLibrary(store: store, route: server.route)
    let reader = WindowSession(scope: scope, authenticator: owner)
    let peer = WindowSession(scope: scope, authenticator: owner)
    defer {
        reader.close()
        peer.close()
    }
    if scope == .protected {
        try await reader.unlock()
        try await peer.unlock()
    }
    let grant = try reader.permit()
    let url = try PublisherURL("https://manuals.example.com/current?personal=1")
    let a = try await reader.openLink(url, using: client, updates: .manualOnly).reading
    let passage = try await reader.showPage(2)
    try await store.save(reader.captureProgress(.focusedNavigation))
    _ = try await store.pin(a.document, enabled: true, permit: grant)
    try await peer.openSaved(a.document, from: store)
    #expect(try await reader.reviewOnlineUpdate(a.document, in: store) == nil)
    #expect(try await client.check(a.document, permit: grant) == .onlineOnly)
    let offer = try #require(try await reader.reviewOnlineUpdate(a.document, in: store))
    #expect(offer.host == "manuals.example.com" && offer.document == a.document)
    await #expect(throws: ReadingError.stale) { try await peer.openOnline(offer, using: client) }
    #expect(server.requests.count == 2)
    #expect(try reader.perform(.read).anchor == passage.anchor)
    let existing = Set(space.files.filter { $0.pathExtension == "body" })
    let online = try await reader.openOnline(offer, using: client)
    #expect(online.origin == .onlineOnly && online.document != a.document)
    let displayedMatches = try reader.originalBytes(for: online.revision) == freshBytes
    #expect(displayedMatches)
    #expect(throws: ReadingError.restricted) { try reader.captureProgress(.focusedNavigation) }
    #expect(try peer.perform(.read).revision == a.revision)
    #expect(Set(space.files.filter { $0.pathExtension == "body" }) == existing)
    #expect(try !MarkerCheck(marker).detectsFiles(in: space.root))
    await #expect(throws: ReadingError.stale) { try await reader.openOnline(offer, using: client) }
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", nil])
    reader.close()
    #expect(offer.host == nil)
    let cold = LibraryStore(root: space.root, scope: scope)
    let result = try await peer.openSaved(a.document, from: cold)
    #expect(result.revision == a.revision && result.anchor == passage.anchor)
    #expect(try await cold.documentIDs(permit: peer.permit()) == [a.document])
    let previous = try await cold.item(a.document, permit: peer.permit())
    #expect(previous.isPinned && previous.hasOnlineUpdate && previous.updates == .manualOnly)
}

@Test(.libraryFixture) @MainActor
func onlineOpeningHandlesAnIdenticalPolicyWithdrawalAndRequiresReviewWhenStorageReturns() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""), .init(304, headers: ["Cache-Control": "no-store"]),
        .init(404), .manual(.original, policy: "no-store"), .manual(.inserted, etag: "\"c\""),
    ])
    defer { server.stop() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let client = LinkedLibrary(store: store, route: server.route)
    let reader = WindowSession(scope: .ordinary)
    let cold = WindowSession(scope: .ordinary)
    defer {
        reader.close()
        cold.close()
    }
    let grant = try reader.permit()
    let a = try await reader.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
        .reading
    _ = try await client.check(a.document, permit: grant)
    let revoked = try await store.item(a.document, permit: grant)
    #expect(revoked.reuse == .onlineOnly && !revoked.hasOnlineUpdate)
    let offer = try #require(try await reader.reviewOnlineUpdate(a.document, in: store))
    await #expect(throws: TransportFailure.notFound) { try await reader.openOnline(offer, using: client) }
    #expect(try reader.perform(.read).revision == a.revision)
    let stale = try #require(try await cold.reviewOnlineUpdate(a.document, in: store))
    #expect(try await reader.openOnline(offer, using: client).origin == .onlineOnly)
    #expect(!space.files.contains { $0.pathExtension == "body" })
    await #expect(throws: ReadingError.stale) { try await cold.openOnline(stale, using: client) }
    #expect(server.requests.count == 4)
    let current = try #require(try await cold.reviewOnlineUpdate(a.document, in: store))
    await #expect(throws: ReadingError.stale) { try await cold.openOnline(current, using: client) }
    #expect(throws: ReadingError.empty) { try cold.perform(.inspect) }
    #expect(try await cold.reviewOnlineUpdate(a.document, in: store) == nil)
    let c = try #require(try await cold.reviewSavedUpdate(a.document, in: store))
    #expect(c.id != a.revision && c.reuse == .offline)
    #expect(try await cold.acceptSavedUpdate(c) == .displayed(c.id))
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", nil, nil, nil])
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func onlineOpeningCancelsAHeldRequestOnLockOrNewInput(lock: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""), .manual(.inserted, policy: "no-store"), .init(200, hold: true),
    ])
    defer { server.stop() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let client = LinkedLibrary(store: store, route: server.route)
    let reader = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { reader.close() }
    try await reader.unlock()
    let grant = try reader.permit()
    let a = try await reader.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
        .reading
    _ = try await client.check(a.document, permit: grant)
    let offer = try #require(try await reader.reviewOnlineUpdate(a.document, in: store))
    let work = Task { try await reader.openOnline(offer, using: client) }
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while server.requests.count != 3 {
        guard ContinuousClock.now < deadline else { throw TransportFailure.timedOut }
        try await Task.sleep(for: .milliseconds(10))
    }
    if lock { reader.lock() } else { _ = try await reader.open(OpenPDF(data: ReferenceManual.pdf(.deleted))) }
    switch await work.result {
    case .failure: break
    case .success: Issue.record("A revoked online response reached the reader.")
    }
    if lock {
        #expect(offer.host == nil && reader.isLocked)
        try await reader.unlock()
        #expect(throws: ReadingError.empty) { try reader.perform(.inspect) }
    } else {
        #expect(try reader.perform(.inspect).origin == .local)
    }
    await #expect(throws: ReadingError.stale) { try await reader.openOnline(offer, using: client) }
    let current = try await store.item(a.document, permit: reader.permit())
    #expect(current.revision == a.revision && current.hasOnlineUpdate && current.reuse == .offline)
    #expect(server.requests.count == 3 && !space.files.contains { $0.pathExtension == "partial" })
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func removeDownloadInvalidatesAnOnlineOfferWithoutLosingTheLivePublisher(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    p.reader.close()
    let server = try await LocalPublisher.start([
        .manual(.inserted, policy: "no-store"), .manual(.inserted, policy: "no-store"),
    ])
    defer { server.stop() }
    let peer = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    let client = LinkedLibrary(store: peer, route: server.route)
    let attempt = try await peer.prepareRefresh(id, permit: p.permit)
    _ = try await peer.finishOnlineCheck(
        attempt, response: p.dates.response("no-store"), bytes: ReferenceManual.pdf(.inserted))
    let stale = try #require(try await p.manager.reviewOnlineUpdate(id, in: peer))
    let entry = try #require(try await p.store.linkedItems(permit: p.permit).first)
    try await p.manager.confirmRemoval(p.manager.reviewRemoval(.download, of: entry, in: p.store))
    await #expect(throws: ReadingError.stale) { try await p.manager.openOnline(stale, using: client) }
    #expect(server.requests.isEmpty)
    let current = try #require(try await p.manager.reviewOnlineUpdate(id, in: peer))
    #expect(try await p.manager.openOnline(current, using: client).origin == .onlineOnly)
    #expect(server.requests.count == 1)
    #expect(!p.space.files.contains { $0.pathExtension == "body" })
}
