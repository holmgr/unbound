import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: ["public", "no-cache", "no-store"]) @MainActor
func firstLinkViewCannotPublishAcrossReadersOrReplaceANewerOpen(policy: String) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let owner = StorageOwner()
    let reader = WindowSession(scope: .protected, authenticator: owner)
    let peer = WindowSession(scope: .protected, authenticator: owner)
    defer {
        reader.close()
        peer.close()
    }
    try await reader.unlock()
    try await peer.unlock()
    let server = try await LocalPublisher.start([.manual(.original, policy: policy)])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let source = try PublisherURL("https://manuals.example.com/current")
    let ticket = try reader.beginOpen()
    let (request, _) = try await client.download(
        source, permit: reader.permit(), ticket: ticket, updates: .manualOnly, progress: { _ in })
    await #expect(throws: ReadingError.stale) { try await peer.open(request) }
    #expect(throws: ReadingError.empty) { try peer.perform(.inspect) }
    let active = try await reader.open(request, ticket: ticket)
    #expect(active.origin == (policy == "no-store" ? .onlineOnly : .linked))
    _ = try await reader.showPage(1)
    await #expect(throws: ReadingError.stale) { try await reader.open(request) }
    #expect(try reader.perform(.read).anchor.page == 1)
    reader.lock()
    try await reader.unlock()
    await #expect(throws: ReadingError.stale) { try await reader.open(request) }
    #expect(server.requests.count == 1)
}

@Test(.libraryFixture) @MainActor
func firstLinkViewRejectsWithdrawalBetweenInstallationAndFirstPaint() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let prior = try await reader.open(OpenPDF(data: ReferenceManual.pdf(.inserted)))
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""),
        .init(304, headers: ["Cache-Control": "no-store"]),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let source = try PublisherURL("https://manuals.example.com/current")
    let ticket = try reader.beginOpen()
    let (request, _) = try await client.download(
        source, permit: reader.permit(), ticket: ticket, updates: .manualOnly, progress: { _ in })
    #expect(try await client.check(request.document, permit: reader.permit()) == .onlineOnly)
    await #expect(throws: ReadingError.restricted) {
        try await reader.open(request, ticket: ticket)
    }
    #expect(try reader.perform(.read).document == prior.document)
    #expect(server.requests.count == 2)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func firstNoCacheViewSurvivesOnlyEquivalentRevalidationOfItsExactResponse(scope: Protection) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let owner = StorageOwner()
    let reader = WindowSession(scope: scope, authenticator: owner)
    let other = WindowSession(scope: scope, authenticator: owner)
    defer {
        reader.close()
        other.close()
    }
    if scope == .protected {
        try await reader.unlock()
        try await other.unlock()
    }
    for change in ["same", "policy", "etag"] {
        let reply: LocalPublisher.Reply
        switch change {
        case "same": reply = .init(304)
        case "policy": reply = .init(304, headers: ["Cache-Control": "public"])
        default: reply = .manual(.original, policy: "no-cache", etag: "\"b\"")
        }
        let server = try await LocalPublisher.start([
            .manual(.original, policy: "no-cache", etag: "\"a\""), reply,
        ])
        defer { server.stop() }
        let client = LinkedLibrary(store: store, route: server.route)
        let source = try PublisherURL("https://manuals.example.com/current?q=" + change)
        let ticket = try reader.beginOpen()
        let (request, _) = try await client.download(
            source, permit: reader.permit(), ticket: ticket, updates: .manualOnly, progress: { _ in })
        dates.advance(60)
        #expect(try await client.check(request.document, permit: other.permit()) == .unchanged)
        try #require(server.requests.last?.fields["if-none-match"] == "\"a\"")
        if change == "same" {
            let shown = try await reader.open(request, ticket: ticket)
            #expect(shown.revision == request.revision)
            await #expect(throws: ReadingError.restricted) {
                try await other.openSaved(request.document, from: store)
            }
            await #expect(throws: ReadingError.stale) { try await reader.open(request, ticket: ticket) }
        } else {
            await #expect(throws: ReadingError.stale) { try await reader.open(request, ticket: ticket) }
        }
        #expect(server.requests.count == 2)
    }
}
