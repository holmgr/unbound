import Foundation
import Network
import UnboundCore
import os

package struct FixtureRoute: PublisherRoute {
    let port: UInt16
    package enum ClientState: Sendable {
        case preparing, ready, cancelled
        case waitingAddressInUse, waitingOther, failedAddressInUse, failedOther

        fileprivate init?(_ state: NWConnection.State) {
            switch state {
            case .preparing: self = .preparing
            case .ready: self = .ready
            case .cancelled: self = .cancelled
            case .waiting(.posix(.EADDRINUSE)): self = .waitingAddressInUse
            case .waiting: self = .waitingOther
            case .failed(.posix(.EADDRINUSE)): self = .failedAddressInUse
            case .failed: self = .failedOther
            default: return nil
            }
        }
    }
    fileprivate enum Event {
        case routed, created
        case firstPath(unsatisfied: Bool)
        case client(ClientState, wasPreparing: Bool)
    }
    private enum InitialPath: String {
        case missing = "no-path"
        case withoutPort = "no-port"
        case port
    }
    fileprivate struct ConflictLog: Sendable {
        var listeners = 0
        var first: String?
    }
    fileprivate typealias Counts = (created: Int, admitted: Int, received: Int)
    fileprivate let conflict: OSAllocatedUnfairLock<ConflictLog>?
    fileprivate let listenerNumber: Int
    fileprivate let observe: @Sendable (Event) -> Counts?

    private static func bounded(_ count: Int) -> String {
        count >= 99 ? "99+" : String(count)
    }

    package func destination(for source: PublisherURL) async throws -> URL {
        guard var parts = URLComponents(url: source.url, resolvingAgainstBaseURL: false) else {
            throw LinkFailure.invalidLink
        }
        let host = parts.host ?? "fixture"
        parts.scheme = "http"
        parts.host = "127.0.0.1"
        parts.port = Int(port)
        parts.percentEncodedPath = "/" + host + parts.percentEncodedPath
        guard let url = parts.url else { throw LinkFailure.invalidLink }
        return url
    }
    package func socket(for source: PublisherURL, automatic: Bool, permit: SessionPermit) async throws
        -> PublisherSocket
    {
        _ = observe(.routed)
        let endpoint = NWEndpoint.hostPort(
            host: .ipv4(.loopback), port: NWEndpoint.Port(integerLiteral: port))
        return PublisherSocket(endpoints: [endpoint]) {
            let clientNumber = observe(.created)?.created
            let created = ContinuousClock.now
            // Bind the client to loopback as well as the listener. An implicit
            // source can hit EADDRINUSE before admission. Keep the port dynamic.
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
            let connection = NWConnection(to: $0, using: parameters)
            // The permit can expire between construction and start. Count only
            // the first path callback, even when the path changes later.
            let pending = OSAllocatedUnfairLock(
                initialState: (path: InitialPath.missing, client: ClientState?.none))
            connection.pathUpdateHandler = { path in
                let first = pending.withLock { pending in
                    guard pending.path == .missing else { return false }
                    if case .hostPort(_, let port) = path.localEndpoint, port != .any {
                        pending.path = .port
                    } else {
                        pending.path = .withoutPort
                    }
                    return true
                }
                if first { _ = observe(.firstPath(unsatisfied: path.status == .unsatisfied)) }
            }
            // Waiting already ends establishment. Later cancellation must not erase it.
            connection.stateUpdateHandler = { [observe, conflict, listenerNumber] state in
                guard let next = ClientState(state) else { return }
                pending.withLock { pending in
                    if let prior = pending.client, prior != .preparing || next == .preparing { return }
                    let counts = observe(.client(next, wasPreparing: pending.client == .preparing))
                    pending.client = next
                    guard next == .waitingAddressInUse || next == .failedAddressInUse else { return }
                    let elapsed = created.duration(to: .now).components
                    conflict?.withLock { [path = pending.path] log in
                        guard log.first == nil else { return }
                        let us = min(
                            9_999_999, elapsed.seconds * 1_000_000 + elapsed.attoseconds / 1_000_000_000_000)
                        let state = next == .waitingAddressInUse ? "waiting" : "failed"
                        var event = "address-in-use \(state) \(path.rawValue) \(us) us"
                        // Callback order can differ from creation order. Keep the listener's
                        // counts at this event, before a later request can mask a miss.
                        if let clientNumber, let counts {
                            event +=
                                " listener \(Self.bounded(listenerNumber)) client \(Self.bounded(clientNumber))"
                            event +=
                                " created \(Self.bounded(counts.created)) admitted \(Self.bounded(counts.admitted))"
                            event += " gets \(Self.bounded(counts.received))"
                        }
                        log.first = event
                    }
                }
            }
            return connection
        }
    }
    package func checkPeer(_ address: String?) throws {
        guard address == "127.0.0.1" else { throw LinkFailure.nonpublic }
    }
}

package final class LocalPublisher: Sendable {
    // Capture at listener creation. Network callbacks and detached transfers
    // need not inherit the case's task locals. Never print on the socket queue.
    @TaskLocal private static var currentConflict: OSAllocatedUnfairLock<FixtureRoute.ConflictLog>?
    private let conflict = LocalPublisher.currentConflict
    private let listenerNumber: Int

    package static func observingConflicts(
        file: String, line: Int, report: (String) -> Void = { print($0) },
        _ body: @Sendable () async throws -> Void
    ) async throws {
        let log = OSAllocatedUnfairLock(initialState: FixtureRoute.ConflictLog())
        defer {
            if let event = log.withLock({ $0.first }) {
                report("Publisher \(file):\(line) \(event)")
            }
        }
        try await $currentConflict.withValue(log) { try await body() }
    }

    package struct Reply: Sendable {
        let status: Int
        let headers: [String: String]
        let body: Data
        let hold: Bool
        package init(_ status: Int, headers: [String: String] = [:], body: Data = Data(), hold: Bool = false)
        {
            self.status = status
            self.headers = headers
            self.body = body
            self.hold = hold
        }
    }
    package struct Request: Sendable {
        package let path: String
        package let fields: [String: String]
    }
    /// Counts for this listener only. A route can be abandoned before the
    /// client creates a connection, and admission does not imply a GET.
    package struct Activity: Sendable {
        package fileprivate(set) var routed = 0
        package fileprivate(set) var created = 0
        package fileprivate(set) var initialPaths = 0
        package fileprivate(set) var unsatisfiedPaths = 0
        package fileprivate(set) var clients: [FixtureRoute.ClientState: Int] = [:]
        package fileprivate(set) var admitted = 0
        package fileprivate(set) var rejected = 0
        package fileprivate(set) var received = 0
    }
    private struct State: Sendable {
        var activity = Activity()
        var requests: [Request] = []
        var connections: [ObjectIdentifier: NWConnection] = [:]
        var closed = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let queue = DispatchQueue(label: "com.holmgr.Unbound.fixture")
    private let listener: NWListener
    private let replies: [Reply]
    private let arrival = AsyncStream<Int>.makeStream(bufferingPolicy: .bufferingNewest(1))

    private init(_ replies: [Reply]) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        self.replies = replies
        listenerNumber =
            conflict?.withLock {
                $0.listeners += 1
                return $0.listeners
            } ?? 0
    }

    package var requests: [Request] { state.withLock { $0.requests } }
    package var activity: Activity { state.withLock { $0.activity } }
    package var route: FixtureRoute {
        FixtureRoute(port: listener.port?.rawValue ?? 0, conflict: conflict, listenerNumber: listenerNumber) {
            [weak self] event in
            self?.state.withLock {
                switch event {
                case .routed: $0.activity.routed += 1
                case .created: $0.activity.created += 1
                case .firstPath(let unsatisfied):
                    $0.activity.initialPaths += 1
                    if unsatisfied { $0.activity.unsatisfiedPaths += 1 }
                case .client(let next, let wasPreparing):
                    if wasPreparing { $0.activity.clients[.preparing, default: 0] -= 1 }
                    $0.activity.clients[next, default: 0] += 1
                }
                return ($0.activity.created, $0.activity.admitted, $0.activity.received)
            }
        }
    }

    package static func start(_ replies: [Reply]) async throws -> LocalPublisher {
        let publisher = try LocalPublisher(replies)
        let ready = AsyncStream<Bool>.makeStream()
        publisher.listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                ready.continuation.yield(true)
                ready.continuation.finish()
            case .failed, .cancelled: ready.continuation.finish()
            default: break
            }
        }
        publisher.listener.newConnectionHandler = { [weak publisher] connection in
            guard let publisher else {
                connection.cancel()
                return
            }
            publisher.startConnection(connection)
        }
        publisher.listener.start(queue: publisher.queue)
        publisher.queue.asyncAfter(deadline: .now() + 3) { ready.continuation.finish() }
        var events = ready.stream.makeAsyncIterator()
        guard await events.next() == true, publisher.listener.port != nil else {
            publisher.stop()
            throw TransportFailure.invalidResponse
        }
        return publisher
    }

    package func stop() {
        let live = state.withLock { state in
            state.closed = true
            defer { state.connections.removeAll() }
            return Array(state.connections.values)
        }
        listener.cancel()
        for connection in live { connection.cancel() }
        arrival.continuation.finish()
    }

    package func waitForRequest(_ number: Int) async throws {
        if requests.count >= number { return }
        let stream = arrival.stream
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for await count in stream where count >= number { return }
                throw TransportFailure.invalidResponse
            }
            group.addTask {
                try await Task.sleep(for: .seconds(5))
                throw TransportFailure.timedOut
            }
            defer { group.cancelAll() }
            _ = try await group.next()
        }
    }

    private func startConnection(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        guard
            state.withLock({ state in
                guard !state.closed, state.connections.count < 8 else {
                    state.activity.rejected += 1
                    return false
                }
                state.activity.admitted += 1
                state.connections[id] = connection
                return true
            })
        else {
            connection.cancel()
            return
        }
        connection.stateUpdateHandler = { [weak self] value in
            switch value {
            case .cancelled, .failed:
                self?.state.withLock { $0.connections[id] = nil }
            default: break
            }
        }
        connection.start(queue: queue)
        receive(connection, prefix: Data())
    }

    private func receive(_ connection: NWConnection, prefix: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) {
            [weak self] data, _, done, error in
            guard let self, let data, error == nil, prefix.count + data.count <= 32_768 else {
                connection.cancel()
                return
            }
            let bytes = prefix + data
            guard bytes.range(of: Data("\r\n\r\n".utf8)) != nil else {
                if done { connection.cancel() } else { receive(connection, prefix: bytes) }
                return
            }
            let lines = String(decoding: bytes, as: UTF8.self).components(separatedBy: "\r\n")
            let request = lines[0].split(separator: " ")
            guard request.count == 3, request[0] == "GET" else {
                connection.cancel()
                return
            }
            var fields: [String: String] = [:]
            for line in lines.dropFirst() {
                let parts = line.split(separator: ":", maxSplits: 1)
                if parts.count == 2 {
                    fields[parts[0].lowercased()] = parts[1].trimmingCharacters(in: .whitespaces)
                }
            }
            let entry = Request(path: String(request[1]), fields: fields)
            let count = state.withLock { state in
                state.requests.append(entry)
                state.activity.received = state.requests.count
                return state.requests.count
            }
            arrival.continuation.yield(count)
            send(count <= replies.count ? replies[count - 1] : Reply(500), on: connection)
        }
    }

    private func send(_ reply: Reply, on connection: NWConnection) {
        var fields = reply.headers
        fields["Connection"] = "close"
        fields["Content-Length"] = fields["Content-Length"] ?? String(reply.body.count + (reply.hold ? 1 : 0))
        var header = "HTTP/1.1 \(reply.status) Fixture\r\n"
        for key in fields.keys.sorted() { header += "\(key): \(fields[key] ?? "")\r\n" }
        connection.send(
            content: Data((header + "\r\n").utf8),
            completion: .contentProcessed { error in
                guard error == nil else {
                    connection.cancel()
                    return
                }
                connection.send(
                    content: reply.body,
                    completion: .contentProcessed { error in
                        if !reply.hold || error != nil {
                            connection.cancel()
                            return
                        }
                        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in
                            connection.cancel()
                        }
                    })
            })
    }
}
