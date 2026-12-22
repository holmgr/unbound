import Darwin
import Foundation
import os

public enum TransportFailure: String, Error, Sendable {
    case timedOut, redirectLimit, invalidResponse
    case notPDF, notFound, authentication, tooLarge, unavailable, truncated, offline, costRestricted,
        untrusted
}

struct Redirects {
    private(set) var current: PublisherURL
    private var visited: Set<PublisherURL>

    init(_ url: PublisherURL) {
        current = url
        visited = [url]
    }

    mutating func follow(_ location: String) throws {
        guard visited.count <= 5 else { throw TransportFailure.redirectLimit }
        guard !location.isEmpty, location.utf8.count <= 16_384, !location.contains("\\"),
            location.rangeOfCharacter(from: .controlCharacters) == nil,
            let url = URL(string: location, relativeTo: current.url)?.absoluteURL
        else {
            throw TransportFailure.invalidResponse
        }
        let target = try PublisherURL(url.absoluteString)
        guard visited.insert(target).inserted else { throw TransportFailure.redirectLimit }
        current = target
    }
}

/// The app exposes only PublicRoute. Test packages can route logical publishers to an isolated server.
/// Routing never changes URLSession trust evaluation.
package protocol PublisherRoute: Sendable {
    func destination(for source: PublisherURL) async throws -> URL
    func checkPeer(_ address: String?) throws
}

struct PublicRoute: PublisherRoute {
    let resolve: @Sendable (String) async throws -> [String]
    init(resolve: @escaping @Sendable (String) async throws -> [String] = AddressLookup.resolve) {
        self.resolve = resolve
    }

    func destination(for source: PublisherURL) async throws -> URL {
        try Task.checkCancellation()
        try source.validate(resolved: await resolve(source.host))
        try Task.checkCancellation()
        return source.url
    }

    func checkPeer(_ address: String?) throws {
        guard let address else { throw LinkFailure.resolutionFailed }
        guard PublicAddress(address)?.isPublic == true else { throw LinkFailure.nonpublic }
    }
}

/// Keep synchronous system DNS off Swift's cooperative pool. A late answer cannot start a request.
enum AddressLookup {
    private static let workers: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.holmgr.Unbound.resolver"
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()

    static func resolve(_ host: String) async throws -> [String] {
        try await run(limit: .seconds(10)) {
            var hints = addrinfo()
            hints.ai_family = AF_UNSPEC
            hints.ai_socktype = SOCK_STREAM
            hints.ai_protocol = IPPROTO_TCP
            var first: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, nil, &hints, &first) == 0, let list = first else {
                throw LinkFailure.resolutionFailed
            }
            defer { freeaddrinfo(list) }
            var addresses: [String] = []
            var next: UnsafeMutablePointer<addrinfo>? = list
            while let record = next?.pointee {
                var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                guard addresses.count < 128, record.ai_family == AF_INET || record.ai_family == AF_INET6,
                    getnameinfo(
                        record.ai_addr, record.ai_addrlen, &name, socklen_t(name.count), nil, 0,
                        NI_NUMERICHOST) == 0
                else { throw LinkFailure.resolutionFailed }
                addresses.append(
                    String(
                        decoding: name.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self
                    ))
                next = record.ai_next
            }
            return addresses
        }
    }

    static func run(limit: DispatchTimeInterval, _ body: @escaping @Sendable () throws -> [String])
        async throws -> [String]
    {
        let pending = Pending()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                guard pending.install(continuation) else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + limit) {
                    pending.finish(.failure(TransportFailure.timedOut))
                }
                workers.addOperation {
                    guard pending.active else { return }
                    pending.finish(Result { try body() })
                }
            }
        } onCancel: {
            pending.finish(.failure(CancellationError()))
        }
    }

    private final class Pending: Sendable {
        typealias Continuation = CheckedContinuation<[String], any Error>
        private enum State: Sendable {
            case waiting
            case active(Continuation)
            case done
        }
        private let state = OSAllocatedUnfairLock(initialState: State.waiting)
        var active: Bool {
            state.withLock {
                if case .active = $0 { return true }
                return false
            }
        }
        func install(_ continuation: Continuation) -> Bool {
            state.withLock { value in
                guard case .waiting = value else { return false }
                value = .active(continuation)
                return true
            }
        }
        func finish(_ result: Result<[String], any Error>) {
            let continuation = state.withLock { value -> Continuation? in
                defer { value = .done }
                if case .active(let stored) = value { return stored }
                return nil
            }
            continuation?.resume(with: result)
        }
    }
}
