import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

private actor Capture {
    var count = 0
    var started = false
    var bytes = Data()
    func consume(_ part: HTTPPart) async throws {
        switch part {
        case .response:
            #expect(!started)
            started = true
        case .chunk(let data):
            #expect(started)
            #expect(!data.isEmpty && data.count <= 256 * 1024)
            count += 1
            bytes.append(data)
            await Task.yield()
        }
    }
}

@Test @MainActor
func dataTasksStreamBoundedOrderedChunksWithoutCookiesOrCredentials() async throws {
    let source = try PublisherURL("https://manuals.example.com/guide")
    let bytes = Data((0..<65536).map { UInt8($0 % 251) })
    var body = Data()
    for _ in 0..<96 { body.append(bytes) }
    let server = try await LocalPublisher.start([
        .init(
            200, headers: ["Set-Cookie": "session=not-shared", "Content-Type": "application/pdf"], body: body),
        .init(404),
    ])
    defer { server.stop() }
    let owner = WindowSession(scope: .ordinary)
    let client = PublisherHTTP(route: server.route)
    let capture = Capture()
    let response = try await client.transfer(
        from: source, permit: owner.permit(), receive: { try await capture.consume($0) })
    #expect(response.destination == source)
    #expect(response.head.expectedBytes == body.count)
    let matched = await capture.bytes == body
    #expect(matched)
    #expect(await capture.count >= 24)
    await #expect(throws: TransportFailure.notFound) {
        try await client.transfer(from: source, permit: owner.permit())
    }
    #expect(server.requests.count == 2)
    for request in server.requests {
        #expect(request.fields["cookie"] == nil && request.fields["authorization"] == nil)
        #expect(request.fields["accept-encoding"] == "identity")
    }
    owner.close()
}

@Test @MainActor
func redirectsRebuildHeadersForEachHopAndNeverFollowPrivateOrDowngradedLocations() async throws {
    let source = try PublisherURL("https://manuals.example.com/guide")
    let dates = TestDates()
    let response = try dates.response("public", etag: "\"old\"")
    let owner = WindowSession(scope: .ordinary)
    let permit = try owner.permit()
    let attempt = RefreshAttempt(
        permit: permit, document: UUID(), source: source, publisher: UUID(), response: response,
        mayValidate: true)
    let server = try await LocalPublisher.start([
        .init(
            302, headers: ["Location": response.effective.url.absoluteString, "Set-Cookie": "session=secret"]),
        .init(304, headers: ["ETag": "\"old\""]),
        .init(302, headers: ["Location": "http://manuals.example.com/guide"]),
        .init(307, headers: ["Location": "https://127.0.0.1/internal"]),
        .init(301, headers: ["Location": "/guide"]),
    ])
    defer { server.stop() }
    let client = PublisherHTTP(route: server.route)
    let result = try await client.transfer(from: source, validating: attempt, permit: permit)
    #expect(result.destination == response.effective)
    #expect(result.head.status == 304)
    #expect(result.sent["If-None-Match"] == "\"old\"")
    #expect(server.requests.first?.fields["if-none-match"] == nil)
    #expect(server.requests.last?.fields["if-none-match"] == "\"old\"")
    #expect(server.requests.last?.fields["cookie"] == nil)
    for expected in [LinkFailure.httpsRequired, .nonpublic] {
        await #expect(throws: expected) { try await client.transfer(from: source, permit: permit) }
    }
    await #expect(throws: TransportFailure.redirectLimit) {
        try await client.transfer(from: source, permit: permit)
    }
    #expect(server.requests.count == 5)
    owner.close()
}

@Test @MainActor
func deniedResponseTruncationAndTimeoutFailBeforeSuccess() async throws {
    let source = try PublisherURL("https://manuals.example.com/guide")
    let server = try await LocalPublisher.start([
        .init(200, headers: ["Content-Type": "text/html"], body: Data("html".utf8)),
        .init(200, body: Data(repeating: 1, count: 80)),
        .init(200, headers: ["Content-Length": "24"], body: Data([1, 2, 3])),
        .init(200, body: Data([1, 2]), hold: true),
    ])
    defer { server.stop() }
    let owner = WindowSession(scope: .ordinary)
    let client = PublisherHTTP(route: server.route, timeout: 0.75, limit: 64)
    for expected in [TransportFailure.notPDF, .tooLarge, .truncated, .timedOut] {
        await #expect(throws: expected) { try await client.transfer(from: source, permit: owner.permit()) }
    }
    #expect(server.requests.count == 4)
    owner.close()
}

@Test @MainActor
func cancellingOrLockingAStalledTransferStopsTheTaskWithoutWaitingForThePublisher() async throws {
    let source = try PublisherURL("https://manuals.example.com/guide")
    let server = try await LocalPublisher.start([
        .init(200, body: Data([1]), hold: true), .init(200, body: Data([1]), hold: true),
    ])
    defer { server.stop() }
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await owner.unlock()
    let permit = try owner.permit()
    let client = PublisherHTTP(route: server.route, timeout: 5)
    let cancelled = Task { try await client.transfer(from: source, permit: permit) }
    try await server.waitForRequest(1)
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    let interrupted = Task { try await client.transfer(from: source, permit: permit) }
    try await server.waitForRequest(2)
    owner.lock()
    await #expect(throws: ReadingError.stale) { try await interrupted.value }
    await #expect(throws: ReadingError.stale) { try await client.transfer(from: source, permit: permit) }
    #expect(server.requests.count == 2)
    owner.close()
}

@Test func abandoningFourBufferedChunksReleasesEveryOutstandingPermit() throws {
    // No network access. The suspended task is only a delegate argument.
    let url = try #require(URL(string: "http://127.0.0.1:1/"))
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let task = session.dataTask(with: url)
    weak var released: HopDelegate?
    autoreleasepool {
        let delegate = HopDelegate()
        released = delegate
        delegate.urlSession(
            session, dataTask: task, didReceive: Data(repeating: 1, count: 4 * BodyStream.chunkSize))
        delegate.stop()
    }
    #expect(released == nil)
}
