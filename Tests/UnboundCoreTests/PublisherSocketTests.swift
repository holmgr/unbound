import Foundation
import Network
import Testing
import UnboundFixtures

@testable import UnboundCore

extension LocalPublisher {
    func socket(for publisher: PublisherURL) async throws -> PublisherSocket {
        let local = try await route.destination(for: publisher)
        let port = try #require(local.port)
        let target = NWEndpoint.hostPort(
            host: .ipv4(.loopback), port: NWEndpoint.Port(integerLiteral: UInt16(port)))
        return PublisherSocket(endpoints: [target]) { NWConnection(to: $0, using: .tcp) }
    }
}

private actor Received {
    var status: Int?
    var bytes = Data()
    func consume(_ part: HTTPWire.Batch) {
        if let header = part.response {
            #expect(status == nil && bytes.isEmpty)
            status = header.statusCode
        }
        #expect(status != nil && part.body.count <= 65_536)
        bytes.append(part.body)
    }
}

@Test func socketStreamUsesTheVettedPeerWithTheOriginalAuthorityAndBoundedReads() async throws {
    let source = try PublisherURL("https://manuals.example.com:8443/path?q=a%2Bb")
    let body = Data(repeating: 49, count: 2 * 1024 * 1024 + 39)
    let server = try await LocalPublisher.start([.init(200, body: body)])
    defer { server.stop() }
    let socket = try await server.socket(for: source)
    let response = Received()
    try await socket.stream(
        PublisherHTTP().request(source.url, conditions: [:]), source: source,
        limit: body.count, timeout: 2
    ) { await response.consume($0) }
    let match = await response.bytes == body
    #expect(match)
    #expect(await response.status == 200)
    let request = try #require(server.requests.first)
    #expect(request.path == "/path?q=a%2Bb")
    #expect(request.fields["host"] == "manuals.example.com:8443")
    #expect(request.fields["connection"] == "close" && request.fields["cookie"] == nil)
}

@Test func connectionCreationCannotReplaceThePreviouslyCheckedAddress() async throws {
    let source = try PublisherURL("https://manuals.example.com/guide")
    let server = try await LocalPublisher.start([.init(200, body: Data([1]))])
    defer { server.stop() }
    let local = try await server.socket(for: source)
    let target = try #require(local.endpoints.first)
    let nominal = NWEndpoint.hostPort(host: .ipv4(try #require(IPv4Address("8.8.8.8"))), port: 443)
    // The test factory can only produce a loopback connection, never contact the nominal IP.
    let changed = PublisherSocket(endpoints: [nominal]) { _ in NWConnection(to: target, using: .tcp) }
    await #expect(throws: LinkFailure.nonpublic) {
        try await changed.stream(URLRequest(url: source.url), source: source, limit: 32, timeout: 1) { _ in }
    }
    #expect(server.requests.isEmpty)
}

@Test func socketTimeoutAndCancellationInterruptAStalledRead() async throws {
    let source = try PublisherURL("https://manuals.example.com/guide")
    let server = try await LocalPublisher.start([
        .init(200, body: Data([1]), hold: true), .init(200, body: Data([1]), hold: true),
    ])
    defer { server.stop() }
    let socket = try await server.socket(for: source)
    let request = URLRequest(url: source.url)
    await #expect(throws: TransportFailure.timedOut) {
        try await socket.stream(request, source: source, limit: 12, timeout: 0.4) { _ in }
    }
    let started = ContinuousClock.now
    let reading = Task { try await socket.stream(request, source: source, limit: 12, timeout: 20) { _ in } }
    try await server.waitForRequest(2)
    reading.cancel()
    await #expect(throws: CancellationError.self) { try await reading.value }
    #expect(started.duration(to: .now) < .seconds(3))
}
