import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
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

@Test(.libraryFixture, arguments: [true, false])
@MainActor
func onlineReopenValidatesOneRestrictedViewAndNeverEnablesOfflineReuse(conditional: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let manual = LocalPublisher.Reply.manual(.original, policy: "no-cache", etag: conditional ? "\"a\"" : nil)
    let server = try await LocalPublisher.start([manual, conditional ? .init(304) : manual, .init(404)])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let first = WindowSession(scope: .ordinary)
    let source = try PublisherURL("https://manuals.example.com/current")
    let reading = try await first.openLink(source, using: client).reading
    let id = reading.document
    let position = SourcePosition(page: 1, offset: 334)
    try await first.showPage(1, at: position)
    try await store.save(first.captureProgress(.focusedNavigation))
    first.close()
    let reader = WindowSession(scope: .ordinary)
    let other = WindowSession(scope: .ordinary)
    defer {
        reader.close()
        other.close()
    }
    let restored = try await reader.openValidated(id, using: client)
    #expect(
        restored.revision == reading.revision && restored.origin == .linked && restored.anchor == position)
    #expect(server.requests.count == 2)
    #expect(server.requests.last?.fields["if-none-match"] == (conditional ? "\"a\"" : nil))
    let state = try await store.item(id, permit: reader.permit())
    #expect(state.reuse == .connectionRequired && !state.isPinned)
    await #expect(throws: ReadingError.restricted) {
        try await store.pin(id, enabled: true, permit: reader.permit())
    }
    await #expect(throws: ReadingError.restricted) { try await reader.openSaved(id, from: store) }
    await #expect(throws: ReadingError.restricted) { try await other.openSaved(id, from: store) }
    await #expect(throws: TransportFailure.notFound) { try await reader.openValidated(id, using: client) }
    #expect(server.requests.count == 3)
    #expect(try reader.perform(.read).anchor == position)
}

@Test(.libraryFixture) @MainActor
func acknowledgmentIsBoundToOneOpenTicketWindowAndExactCheckEvenAtTheSameTime() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let server = try await LocalPublisher.start([
        .manual(.original, policy: "no-cache", etag: "\"a\""), .init(304), .init(304), .init(304), .init(304),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let auth = StorageOwner()
    let reader = WindowSession(scope: .protected, authenticator: auth)
    let peer = WindowSession(scope: .protected, authenticator: auth)
    defer {
        reader.close()
        peer.close()
    }
    try await reader.unlock()
    try await peer.unlock()
    let grant = try reader.permit()
    let link = try PublisherURL("https://manuals.example.com/current")
    let id = try await reader.openLink(link, using: client).reading.document
    func prepared() async throws -> (OpenPDF, OpenTicket) {
        let ticket = try reader.beginOpen()
        let target = try await store.publisherTarget(id, permit: grant)
        let validated = try await client.validateView(
            id, permit: grant, ticket: ticket, intent: .transfer(revision: target.revision, restoring: nil),
            generation: target.generation, progress: { _ in })
        return (try await store.reopen(id, permit: grant, validation: validated), ticket)
    }
    let (opening, ticket) = try await prepared()
    await #expect(throws: ReadingError.stale) { try await peer.open(opening, ticket: ticket) }
    await #expect(throws: ReadingError.stale) { try await reader.open(opening) }
    try await reader.open(opening, ticket: ticket)
    await #expect(throws: ReadingError.stale) { try await reader.open(opening, ticket: ticket) }
    let (superseded, pending) = try await prepared()
    _ = try await client.check(id, permit: grant)
    await #expect(throws: ReadingError.stale) { try await reader.open(superseded, ticket: pending) }
    let (revoked, last) = try await prepared()
    reader.lock()
    try await reader.unlock()
    await #expect(throws: ReadingError.stale) { try await reader.open(revoked, ticket: last) }
    #expect(throws: ReadingError.empty) { try reader.perform(.read) }
    #expect(server.requests.count == 5)
    #expect(server.requests.dropFirst().allSatisfy { $0.fields["if-none-match"] == "\"a\"" })
}

@Test(.libraryFixture) @MainActor
func onlineReopenNeverSubstitutesAnotherEditionOrAPolicyWithdrawal() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let server = try await LocalPublisher.start([
        .manual(.original, policy: "no-cache", etag: "\"a\""),
        .manual(.inserted, policy: "no-cache", etag: "\"b\""),
        .init(304, headers: ["Cache-Control": "no-store"]),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let first = try await reader.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
        .reading
    await #expect(throws: ReadingError.stale) {
        try await reader.openValidated(first.document, using: client)
    }
    let candidate = try #require(try await reader.revisionChoices(in: store).first)
    #expect(candidate.id != first.revision && candidate.reuse == .connectionRequired)
    await #expect(throws: ReadingError.restricted) {
        try await reader.openValidated(first.document, using: client)
    }
    #expect(try reader.perform(.inspect).revision == first.revision)
    #expect(try await reader.revisionChoices(in: store).isEmpty)
}
