import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func acceptingARestrictedUpdateRevalidatesExactlyOnceAndDoesNotAdvanceThePeer() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""),
        .manual(.inserted, policy: "no-cache", etag: "\"b\""),
        .init(304), .init(304),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let first = WindowSession(scope: .ordinary)
    let peer = WindowSession(scope: .ordinary)
    defer {
        first.close()
        peer.close()
    }
    let grant = try first.permit()
    let link = try PublisherURL("https://manuals.example.com/current")
    let prior = try await first.openLink(link, using: client).reading
    let id = prior.document
    _ = try await store.pin(id, enabled: true, permit: grant)
    try await first.showPage(1, at: SourcePosition(page: 1, offset: 334))
    try await peer.openSaved(id, from: store)
    let result = try await client.check(id, permit: grant)
    let choice = try #require(try await first.revisionChoices(in: store).first)
    #expect(result == .candidate(choice.id) && choice.reuse == .connectionRequired)
    try await first.later(choice, in: store)
    await #expect(throws: ReadingError.stale) { try await peer.activate(choice, using: client) }
    #expect(server.requests.count == 2)
    #expect(try await first.activate(choice, using: client) == .displayed(choice.id))
    #expect(server.requests.count == 3)
    let position = SourcePosition(page: 2, offset: 334)
    #expect(try first.perform(.read).anchor == position)
    #expect(try peer.perform(.read).revision == prior.revision)
    let item = try await store.item(id, permit: grant)
    #expect(item.revision == choice.id && item.reuse == .connectionRequired)
    #expect(item.pinRequested && !item.isPinned)
    await #expect(throws: ReadingError.restricted) { try await store.pin(id, enabled: true, permit: grant) }
    let fresh = WindowSession(scope: .ordinary)
    defer { fresh.close() }
    await #expect(throws: ReadingError.restricted) { try await fresh.openSaved(id, from: store) }
    #expect(try await fresh.openValidated(id, using: client).anchor == position)
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"b\"", "\"b\""])
}

@Test(.libraryFixture) @MainActor
func publisherChangingTheOfferDuringAcceptanceRequiresAnotherDecision() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let server = try await LocalPublisher.start([
        .manual(.original), .manual(.inserted, policy: "no-cache", etag: "\"b\""),
        .manual(.deleted, policy: "no-cache", etag: "\"c\""),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let window = WindowSession(scope: .ordinary)
    defer { window.close() }
    let link = try PublisherURL("https://manuals.example.com/current")
    let first = try await window.openLink(link, using: client).reading
    _ = try await client.check(first.document, permit: window.permit())
    let choice = try #require(try await window.revisionChoices(in: store).first)
    await #expect(throws: ReadingError.stale) { try await window.activate(choice, using: client) }
    #expect(try window.perform(.read).revision == first.revision)
    let current = try await store.item(first.document, permit: window.permit())
    #expect(current.revision == first.revision && current.publisher != choice.id)
    #expect(try await window.revisionChoices(in: store).first?.id == current.publisher)
}
