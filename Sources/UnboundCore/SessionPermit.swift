import CryptoKit
import os

@MainActor
public protocol SessionAuthenticating: AnyObject {
    func authenticate() async throws -> SymmetricKey
    func cancel()
}

/// Identity belongs to one authorization generation. Never hold the lock over a worker operation.
public final class SessionPermit: Sendable {
    private enum State: Sendable {
        case ordinary
        case authorized(SymmetricKey)
        case revoked
    }

    private let state: OSAllocatedUnfairLock<State>

    init(key: SymmetricKey? = nil) {
        state = OSAllocatedUnfairLock(initialState: key.map(State.authorized) ?? .ordinary)
    }

    public func check() throws(ReadingError) {
        let revoked = state.withLock { state in
            if case .revoked = state { return true }
            return false
        }
        if revoked { throw .stale }
    }

    func revoke() {
        state.withLock { $0 = .revoked }
    }
}
