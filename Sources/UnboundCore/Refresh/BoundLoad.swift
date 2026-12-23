import Foundation
import os

final class BoundLoad: NSObject, Sendable {
    let source: PublisherURL
    let request: URLRequest
    let socket: PublisherSocket
    let permit: SessionPermit
    let authorization: RequestAuthorization?
    let timeout: TimeInterval
    let limit: Int

    fileprivate let input: FileHandle
    private let output: FileHandle
    private let state = OSAllocatedUnfairLock(initialState: State())

    fileprivate enum Event: Sendable {
        case batch(HTTPWire.Batch)
        case finished
        case failed
    }

    private struct State: Sendable {
        var started = false
        var stopped = false
        var completed = false
        var failure: (any Error)?
        var pending: Event?
        var outstanding = 0
        var waiting: CheckedContinuation<Void, any Error>?
        var worker: Task<Void, Never>?
    }

    init(
        source: PublisherURL, request: URLRequest, socket: PublisherSocket, permit: SessionPermit,
        timeout: TimeInterval, limit: Int, authorization: RequestAuthorization? = nil
    ) {
        let signal = Pipe()
        input = signal.fileHandleForReading
        output = signal.fileHandleForWriting
        self.source = source
        self.request = request
        self.socket = socket
        self.permit = permit
        self.authorization = authorization
        self.timeout = timeout
        self.limit = limit
    }

    func configure(_ configuration: URLSessionConfiguration) throws -> URLRequest {
        // A private scheme has no fallback to Foundation's hostname resolver.
        guard let url = URL(string: "unbound-transfer://request") else { throw LinkFailure.invalidLink }
        let local = NSMutableURLRequest(
            url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        URLProtocol.setProperty(self, forKey: BoundProtocol.key, in: local)
        configuration.protocolClasses = [BoundProtocol.self]
        return local as URLRequest
    }

    var completed: Bool { state.withLock { $0.completed } }
    var failure: (any Error)? { state.withLock { $0.failure } }

    fileprivate func start() -> Bool {
        state.withLock { value in
            guard !value.stopped, !value.started else { return false }
            value.started = true
            value.worker = Task { await run() }
            return true
        }
    }

    private func run() async {
        do {
            try permit.check()
            try await socket.stream(
                request, source: source, limit: limit, timeout: timeout,
                permit: permit, authorization: authorization
            ) { batch in
                try self.permit.check()
                try await self.deliver(batch)
            }
            try permit.check()
            finish(nil)
        } catch {
            finish(error)
        }
    }

    private func finish(_ error: (any Error)?) {
        state.withLock { value in
            value.worker = nil
            guard !value.stopped else { return }
            value.failure = error
            value.completed = error == nil
            value.pending = error == nil ? .finished : .failed
            try? output.close()
        }
    }

    func stop() {
        let (worker, waiting) = state.withLock { value in
            let previous = (value.worker, value.waiting)
            if !value.stopped {
                value.stopped = true
                value.worker = nil
                value.waiting = nil
                value.pending = nil
                try? output.close()
            }
            return previous
        }
        worker?.cancel()
        waiting?.resume(throwing: CancellationError())
    }

    // Only one batch may exist between the socket and the session consumer.
    // The wakeup carries one byte. Document data never enters the pipe.
    private func deliver(_ batch: HTTPWire.Batch) async throws {
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, any Error>) in
            let sent = state.withLock { value in
                guard !value.stopped, value.waiting == nil else { return false }
                do { try output.write(contentsOf: Data([1])) } catch { return false }
                value.pending = .batch(batch)
                value.waiting = reply
                value.outstanding = (batch.response == nil ? 0 : 1) + batch.body.count
                return true
            }
            if !sent { reply.resume(throwing: CancellationError()) }
        }
    }

    fileprivate func take() -> Event? {
        state.withLock { value in
            defer { value.pending = nil }
            return value.pending
        }
    }

    func consumed(_ count: Int) {
        let ack = state.withLock { value -> CheckedContinuation<Void, any Error>? in
            guard count > 0, count <= value.outstanding, value.waiting != nil else { return nil }
            value.outstanding -= count
            guard value.outstanding == 0 else { return nil }
            defer { value.waiting = nil }
            return value.waiting
        }
        ack?.resume()
    }
}

/// Keep URLProtocol and its callbacks on the loading run loop. Only the Sendable
/// bound load crosses to the asynchronous transport worker.
private final class BoundProtocol: URLProtocol {
    static let key = "Unbound.boundTransfer"
    private var load: BoundLoad?

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.scheme == "unbound-transfer"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let bound = Self.property(forKey: Self.key, in: request) as? BoundLoad, bound.start() else {
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
            return
        }
        load = bound
        NotificationCenter.default.addObserver(
            self, selector: #selector(deliver(_:)),
            name: FileHandle.readCompletionNotification, object: bound.input)
        bound.input.readInBackgroundAndNotify()
    }

    @objc private func deliver(_ notification: Notification) {
        guard let load, let event = load.take() else { return }
        switch event {
        case .batch(let batch):
            load.input.readInBackgroundAndNotify()
            if let header = batch.response {
                // Keep the real URL outside the loading system. The wire parser has already
                // rejected HTML, ambiguous framing and unexpected encodings. Declare the media
                // type to prevent URLSession from waiting for sniffing bytes on small bodies.
                guard var fields = header.allHeaderFields as? [String: String] else {
                    client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
                    return
                }
                fields = fields.filter {
                    !["content-type", "transfer-encoding"].contains($0.key.lowercased())
                }
                fields["Content-Type"] = "application/pdf"
                guard let url = request.url,
                    let internalHeader = HTTPURLResponse(
                        url: url, statusCode: header.statusCode, httpVersion: "HTTP/1.1", headerFields: fields
                    )
                else {
                    client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
                    return
                }
                client?.urlProtocol(self, didReceive: internalHeader, cacheStoragePolicy: .notAllowed)
                // Foundation can defer a header callback until the first bytes arrive.
                load.consumed(1)
            }
            if self.load != nil, !batch.body.isEmpty {
                client?.urlProtocol(self, didLoad: batch.body)
            }
        case .finished: client?.urlProtocolDidFinishLoading(self)
        case .failed: client?.urlProtocol(self, didFailWithError: URLError(.cannotLoadFromNetwork))
        }
    }

    override func stopLoading() {
        NotificationCenter.default.removeObserver(self)
        load?.stop()
        load = nil
    }
}
