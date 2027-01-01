import Foundation
import Network
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test func loopbackClientsKeepTheirFirstDecisiveState() async throws {
    let source = try PublisherURL("https://manuals.example.com/test?marker=PRIVATE-SENTINEL")
    let server = try await LocalPublisher.start([])
    defer { server.stop() }
    let socket = try await server.route.socket(for: source, automatic: false, permit: SessionPermit())
    let endpoint = try #require(socket.endpoints.first)
    // Drive the factory callbacks directly, without starting any connections.
    let pending = socket.make(endpoint)
    defer { pending.forceCancel() }
    let advance = try #require(pending.stateUpdateHandler)
    advance(.setup)
    #expect(server.activity.clients.isEmpty)
    advance(.preparing)
    advance(.preparing)
    #expect(server.activity.clientEvidence == .preparing)
    let cases: [(NWConnection.State, FixtureRoute.ClientState)] = [
        (.cancelled, .cancelled), (.ready, .ready),
        (.failed(.posix(.ETIMEDOUT)), .failedOther),
        (.waiting(.posix(.ENETDOWN)), .waitingOther),
        (.failed(.posix(.EADDRINUSE)), .failedAddressInUse),
        (.waiting(.posix(.EADDRINUSE)), .waitingAddressInUse),
    ]
    for (state, expected) in cases {
        let client = socket.make(endpoint)
        defer { client.forceCancel() }
        let update = try #require(client.stateUpdateHandler)
        update(state)
        update(.cancelled)
        update(.ready)
        #expect(server.activity.clients[expected] == 1)
        #expect(server.activity.clientEvidence == expected)
    }
    #expect(server.activity.clients[.preparing] == 1)
    advance(.waiting(.posix(.EADDRINUSE)))
    advance(.cancelled)
    let activity = server.activity
    #expect(activity.clients[.preparing, default: 0] == 0)
    #expect(activity.clients[.waitingAddressInUse] == 2)
    #expect(activity.clients.values.reduce(0, +) == cases.count + 1)
    #expect(activity.initialPaths == 0 && activity.received == 0)
}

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
    #expect(delivered.clients[.ready] == 1)
    #expect(delivered.clientEvidence == nil)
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
    #expect(stopped.clients.isEmpty)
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

@Test func publisherConflictFollowsTheCreatingCaseAcrossCallbacksAndThrows() async throws {
    let source = try PublisherURL("https://manuals.example.com/test?marker=PRIVATE-SENTINEL")
    var reports: [String] = []
    func collect(_ report: String) { reports.append(report) }
    do {
        try await LocalPublisher.observingConflicts(
            file: "LocalPublisherTests.swift", line: 1, report: collect
        ) {
            let server = try await LocalPublisher.start([])
            defer { server.stop() }
            // The connection factory and Network callbacks may run outside the test task.
            try await Task.detached {
                let socket = try await server.route.socket(
                    for: source, automatic: false, permit: SessionPermit())
                let endpoint = try #require(socket.endpoints.first)
                for state in [
                    NWConnection.State.ready, .waiting(.posix(.EADDRINUSE)),
                    .failed(.posix(.EADDRINUSE)),
                ] {
                    let client = socket.make(endpoint)
                    defer { client.forceCancel() }
                    let advance = try #require(client.stateUpdateHandler)
                    advance(.preparing)
                    advance(state)
                    advance(.cancelled)
                }
            }.value
            throw TransportFailure.offline
        }
        Issue.record("Lost the test failure")
    } catch TransportFailure.offline {}
    #expect(reports.count == 1)
    let report = try #require(reports.first)
    let redacted = report.wholeMatch(
        of:
            /Publisher LocalPublisherTests\.swift:1 address-in-use waiting no-path [0-9]{1,7} us listener 1 client 2 created 2 admitted 0 gets 0/
    )
    #expect(redacted != nil)
}

@Test func publisherConflictKeepsTheOriginalClientAndCountsAtTheCallback() async throws {
    let source = try PublisherURL("https://manuals.example.com/test?marker=PRIVATE-SENTINEL")
    var reports: [String] = []
    func collect(_ report: String) { reports.append(report) }
    try await LocalPublisher.observingConflicts(
        file: "LocalPublisherTests.swift", line: 2, report: collect
    ) {
        let seed = try await LocalPublisher.start([])
        defer { seed.stop() }
        let server = try await LocalPublisher.start([.init(404), .init(404)])
        defer { server.stop() }
        let grant = SessionPermit()
        let socket = try await server.route.socket(for: source, automatic: false, permit: grant)
        let first = socket.make(try #require(socket.endpoints.first))
        defer { first.forceCancel() }
        let update = try #require(first.stateUpdateHandler)
        update(.preparing)
        let http = PublisherHTTP(route: server.route, timeout: 3)
        await #expect(throws: TransportFailure.notFound) {
            try await http.transfer(from: source, permit: grant)
        }
        // Client two has delivered a GET before client one's decisive callback.
        update(.failed(.posix(.EADDRINUSE)))
        await #expect(throws: TransportFailure.notFound) {
            try await http.transfer(from: source, permit: grant)
        }
        #expect(server.activity.created == 3 && server.activity.received == 2)
    }
    #expect(reports.count == 1)
    let report = try #require(reports.first)
    #expect(report.hasSuffix("listener 2 client 1 created 2 admitted 1 gets 1"))
}

@Test func distinctPublishersCanReceiveGETsFromTheSameLocalPort() async throws {
    let source = try PublisherURL("https://manuals.example.com/test")
    let first = try await LocalPublisher.start([.init(200, hold: true)])
    defer { first.stop() }
    let second = try await LocalPublisher.start([.init(404)])
    defer { second.stop() }
    let permit = SessionPermit()
    let a = try await first.route.socket(for: source, automatic: false, permit: permit)
    let b = try await second.route.socket(for: source, automatic: false, permit: permit)
    let client = a.make(try #require(a.endpoints.first))
    let held = PublisherSocket(endpoints: a.endpoints) { _ in client }
    let reading = Task {
        try await held.stream(
            URLRequest(url: source.url), source: source, limit: 32, timeout: 3, permit: permit
        ) { _ in }
    }
    defer { reading.cancel() }
    try await first.waitForRequest(1)
    let local = try #require(client.currentPath?.localEndpoint)

    // Force a real source-port collision without guessing ports or flooding the host.
    // Keep the second fixture's client settings and change only the source endpoint.
    let collision = PublisherSocket(endpoints: b.endpoints) { endpoint in
        let template = b.make(endpoint)
        let parameters = template.parameters.copy()
        parameters.requiredLocalEndpoint = local
        let connection = NWConnection(to: endpoint, using: parameters)
        connection.stateUpdateHandler = template.stateUpdateHandler
        template.forceCancel()
        return connection
    }
    await #expect(throws: TransportFailure.notFound) {
        try await collision.stream(
            URLRequest(url: source.url), source: source, limit: 32, timeout: 3, permit: permit
        ) { _ in }
    }
    #expect(second.activity.clients[.waitingAddressInUse] == nil)
    #expect(second.activity.admitted == 1 && second.activity.received == 1)
    #expect(first.requests.count == 1 && second.requests.count == 1)
    reading.cancel()
    await #expect(throws: CancellationError.self) { try await reading.value }
}
