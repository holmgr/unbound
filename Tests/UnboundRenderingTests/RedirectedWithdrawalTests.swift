import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

private enum PreviouslyWithdrawn: CaseIterable {
    case absent, full, conditional
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], PreviouslyWithdrawn.allCases)
@MainActor private func aRedirectWithoutAReceiptComparesTheIndependentlyPinnedEdition(
    scope: Protection, earlier: PreviouslyWithdrawn
) async throws {
    for identical in [true, false] {
        let original = ReferenceManual.pdf(.original)
        let bytes = identical ? original : ReferenceManual.pdf(.deleted)
        let redirect = LocalPublisher.Reply(
            302, headers: ["Location": "https://cdn.example.com/republished.pdf"])
        let restricted = LocalPublisher.Reply(200, headers: ["Cache-Control": "no-store"], body: bytes)
        var replies: [LocalPublisher.Reply] = [
            .init(
                200, headers: ["Cache-Control": "public", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted))
        ]
        if earlier != .absent {
            replies += [
                redirect,
                .init(200, headers: ["Cache-Control": "public", "ETag": "\"cdn\""], body: original),
                redirect,
                .init(
                    earlier == .full ? 200 : 304, headers: ["Cache-Control": "no-store"],
                    body: earlier == .full ? original : Data()),
            ]
        }
        let fixture = try await SavedReader(
            replies + [redirect, restricted, redirect, restricted], scope: scope, policy: "public")
        defer { fixture.close() }
        let reader = try await fixture.cold()
        defer { reader.close() }
        reader.checkFocus { true }
        let draft = try #require(reader.enterLink(fixture.address))
        try draft.choose(.manualOnly)
        try await #require(reader.submitLink(draft)).value
        try await reader.display.go(to: 2)
        try #require(await reader.finishWrites())
        let visible = try #require(reader.display.reading)
        try #require(visible.anchor.page == 2)
        try await #require(reader.link.inspect()).value
        let first = try #require(reader.link.item)
        try await #require(reader.link.change(.pin(true), for: first)).value
        try await #require(reader.link.check()).value
        let other = try #require(reader.versions.update)
        try #require(other.id != visible.revision)
        if earlier != .absent {
            try await #require(reader.link.check()).value
            try await #require(reader.link.check()).value
            try #require(reader.link.canCheck && reader.link.onlineUpdate == nil)
        }
        let prior = try #require(reader.link.item)
        try await #require(reader.link.check()).value
        try await #require(reader.link.inspect()).value
        let current = try #require(reader.link.item)
        let count = earlier == .absent ? 4 : 8
        try #require(fixture.server.requests.count == count && reader.link.failure == nil)
        #expect(current.reuse == .offline && current.isPinned && current.verifiedAt == first.verifiedAt)
        #expect(current.publisher == prior.publisher && current.defaultRevision == visible.revision)
        #expect(current.hasOnlineUpdate == !identical && reader.link.canCheck == identical)
        #expect((reader.link.onlineUpdate != nil) == !identical)
        #expect(reader.display.reading?.anchor == visible.anchor && reader.versions.update == nil)

        let cold = LibraryStore(root: fixture.root, scope: scope)
        let second = try await fixture.manager()
        defer { second.close() }
        let row = try #require(try await cold.linkedItems(permit: second.permit()).first)
        #expect(row.hasDownloads && !row.hasUpdate && row.hasOnlineUpdate == !identical)
        let restored = try await second.openSaved(visible.document, from: cold)
        #expect(restored.revision == visible.revision && restored.anchor == visible.anchor)
        #expect(try second.originalBytes(for: restored.revision) == original)
        #expect(try await second.linkedItem(in: cold).hasOnlineUpdate == !identical)
        if identical {
            let offer = try #require(try await reader.session.reviewOnlineUpdate(visible.document, in: cold))
            await #expect(throws: ReadingError.stale) { try await reader.session.later(offer) }
            #expect(fixture.server.requests.count == count)
        } else {
            let offer = try #require(reader.link.onlineUpdate)
            try await #require(reader.link.change(.later(offer), for: current)).value
            let deferred = try #require(reader.link.onlineUpdate)
            try #require(deferred.isDeferred && fixture.server.requests.count == count)
            try await #require(reader.acceptOnline(deferred)).value
            let opened = try #require(reader.display.reading)
            #expect(opened.origin == .onlineOnly && opened.document != visible.document)
            #expect(try reader.session.originalBytes(for: opened.revision) == bytes)
            #expect(fixture.server.requests.count == count + 2)
        }
    }
}
