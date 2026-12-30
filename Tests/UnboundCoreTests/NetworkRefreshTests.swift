import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

extension LocalPublisher.Reply {
    static func manual(_ revision: ReferenceManual, policy: String = "public", etag: String? = nil) -> Self {
        var fields = ["Content-Type": "application/pdf", "Cache-Control": policy]
        fields["ETag"] = etag
        return .init(200, headers: fields, body: ReferenceManual.pdf(revision))
    }
}

@Test(.libraryFixture) @MainActor
func conditionalRequestsTrackThePublisherThroughIdenticalChangesDeferralAndConfirmation() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""), .init(304),
        .manual(.original, etag: "\"a2\""), .manual(.inserted, etag: "\"b\""), .init(304),
        .manual(.deleted, policy: "no-store"),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let reader = WindowSession(scope: .ordinary)
    let permit = try reader.permit()
    let source = try PublisherURL("https://manuals.example.com/current")
    let first = try await reader.openLink(source, using: client).reading
    let id = first.document
    try await reader.showPage(1, at: SourcePosition(page: 1, offset: 334))
    for _ in 0..<2 {
        dates.advance(500)
        #expect(try await client.check(id, permit: permit) == .unchanged)
        let item = try await store.item(id, permit: permit)
        #expect(item.verifiedAt == dates.now && item.revision == first.revision && item.lastFailure == nil)
    }
    dates.advance(500)
    let updated = try await client.check(id, permit: permit)
    let offer = try #require(try await reader.revisionChoices(in: store).first)
    #expect(updated == .candidate(offer.id))
    try await reader.later(offer, in: store)
    dates.advance(500)
    #expect(try await client.check(id, permit: permit) == .unchanged)
    #expect(try await reader.revisionChoices(in: store).first?.isDeferred == true)
    #expect(try reader.perform(.read).revision == first.revision)
    #expect(try await reader.activate(offer, in: store) == .displayed(offer.id))
    #expect(try reader.perform(.read).anchor == SourcePosition(page: 2, offset: 334))
    dates.advance(500)
    #expect(try await client.check(id, permit: permit) == .onlineOnly)
    #expect(try await store.item(id, permit: permit).hasOnlineUpdate)
    #expect(try reader.perform(.read).revision == offer.id)
    #expect(
        server.requests.map { $0.fields["if-none-match"] } == [
            nil, "\"a\"", "\"a\"", "\"a2\"", "\"b\"", "\"b\"",
        ])
    reader.close()
}

@Test(.libraryFixture) @MainActor
func missingBodyTriggersOneUnconditionalRetryAndPolicyChangesApplyWithoutAnotherBody() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""), .init(304), .manual(.original, etag: "\"a\""),
        .init(304, headers: ["Cache-Control": "max-age=20, must-revalidate"]),
        .init(304, headers: ["Cache-Control": "no-store"]),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let reader = WindowSession(scope: .ordinary)
    let permit = try reader.permit()
    let first = try await reader.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
        .reading
    let id = first.document
    let body = try #require(space.files.first { $0.pathExtension == "body" })
    try FileManager.default.removeItem(at: body)
    #expect(try await client.check(id, permit: permit) == .unchanged)
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", nil])
    #expect(try await reader.openSaved(id, from: store).revision == first.revision)
    dates.advance(500)
    #expect(try await client.check(id, permit: permit) == .unchanged)
    #expect(try await store.item(id, permit: permit).reuse == .offlineUntil(dates.now.addingTimeInterval(20)))
    dates.advance(20)
    await #expect(throws: ReadingError.restricted) { try await reader.openSaved(id, from: store) }
    #expect(try await client.check(id, permit: permit) == .onlineOnly)
    #expect(!space.files.contains { $0.pathExtension == "body" })
    #expect(server.requests.count == 5)
    reader.close()
}

@Test(.libraryFixture) @MainActor
func failuresRecordAnAttemptWithoutAnyChangeToTheSavedCopyOrVerificationDate() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""), .init(404),
        .init(200, headers: ["Content-Type": "text/html"], body: Data("login".utf8)),
        .init(200, headers: ["Content-Length": "100000"], body: Data("partial".utf8)),
        .init(200, body: Data([1]), hold: true), .init(200, body: Data("not a manual".utf8)),
        .init(304),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let stalled = LinkedLibrary(store: store, route: server.route, timeout: 0.6)
    let reader = WindowSession(scope: .ordinary)
    let permit = try reader.permit()
    var arrivals = PublisherRequests(server)
    defer { arrivals.expectAtLeast(1) }
    let opened = try await reader.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
    let first = try #require(opened.item)
    for problem: CheckFailure in [.notFound, .invalidPDF, .interrupted, .timedOut, .invalidPDF] {
        dates.advance(120)
        let sent = server.requests.count
        if problem == .timedOut {
            await #expect(throws: TransportFailure.timedOut) {
                try await stalled.check(first.id, permit: permit)
            }
        } else {
            await #expect(throws: (any Error).self) { try await client.check(first.id, permit: permit) }
        }
        arrivals.expectAtLeast(sent + 1)
        #expect(server.requests.count == sent + 1)
        let status = try await store.item(first.id, permit: permit)
        #expect(status.lastAttempt == dates.now && status.lastFailure == problem)
        #expect(
            status.revision == first.revision && status.verifiedAt == first.verifiedAt
                && status.reuse == .offline)
        #expect(try reader.perform(.read).revision == first.revision)
        #expect(!space.files.contains { $0.pathExtension == "partial" })
    }
    dates.advance(120)
    defer { arrivals.expectAtLeast(7) }
    #expect(try await client.check(first.id, permit: permit) == .unchanged)
    let verified = try await store.item(first.id, permit: permit)
    #expect(verified.lastFailure == nil && verified.verifiedAt == dates.now)
    #expect(server.requests.count == 7)
    reader.close()
}
