import Foundation
import Testing
import UnboundCore
import UnboundFixtures
import os

@testable import UnboundRendering

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerOffersChangedOnlineEditionAfterDefaultWasWithdrawn(scope: Protection) async throws {
    try await checkNewOnlineEdition(scope: scope, withdrawDefault: true)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerOffersChangedOnlineEditionAfterDefaultStayedPublic(scope: Protection) async throws {
    try await checkNewOnlineEdition(scope: scope, withdrawDefault: false)
}

@MainActor private func checkNewOnlineEdition(scope: Protection, withdrawDefault: Bool) async throws {
    let c = LocalPublisher.Reply(
        200, headers: ["Cache-Control": "no-store", "ETag": "\"c\""], body: ReferenceManual.pdf(.deleted))
    let fixture = try await SavedReader(
        [
            .init(
                200, headers: ["Cache-Control": "public", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted)),
            .init(304, headers: ["Cache-Control": withdrawDefault ? "no-store" : "public"]),
            c, c,
        ], scope: scope, policy: "public")
    defer { fixture.close() }
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_740_000_000))
    let store = LibraryStore(root: fixture.root, scope: scope, now: { clock.withLock { $0 } })
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    let reader = ReaderWindow(session: try await fixture.manager(), client: client)
    defer { reader.close() }
    let draft = try #require(reader.enterLink(fixture.address))
    try draft.choose(.manualOnly)
    let open = try #require(reader.submitLink(draft))
    await open.value
    try #require(await reader.finishWrites())
    let a = try #require(reader.display.reading)

    // The peer accepts B. This window keeps reading A.
    let peer = ReaderWindow(session: try await fixture.manager(), client: client)
    defer { peer.close() }
    peer.checkFocus { true }
    let reopen = try #require(peer.reopenLinked(a.document))
    await reopen.value
    try await peer.display.go(to: 1)
    let focus = try #require(peer.display.focus)
    try await peer.display.follow(SourcePosition(page: 1, offset: 334), from: focus)
    try #require(await peer.finishWrites())
    clock.withLock { $0.addTimeInterval(30) }
    _ = try await client.check(a.document, permit: reader.session.permit())
    await peer.link.inspect()?.value
    let b = try #require(peer.versions.update)
    let accept = try #require(peer.acceptUpdate(b))
    await accept.value
    try #require(await peer.finishWrites())
    try #require(peer.display.reading?.revision == b.id)
    await reader.link.inspect()?.value
    try #require(reader.versions.update?.id == b.id && reader.display.reading?.revision == a.revision)

    // Only the policy of the 304 differs between the two runs.
    clock.withLock { $0.addTimeInterval(30) }
    await peer.link.inspect()?.value
    let revalidate = try #require(peer.link.check())
    await revalidate.value
    await reader.link.inspect()?.value
    await peer.link.inspect()?.value
    let before = try #require(peer.link.item)
    try #require(before.revision == b.id && before.defaultRevision == b.id)
    try #require(before.reuse == (withdrawDefault ? .onlineOnly : .offline))
    try #require(reader.link.canCheck && reader.link.onlineUpdate == nil)
    try #require(fixture.server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"b\""])

    // A receives different no-store C half an hour later. This does not verify B.
    clock.withLock { $0.addTimeInterval(1_800) }
    let check = try #require(reader.link.check())
    await check.value
    await peer.link.inspect()?.value
    let displayedA = try #require(reader.link.item)
    let displayedB = try #require(peer.link.item)
    try #require(fixture.server.requests.count == 4 && reader.link.failure == nil)
    #expect(fixture.server.requests.last?.fields["if-none-match"] == (withdrawDefault ? nil : "\"b\""))
    #expect(reader.display.reading?.revision == a.revision && displayedA.reuse == .offline)
    #expect(peer.display.reading?.revision == b.id && displayedB.reuse == before.reuse)
    #expect(displayedA.defaultRevision == b.id && displayedB.defaultRevision == b.id)
    #expect(displayedB.publisherVerifiedAt == before.publisherVerifiedAt.addingTimeInterval(1_800))
    #expect(displayedB.verifiedAt == before.verifiedAt)
    #expect(displayedA.hasOnlineUpdate)
    #expect(reader.link.onlineUpdate != nil)
    #expect(reader.versions.update == nil)

    // Deferring C must not fetch it or change the peer's choice.
    let offer = try #require(reader.link.onlineUpdate)
    try #require(!offer.isDeferred)
    try await reader.session.later(offer)
    let deferred = try #require(try await reader.session.reviewOnlineUpdate(a.document, in: store))
    let inPeer = try #require(try await peer.session.reviewOnlineUpdate(a.document, in: store))
    #expect(deferred.isDeferred && !inPeer.isDeferred)
    #expect(fixture.server.requests.count == 4)
    let fresh = try await reader.session.openOnline(deferred, using: client)
    #expect(fresh.origin == .onlineOnly && fresh.summary.pageCount == 3)
    #expect(
        fixture.server.requests.count == 5 && fixture.server.requests.last?.fields["if-none-match"] == nil)
}
