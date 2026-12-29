import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

private func cachedRow(in store: LibraryStore, permit: SessionPermit) async throws
    -> (RememberedLink, LibraryItem, LibraryPreview)
{
    let row = try #require(try await store.linkedItems(permit: permit).first)
    let inspection = try await store.inspectPreview(row, permit: permit)
    let cover = try #require(inspection.preview)
    let ready =
        cover.image != nil && cover.pageCount == 4 && row.title != nil
        && row.position(verifiedBy: inspection.item) != nil
    try #require(ready)
    return (row, inspection.item, cover)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], ["no-store", "no-cache"]) @MainActor
func restrictingADifferentRevisionLeavesTheReadableDefaultAvailable(scope: Protection, policy: String)
    async throws
{
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let update = try await p.publish(.inserted, accept: false)
    let (row, item, cover) = try await cachedRow(in: p.store, permit: p.permit)
    try #require(row.revision == p.first.revision && row.revision != update)
    let attempt = try await p.store.prepareRefresh(row.id, permit: p.reader.permit())
    defer { attempt.activity.finish() }
    let result = try await p.store.validateFixture(
        attempt, dates: p.dates, headers: ["Cache-Control": policy])
    try #require(result == (policy == "no-store" ? .onlineOnly : .unchanged))
    let unchanged =
        cover.image != nil && cover.pageCount == 4 && row.title != nil
        && row.position(verifiedBy: item) != nil
    #expect(unchanged)
    #expect(try await p.store.item(row.id, permit: p.permit).reuse == .offline)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [304, 200]) @MainActor
func noStoreRevokesCachedRowsBeforePublisherNotification(scope: Protection, status: Int) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let recorded = AsyncStream<StorageCheckpoint>.makeStream()
    let resume = DispatchSemaphore(value: 0)
    let store = LibraryStore(
        root: space.root, scope: scope, now: { dates.now },
        checkpoint: { point in
            guard point == .journaledWithdrawal || point == .recordedOnlinePolicy else { return }
            recorded.continuation.yield(point)
            #expect(resume.wait(timeout: .now() + 5) == .success)
        })
    let owner = StorageOwner()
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
    let server = try await LocalPublisher.start([
        .manual(.original, policy: "max-age=600", etag: "\"a\""),
        status == 304
            ? .init(304, headers: ["Cache-Control": "no-store"])
            : .manual(.original, policy: "no-store"),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let link = try PublisherURL("https://manuals.example.com/current")
    let opened = try await reader.openLink(link, using: client).reading
    try await store.save(reader.captureProgress(.focusedNavigation))
    let observer = try peer.permit()
    let (row, item, cover) = try await cachedRow(in: store, permit: observer)

    let check = Task {
        defer { recorded.continuation.finish() }
        return try await client.check(opened.document, permit: reader.permit())
    }
    defer { check.cancel() }
    var observed: [StorageCheckpoint] = []
    for await point in recorded.stream {
        defer { resume.signal() }
        observed.append(point)
        // The journal already governs new reads, even if the catalog write fails.
        // The store is still busy. Read only the peer's already published values.
        try peer.validate(observer)
        let showsImage = cover.image != nil
        let showsCount = cover.pageCount != nil
        let showsTitle = row.title != nil
        let showsPosition = row.position(verifiedBy: item) != nil
        #expect(!showsImage)
        #expect(!showsCount)
        #expect(!showsTitle)
        #expect(!showsPosition)
    }
    #expect(try await check.value == .onlineOnly)
    #expect(observed == [.journaledWithdrawal, .recordedOnlinePolicy])
    let matched = server.requests.count == 2 && server.requests.last?.fields["if-none-match"] == "\"a\""
    #expect(matched)
    let withdrawn = cover.image == nil && cover.pageCount == nil && row.title == nil && row.position == nil
    #expect(withdrawn)
    let unchanged = try reader.perform(.read).revision == opened.revision
    #expect(unchanged)
    #expect(try await store.item(opened.document, permit: observer).reuse == .onlineOnly)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [304, 200]) @MainActor
func revalidationRevokesCachedRowsBeforePublisherNotification(scope: Protection, status: Int) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let (row, item, cover) = try await cachedRow(in: p.store, permit: p.permit)

    let server = try await LocalPublisher.start([
        .init(302, headers: ["Location": "https://cdn.example.com/guide.pdf"]),
        status == 304
            ? .init(304, headers: ["Cache-Control": "no-cache"])
            : .manual(.original, policy: "max-age=0, must-revalidate"),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: p.store, route: server.route)
    let attempt = try await p.store.prepareRefresh(row.id, permit: p.reader.permit())
    defer { attempt.activity.finish() }
    // Stop exactly where check() regains control, before it notifies the main actor.
    let delivery = try await client.request(attempt, conditional: true, automatic: false, progress: { _ in })
    try #require(delivery.result == .unchanged)
    try p.manager.validate(p.permit)
    let artworkHidden = cover.image == nil && cover.pageCount == nil
    let metadataHidden = row.title == nil && row.position(verifiedBy: item) == nil
    #expect(artworkHidden)
    #expect(metadataHidden)
    let latest = try #require(try await p.store.linkedItems(permit: p.permit).first)
    let fresh = try await p.store.inspectPreview(latest, permit: p.permit)
    let restricted =
        fresh.item.reuse == .connectionRequired && fresh.preview == nil
        && latest.title == nil && latest.position == nil
    #expect(restricted)
}
