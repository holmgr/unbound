import Foundation

public enum Protection: String, Sendable, Codable {
    case ordinary, protected
}

public enum ReadingError: String, Error, Sendable, CaseIterable {
    case locked, closed, empty, stale, authenticationFailed, cancelled
}

public enum ReadingCommand: Sendable {
    case read, copy, share, print, export, inspect
}

@MainActor
public final class WindowSession {
    public let scope: Protection
    public private(set) var isClosed = false
    public var isLocked: Bool { scope == .protected && current == nil }
    public var isAuthenticating: Bool { attempt != nil }
    private let authenticator: (any SessionAuthenticating)?
    private var current: SessionPermit?
    private var attempt: UUID?

    public init(scope: Protection, authenticator: (any SessionAuthenticating)? = nil) {
        self.scope = scope
        self.authenticator = authenticator
        current = scope == .ordinary ? SessionPermit() : nil
    }

    deinit {
        current?.revoke()
    }

    public func unlock() async throws(ReadingError) {
        guard !isClosed else { throw .closed }
        guard isLocked else { return }
        guard attempt == nil, let authenticator else { throw .authenticationFailed }
        let id = UUID()
        attempt = id
        defer { if attempt == id { attempt = nil } }

        do {
            try Task.checkCancellation()
            let key = try await authenticator.authenticate()
            try Task.checkCancellation()
            guard attempt == id, !isClosed else { throw ReadingError.stale }
            guard key.bitCount == 256 else { throw ReadingError.authenticationFailed }
            current = SessionPermit(key: key)
        } catch {
            guard attempt == id, !isClosed else { throw .stale }
            if error is CancellationError { throw .cancelled }
            throw .authenticationFailed
        }
    }

    public func lock() {
        guard scope == .protected else { return }
        revoke()
    }

    public func permit() throws(ReadingError) -> SessionPermit {
        guard !isClosed else { throw .closed }
        guard let current else { throw .locked }
        return current
    }

    public func validate(_ previous: SessionPermit) throws(ReadingError) {
        guard try permit() === previous else { throw .stale }
    }

    public func close() {
        isClosed = true
        revoke()
    }

    private func revoke() {
        current?.revoke()
        current = nil
        let pending = attempt != nil
        attempt = nil
        if pending { authenticator?.cancel() }
    }

    public func perform(_ command: ReadingCommand) throws(ReadingError) {
        _ = try permit()
        throw .empty
    }
}
