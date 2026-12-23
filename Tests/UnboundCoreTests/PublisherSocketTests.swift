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
        limit: body.count, timeout: 2, permit: SessionPermit()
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
        try await changed.stream(
            URLRequest(url: source.url), source: source, limit: 32, timeout: 1, permit: SessionPermit()
        ) { _ in }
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
        try await socket.stream(request, source: source, limit: 12, timeout: 0.4, permit: SessionPermit()) {
            _ in
        }
    }
    let started = ContinuousClock.now
    let reading = Task {
        try await socket.stream(request, source: source, limit: 12, timeout: 20, permit: SessionPermit()) {
            _ in
        }
    }
    try await server.waitForRequest(2)
    reading.cancel()
    await #expect(throws: CancellationError.self) { try await reading.value }
    #expect(started.duration(to: .now) < .seconds(3))
}

private struct ChangedAddress: PublisherRoute {
    let fixture: LocalPublisher

    func socket(for source: PublisherURL, automatic: Bool, permit: SessionPermit) async throws
        -> PublisherSocket
    {
        // Model the stale connection factory entirely on loopback.
        let local = try await fixture.socket(for: source)
        guard let endpoint = local.endpoints.first else { throw LinkFailure.resolutionFailed }
        let checked = try await PublicRoute { _, _ in ["8.8.8.8"] }.endpoints(for: source, permit: permit)
        return PublisherSocket(endpoints: checked.destinations) { _ in
            NWConnection(to: endpoint, using: .tcp)
        }
    }

    func checkPeer(_ address: String?) throws {
        try PublicRoute().checkPeer(address)
    }
}

@Test func changingTheAddressBeforeTheSocketOpensMustNotContactTheRejectedPeer() async throws {
    let server = try await LocalPublisher.start([.init(200, body: Data([1]))])
    defer { server.stop() }
    let source = try PublisherURL("https://manuals.example.com/current")
    let client = PublisherHTTP(route: ChangedAddress(fixture: server), timeout: 1)
    await #expect(throws: LinkFailure.nonpublic) {
        try await client.transfer(from: source, permit: SessionPermit())
    }
    #expect(server.requests.isEmpty)
}

@Test func aRevokedPermitStopsBeforeCreatingAnAddressBoundConnection() async throws {
    let source = try PublisherURL("https://manuals.example.com/current")
    let server = try await LocalPublisher.start([.init(200, body: Data([1]))])
    defer { server.stop() }
    let socket = try await server.socket(for: source)
    let grant = SessionPermit()
    grant.revoke()
    await #expect(throws: ReadingError.stale) {
        try await socket.stream(
            URLRequest(url: source.url), source: source, limit: 32, timeout: 1, permit: grant
        ) { _ in }
    }
    #expect(server.requests.isEmpty)
}

@Test(arguments: [false, true])
func socketEndsAResponseThatFallsBehindItsPace(steady: Bool) async throws {
    let source = try PublisherURL("https://manuals.example.com/guide")
    let body = Data(repeating: 49, count: 1024 * 1024)
    let server = try await LocalPublisher.start([.init(200, body: body)])
    defer { server.stop() }
    let socket = try await server.socket(for: source)
    let pace = TransferPace(allowance: steady ? 5 : 0, bytesPerSecond: steady ? 1 : .infinity)
    let result = await Task {
        try await socket.stream(
            URLRequest(url: source.url), source: source, limit: body.count, timeout: 5, pace: pace,
            permit: SessionPermit()
        ) { _ in }
    }.result
    if steady {
        #expect(throws: Never.self) { try result.get() }
    } else {
        #expect(throws: TransportFailure.timedOut) { try result.get() }
    }
}
