import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [200, 304]) @MainActor
func withdrawingTheSameRepublishedPDFKeepsBothReadersInPlace(scope: Protection, status: Int) async throws {
    try await compareRepublished(scope, status: status, same: true)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [200, 304]) @MainActor
func withdrawingADifferentRepublishedPDFPreservesTheUpdateChoice(scope: Protection, status: Int) async throws
{
    try await compareRepublished(scope, status: status, same: false)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [200, 304]) @MainActor
func aLibraryBadgeDescribesTheDefaultWithoutPreventingOnlineRecovery(scope: Protection, status: Int)
    async throws
{
    try await compareRepublished(scope, status: status, same: true, mustValidate: true)
    try await compareRepublished(scope, status: status, same: false, mustValidate: true)
}

@MainActor private func compareRepublished(
    _ scope: Protection, status: Int, same: Bool, mustValidate: Bool = false
) async throws {
    let aBytes = ReferenceManual.pdf(.original)
    let freshBytes = same ? aBytes : ReferenceManual.pdf(.inserted)
    let restricted: LocalPublisher.Reply = .init(304, headers: ["Cache-Control": "no-store"])
    let renewed: LocalPublisher.Reply = .init(
        200, headers: ["Cache-Control": mustValidate ? "no-cache" : "public", "ETag": "\"renewed\""],
        body: freshBytes)
    let body: LocalPublisher.Reply = .init(200, headers: ["Cache-Control": "no-store"], body: freshBytes)
    let fixture = try await SavedReader(
        [restricted, renewed, status == 304 ? restricted : body, body], scope: scope, policy: "public")
    defer { fixture.close() }
    let store = LibraryStore(root: fixture.root, scope: scope)
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    let first = ReaderWindow(session: try await fixture.manager(), client: client)
    let peer = ReaderWindow(session: try await fixture.manager(), client: client)
    defer {
        first.close()
        peer.close()
    }
    let draft = try #require(first.enterLink(fixture.address))
    try draft.choose(.manualOnly)
    try await #require(first.submitLink(draft)).value
    try await first.display.go(to: 1)
    try #require(await first.finishWrites())
    let a = try #require(first.display.reading)
    try #require(a.anchor.page == 1)
    try await #require(first.link.inspect()).value
    try await #require(first.link.check()).value
    try #require(first.link.item?.reuse == .onlineOnly && first.link.onlineUpdate == nil)
    try #require(fixture.server.requests.count == 2)

    // Another reader explicitly reopens the link. Permission returns, so this
    // window reviews and accepts the republished edition. The first stays put.
    try await #require(peer.reopenLinked(a.document)).value
    let online = try #require(peer.savedOnline)
    try #require(peer.display.reading == nil && fixture.server.requests.count == 2)
    try await #require(peer.acceptOnline(online)).value
    let choice = try #require(peer.savedUpdate)
    try #require(peer.display.reading == nil && choice.id != a.revision)
    try await #require(peer.acceptSavedUpdate(choice)).value
    if mustValidate {
        // The peer has no PDF. It must still be able to request an online
        // opening even if the currently displayed PDF has no new edition.
        try #require(peer.display.reading == nil && peer.savedUpdate == nil)
        let recovery = try #require(peer.savedOnline)
        try await #require(first.link.inspect()).value
        let live = try #require(first.link.item)
        try #require(live.reuse == .onlineOnly && live.defaultRevision == a.revision)
        try #require(live.publisher == choice.id && live.hasOnlineUpdate == !same)
        try #require(first.display.reading?.anchor == a.anchor && first.versions.update == nil)
        let cold = LibraryStore(root: fixture.root, scope: scope)
        for catalog in [store, cold] {
            let row = try #require(try await catalog.linkedItems(permit: first.session.permit()).first)
            try #require(row.revision == a.revision && !row.hasDownloads && !row.hasUpdate)
            #expect(row.hasOnlineUpdate == !same)
        }
        try #require(
            fixture.server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", nil, "\"renewed\""])
        try await #require(peer.acceptOnline(recovery)).value
        let opened = try #require(peer.display.reading)
        #expect(opened.origin == .onlineOnly && opened.document != a.document)
        #expect(try peer.session.originalBytes(for: opened.revision) == freshBytes)
        #expect(first.display.reading?.anchor == a.anchor && fixture.server.requests.count == 5)
        return
    }
    if peer.display.reading == nil {
        let start = try #require(peer.savedUpdate)
        try await #require(peer.acceptSavedUpdate(start, resolution: .beginning)).value
    }
    try #require(await peer.finishWrites())
    let b = try #require(peer.display.reading)
    try #require(b.document == a.document && b.revision == choice.id && b.origin == .linked)
    try await #require(peer.link.inspect()).value
    try #require(peer.link.item?.reuse == .offline && peer.link.item?.defaultRevision == b.revision)
    try #require(peer.link.canCheck && fixture.server.requests.count == 3)
    let firstPDF = try first.session.originalBytes(for: a.revision)
    let peerPDF = try peer.session.originalBytes(for: b.revision)
    try #require((firstPDF == peerPDF) == same && peerPDF == freshBytes)
    try await #require(peer.link.check()).value
    try await #require(first.link.inspect()).value
    try await #require(peer.link.inspect()).value
    let item = try #require(first.link.item)
    try #require(item.reuse == .onlineOnly && item.revision == a.revision && !first.link.canCheck)
    try #require(first.display.reading?.anchor == a.anchor && first.versions.update == nil)
    try #require(item.defaultRevision == b.revision && peer.display.reading?.revision == b.revision)
    try #require(peer.link.item?.reuse == .onlineOnly && peer.link.onlineUpdate == nil)
    try #require(peer.link.failure == nil && first.link.failure == nil)
    try #require(
        fixture.server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", nil, "\"renewed\""])
    #expect(item.hasOnlineUpdate == !same)
    #expect((first.link.onlineUpdate != nil) == !same)
    if let offer = first.link.onlineUpdate {
        try #require(!offer.isDeferred)
        try await #require(first.link.change(.later(offer), for: item)).value
        #expect((first.link.onlineUpdate?.isDeferred == true) == !same)
    } else {
        let current = try #require(try await first.session.reviewOnlineUpdate(a.document, in: store))
        await #expect(throws: ReadingError.stale) { try await first.session.later(current) }
    }
    let cold = LibraryStore(root: fixture.root, scope: scope)
    #expect(try await first.session.reviewOnlineUpdate(a.document, in: cold)?.isDeferred == !same)
    #expect(try await peer.session.reviewOnlineUpdate(a.document, in: cold)?.isDeferred == false)
    #expect(fixture.server.requests.count == 4)
    #expect(first.display.reading?.anchor == a.anchor && peer.display.reading?.anchor == b.anchor)
    if !same, let offer = first.link.onlineUpdate, offer.isDeferred {
        try await #require(first.acceptOnline(offer)).value
        let live = try #require(first.display.reading)
        try #require(live.origin == .onlineOnly && live.document != a.document)
        try #require(try first.session.originalBytes(for: live.revision) == peerPDF)
        try #require(live.anchor.page == 0 && first.display.progress.status == .inactive)
        try #require(
            fixture.server.requests.count == 5 && fixture.server.requests.last?.fields["if-none-match"] == nil
        )
        #expect(peer.display.reading?.revision == b.revision)
    }
}
