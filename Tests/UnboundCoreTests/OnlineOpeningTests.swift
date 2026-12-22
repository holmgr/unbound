import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(arguments: [Protection.ordinary, .protected]) @MainActor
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
