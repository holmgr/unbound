import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test @MainActor
func backgroundValidationNeverAuthorizesOpeningOrAcceptingARestrictedView() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let server = try await LocalPublisher.start([
        .manual(.original, policy: "no-cache", etag: "\"a\""), .init(304),
        .manual(.inserted, policy: "no-cache", etag: "\"b\""), .init(304),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let window = WindowSession(scope: .ordinary)
    defer { window.close() }
    let grant = try window.permit()
    let source = try PublisherURL("https://manuals.example.com/current")
    let first = try await window.openLink(source, using: client).reading
    let id = first.document
    #expect(try await client.check(id, permit: grant, automatic: true) == .unchanged)
    await #expect(throws: ReadingError.restricted) { try await window.openSaved(id, from: store) }
    await #expect(throws: ReadingError.restricted) { try await store.pin(id, enabled: true, permit: grant) }
    let result = try await client.check(id, permit: grant, automatic: true)
    let choice = try #require(try await window.revisionChoices(in: store).first)
    #expect(result == .candidate(choice.id) && choice.reuse == .connectionRequired)
    #expect(try await client.check(id, permit: grant, automatic: true) == .unchanged)
    await #expect(throws: ReadingError.restricted) { try await window.activate(choice, in: store) }
    #expect(try window.perform(.inspect).revision == first.revision)
    #expect(try await store.item(id, permit: grant).revision == first.revision)
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"a\"", "\"b\""])
}
