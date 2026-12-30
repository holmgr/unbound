import Foundation
import Network

/// Lets a slow but steady response finish without letting a trickle hold a transfer slot.
struct TransferPace: Sendable {
    var allowance: TimeInterval = 180
    var bytesPerSecond = 64.0 * 1024

    func deadline(after bytes: Int) -> TimeInterval { allowance + Double(bytes) / bytesPerSecond }
}

package struct PublisherSocket: Sendable {
    let endpoints: [NWEndpoint]
    let make: @Sendable (NWEndpoint) -> NWConnection

    package init(endpoints: [NWEndpoint], make: @escaping @Sendable (NWEndpoint) -> NWConnection) {
        self.endpoints = endpoints
        self.make = make
    }

    func validate(using route: any PublisherRoute) throws {
        guard !endpoints.isEmpty else { throw LinkFailure.resolutionFailed }
        for endpoint in endpoints {
            guard case .hostPort(let host, _) = endpoint else { throw LinkFailure.nonpublic }
            switch host {
            case .ipv4(let address): try route.checkPeer(String(describing: address))
            case .ipv6(let address): try route.checkPeer(String(describing: address))
            default: throw LinkFailure.nonpublic
            }
        }
    }

    func stream(
        _ request: URLRequest, source: PublisherURL, limit: Int, timeout: TimeInterval,
        pace: TransferPace = TransferPace(),
        permit: SessionPermit, authorization: RequestAuthorization? = nil,
        receive: @Sendable (HTTPWire.Batch) async throws -> Void
    ) async throws {
        try permit.check()
        let get = try HTTPWire.get(request, for: source)
        guard !endpoints.isEmpty else { throw LinkFailure.resolutionFailed }
        // Try another address only before a single byte of the request has been sent.
        for (index, endpoint) in endpoints.prefix(4).enumerated() {
            try Task.checkCancellation()
            guard case .hostPort(let host, _) = endpoint else { throw LinkFailure.nonpublic }
            if case .name = host { throw LinkFailure.nonpublic }
            let connection = make(endpoint)
            defer { connection.forceCancel() }
            guard connection.endpoint == endpoint else { throw LinkFailure.nonpublic }
            do {
                try await bounded(connection, timeout: min(8, timeout)) {
                    try await authorization?.checkBeforeContact()
                    try permit.check()
                    try await establish(connection, target: endpoint)
                }
            } catch let reason as TransportFailure {
                if index + 1 < min(endpoints.count, 4), reason == .timedOut || reason == .offline { continue }
                throw reason
            }
            try await bounded(connection, timeout: timeout) {
                try await authorization?.checkBeforeContact()
                try permit.check()
                try await send(get, on: connection)
            }
            var wire = HTTPWire(source: source, limit: limit)
            let start = SuspendingClock.now
            var received = 0
            while !wire.complete {
                guard start.duration(to: .now) <= .seconds(pace.deadline(after: received)) else {
                    throw TransportFailure.timedOut
                }
                let (data, end) = try await bounded(connection, timeout: timeout) {
                    try await read(connection)
                }
                received += data.count
                try permit.check()
                let batch = try wire.receive(data, end: end)
                if batch.response != nil || !batch.body.isEmpty { try await receive(batch) }
                try Task.checkCancellation()
            }
            return
        }
        throw TransportFailure.offline
    }

    private static let queue = DispatchQueue(label: "com.holmgr.Unbound.publisher", qos: .userInitiated)

    private func establish(_ connection: NWConnection, target: NWEndpoint) async throws {
        let signal = AsyncThrowingStream<Void, any Error>.makeStream()
        connection.stateUpdateHandler = { [observe = connection.stateUpdateHandler] state in
            observe?(state)
            switch state {
            case .ready: signal.continuation.finish()
            case .failed(let reason), .waiting(let reason):
                signal.continuation.finish(throwing: Self.failure(reason))
            case .cancelled: signal.continuation.finish(throwing: CancellationError())
            default: break
            }
        }
        connection.start(queue: Self.queue)
        for try await _ in signal.stream {}
        try Task.checkCancellation()
        guard connection.currentPath?.remoteEndpoint == target else { throw LinkFailure.nonpublic }
        let direct = await withCheckedContinuation { result in
            connection.requestEstablishmentReport(queue: Self.queue) { report in
                result.resume(returning: report?.usedProxy == false)
            }
        }
        guard direct else { throw LinkFailure.nonpublic }
    }

    private func send(_ bytes: Data, on connection: NWConnection) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, any Error>) in
            connection.send(
                content: bytes,
                completion: .contentProcessed { error in
                    if let error { reply.resume(throwing: Self.failure(error)) } else { reply.resume() }
                })
        }
    }

    private func read(_ connection: NWConnection) async throws -> (Data, Bool) {
        try await withCheckedThrowingContinuation { reply in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, end, error in
                if let error {
                    reply.resume(throwing: Self.failure(error))
                } else if end || data?.isEmpty == false {
                    reply.resume(returning: (data ?? Data(), end))
                } else {
                    reply.resume(throwing: TransportFailure.truncated)
                }
            }
        }
    }

    private func bounded<T: Sendable>(
        _ connection: NWConnection, timeout: TimeInterval, operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        do {
            return try await withThrowingTaskGroup(of: T.self) { group in
                group.addTask {
                    try await withTaskCancellationHandler {
                        try Task.checkCancellation()
                        return try await operation()
                    } onCancel: {
                        connection.forceCancel()
                    }
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(timeout))
                    throw TransportFailure.timedOut
                }
                defer { group.cancelAll() }
                guard let result = try await group.next() else { throw CancellationError() }
                return result
            }
        } catch {
            try Task.checkCancellation()
            throw error
        }
    }

    private static func failure(_ error: NWError) -> TransportFailure {
        switch error {
        case .tls: .untrusted
        case .posix(.ETIMEDOUT): .timedOut
        case .posix(.ECONNRESET), .posix(.EPIPE): .truncated
        case .posix(.EPERM), .posix(.EACCES): .costRestricted
        default: .offline
        }
    }
}

extension PublisherEndpoints {
    func socket(automatic: Bool) -> PublisherSocket {
        PublisherSocket(endpoints: destinations) { endpoint in
            NWConnection(to: endpoint, using: parameters(automatic: automatic))
        }
    }
}
