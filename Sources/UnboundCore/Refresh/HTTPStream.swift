import Foundation

struct ReceivedHead: Sendable {
    let destination: PublisherURL
    let sent: [String: String]
    let head: HTTPHead
    let requested: Date
    let received: Date
}

enum HTTPPart: Sendable {
    case response(ReceivedHead)
    case chunk(Data)
}

extension PublisherHTTP {
    @discardableResult
    func transfer(
        from source: PublisherURL, validating attempt: RefreshAttempt? = nil, automatic: Bool = false,
        permit: SessionPermit, authorization: RequestAuthorization? = nil,
        now: @Sendable () -> Date = { Date() },
        receive: @escaping @Sendable (HTTPPart) async throws -> Void = { _ in }
    ) async throws -> ReceivedHead {
        try permit.check()
        if let attempt {
            guard attempt.permit === permit, attempt.source == source else { throw ReadingError.stale }
        }
        var redirects = Redirects(source)
        while true {
            try permit.check()
            try Task.checkCancellation()
            try await authorization?.checkBeforeContact()
            let destination = redirects.current
            let socket = try await route.socket(for: destination, automatic: automatic, permit: permit)
            try socket.validate(using: route)
            let sent = attempt?.conditions(for: destination) ?? [:]
            try permit.check()
            let result = try await hop(
                request(destination.url, conditions: sent), socket: socket, automatic: automatic,
                destination: destination,
                sent: sent, permit: permit, authorization: authorization, now: now, receive: receive)
            try permit.check()
            try Task.checkCancellation()
            guard let next = result.head.redirect else { return result }
            try redirects.follow(next)
        }
    }

    private func hop(
        _ request: URLRequest, socket: PublisherSocket, automatic: Bool, destination: PublisherURL,
        sent: [String: String],
        permit: SessionPermit, authorization: RequestAuthorization?, now: @Sendable () -> Date,
        receive: @Sendable (HTTPPart) async throws -> Void
    ) async throws -> ReceivedHead {
        let delegate = HopDelegate()
        let queue = OperationQueue()
        queue.name = "com.holmgr.Unbound.response"
        queue.maxConcurrentOperationCount = 1
        let config = configuration(automatic: automatic)
        let load = BoundLoad(
            source: destination, request: request, socket: socket, permit: permit,
            timeout: timeout, limit: limit, authorization: authorization)
        let local = try load.configure(config)
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: queue)
        let task = session.dataTask(with: local)
        defer {
            load.stop()
            delegate.stop()
            session.invalidateAndCancel()
        }
        let stop: @Sendable () -> Void = {
            load.stop()
            delegate.stop()
            task.cancel()
        }
        let registration = try permit.cancelOnRevoke(stop)
        defer { permit.finished(registration) }
        let observation = try authorization?.observeRevocation(stop)
        defer { observation?.cancel() }

        var head: ReceivedHead?
        var transferred = 0
        do {
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try permit.check()
                let start = now()
                task.resume()
                for try await event in delegate.stream {
                    try Task.checkCancellation()
                    try permit.check()
                    switch event {
                    case .headers(let response):
                        guard head == nil else { throw TransportFailure.invalidResponse }
                        let fields = try HTTPHead(response, limit: limit)
                        let result = ReceivedHead(
                            destination: destination, sent: sent, head: fields, requested: start,
                            received: now())
                        head = result
                        if fields.redirect == nil { try await receive(.response(result)) }
                    case .chunk(let chunk):
                        defer { withExtendedLifetime(chunk) {} }
                        let bytes = chunk.bytes
                        defer { load.consumed(bytes.count) }
                        guard let head else { throw TransportFailure.invalidResponse }
                        transferred += bytes.count
                        if head.head.redirect != nil {
                            guard transferred <= 65_536 else { throw TransportFailure.tooLarge }
                            continue
                        }
                        guard head.head.status == 200 else { throw TransportFailure.invalidResponse }
                        guard transferred <= limit else { throw TransportFailure.tooLarge }
                        try await receive(.chunk(bytes))
                    }
                }
            } onCancel: {
                stop()
            }
        } catch {
            try permit.check()
            try Task.checkCancellation()
            throw load.failure ?? error
        }
        try permit.check()
        try Task.checkCancellation()
        guard let head else { throw TransportFailure.invalidResponse }
        if let length = head.head.expectedBytes, transferred != length { throw TransportFailure.truncated }
        guard load.completed else { throw load.failure ?? TransportFailure.invalidResponse }
        return head
    }

    fileprivate static func transportError(_ error: URLError) -> TransportFailure {
        if error.networkUnavailableReason != nil { return .costRestricted }
        switch error.code {
        case .timedOut: return .timedOut
        // CFNetwork can report connection loss before delivering a truncated response's headers.
        case .networkConnectionLost: return .truncated
        case .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed: return .offline
        case .userAuthenticationRequired, .userCancelledAuthentication, .clientCertificateRequired:
            return .authentication
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
            .serverCertificateUntrusted, .serverCertificateHasUnknownRoot:
            return .untrusted
        default: return .unavailable
        }
    }
}

/// A dedicated serial URLSession delegate queue may wait for the storage consumer.
/// Never wait on Swift's cooperative pool, the main actor or a lock callback.
final class HopDelegate: NSObject, URLSessionDataDelegate, Sendable {
    /// Every successful wait creates exactly one owner. Discarding queued events on
    /// cancellation must release their slots even if the consumer never receives them.
    final class Chunk: Sendable {
        let bytes: Data
        private let slot: DispatchSemaphore
        fileprivate init(_ bytes: Data, slot: DispatchSemaphore) {
            self.bytes = bytes
            self.slot = slot
        }
        deinit { slot.signal() }
    }

    enum Event: Sendable {
        case headers(HTTPURLResponse)
        case chunk(Chunk)
    }
    private let events = AsyncThrowingStream<Event, any Error>.makeStream(
        bufferingPolicy: .bufferingOldest(5))
    private let capacity = DispatchSemaphore(value: 4)

    var stream: AsyncThrowingStream<Event, any Error> { events.stream }

    func stop() {
        events.continuation.finish(throwing: CancellationError())
        capacity.signal()
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let trust = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
        completionHandler(trust ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse,
            case .enqueued = events.continuation.yield(.headers(http))
        else {
            events.continuation.finish(throwing: TransportFailure.invalidResponse)
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        var index = data.startIndex
        while index < data.endIndex {
            let end = min(index + BodyStream.chunkSize, data.endIndex)
            guard capacity.wait(timeout: .now() + 30) == .success else {
                events.continuation.finish(throwing: TransportFailure.timedOut)
                dataTask.cancel()
                return
            }
            let chunk = Chunk(Data(data[index..<end]), slot: capacity)
            guard case .enqueued = events.continuation.yield(.chunk(chunk)) else {
                events.continuation.finish(throwing: TransportFailure.tooLarge)
                dataTask.cancel()
                return
            }
            index = end
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error {
            let safe = (error as? URLError).map(PublisherHTTP.transportError) ?? .unavailable
            events.continuation.finish(throwing: safe)
        } else {
            events.continuation.finish()
        }
    }
}
