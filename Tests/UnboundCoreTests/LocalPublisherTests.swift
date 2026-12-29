import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test func publisherDistinguishesAnUnusedRouteFromAReceivedRequest() async throws {
    let url = try PublisherURL("https://manuals.example.com/test?marker=PRIVATE-SENTINEL")
    let server = try await LocalPublisher.start([.init(404)])
    defer { server.stop() }
    let grant = SessionPermit()
    _ = try await server.route.socket(for: url, automatic: true, permit: grant)
    let unused = server.activity
    #expect(unused.routed == 1 && unused.created == 0)
    #expect(unused.admitted == 0 && unused.received == 0)
    #expect(server.requests.isEmpty)

    let http = PublisherHTTP(route: server.route)
    await #expect(throws: TransportFailure.notFound) {
        try await http.transfer(from: url, permit: grant)
    }
    let delivered = server.activity
    #expect(delivered.routed == 2 && delivered.created == 1)
    #expect(delivered.initialPaths == 1)
    #expect(delivered.admitted == 1 && delivered.rejected == 0 && delivered.received == 1)
    #expect(server.requests.count == 1)
    let redacted = !String(describing: delivered).contains("PRIVATE-SENTINEL")
    #expect(redacted)
}

@Test func revokingAfterSocketCreationCanPreventConnectionStartup() async throws {
    let source = try PublisherURL("https://manuals.example.com/test")
    let server = try await LocalPublisher.start([.init(404)])
    defer { server.stop() }
    let grant = SessionPermit()
    let base = try await server.route.socket(for: source, automatic: false, permit: grant)
    let socket = PublisherSocket(endpoints: base.endpoints) { endpoint in
        let connection = base.make(endpoint)
        grant.revoke()
        return connection
    }
    let request = URLRequest(url: source.url)
    await #expect(throws: ReadingError.stale) {
        try await socket.stream(request, source: source, limit: 64, timeout: 3, permit: grant) { _ in }
    }
    let stopped = server.activity
    #expect(stopped.created == 1 && stopped.admitted == 0 && stopped.received == 0)
    #expect(stopped.initialPaths == 0 && stopped.unsatisfiedPaths == 0)
    #expect(server.requests.isEmpty)
}

@Test func isolatedLoopbackPublishersServeOnlyTheScriptedOrder() async throws {
    let source = try PublisherURL("https://manuals.example.com/guide.pdf?edition=2")
    let data = ReferenceManual.pdf(.original)
    let publisher = try await LocalPublisher.start([
        .init(200, headers: ["ETag": "\"a\""], body: data), .init(304),
    ])
    defer { publisher.stop() }
    let second = try await LocalPublisher.start([.init(404)])
    defer { second.stop() }
    let url = try await publisher.route.destination(for: source)
    let other = try await second.route.destination(for: source)
    #expect(url.port != other.port)
    #expect(url.host == "127.0.0.1" && url.scheme == "http")
    #expect(url.query == "edition=2")
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
    let (body, response) = try await session.data(for: request)
    #expect(body == data)
    #expect((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag") == "\"a\"")
    request.setValue("\"a\"", forHTTPHeaderField: "If-None-Match")
    let (_, validated) = try await session.data(for: request)
    #expect((validated as? HTTPURLResponse)?.statusCode == 304)
    let (_, missing) = try await session.data(from: other)
    #expect((missing as? HTTPURLResponse)?.statusCode == 404)
    #expect(publisher.requests.count == 2 && second.requests.count == 1)
    #expect(publisher.requests.last?.fields["if-none-match"] == "\"a\"")
    #expect(throws: LinkFailure.nonpublic) { try publisher.route.checkPeer("8.8.8.8") }
}
