import Foundation
import Testing
import UnboundCore
import UnboundFixtures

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
