import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(arguments: ["public", "no-cache", "no-store"]) @MainActor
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

@Test @MainActor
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
