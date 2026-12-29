import CryptoKit
import Foundation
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

    private struct Access: Sendable {
        var state: State
        var cancellations: [UUID: @Sendable () -> Void] = [:]
    }

    private let state: OSAllocatedUnfairLock<Access>

    private let deadline: WindowDeadline?

    init(key: SymmetricKey? = nil, deadline: WindowDeadline? = nil) {
        self.deadline = deadline
        state = OSAllocatedUnfairLock(initialState: Access(state: key.map(State.authorized) ?? .ordinary))
    }

    public func check() throws(ReadingError) {
        _ = try checkedDeadline()
    }

    func checkedDeadline() throws(ReadingError) -> WindowDeadline.Check? {
        // The window can lock while a worker reads the deadline. Check
        // the grant afterwards, as storageKey does, without nesting locks.
        let current = deadline?.check
        guard current?.expired(at: .now) != true else { throw .stale }
        try checkRevocation()
        return current
    }

    /// Recheck for a lock after a full authorization check, without
    /// consulting a potentially blocking clock again.
    func checkRevocation() throws(ReadingError) {
        let revoked = state.withLock { state in
            if case .revoked = state.state { return true }
            return false
        }
        if revoked { throw .stale }
    }

    /// Finish any clock lookup before the final publisher sample. Check
    /// the live deadline directly afterwards, even with a delayed UI timer.
    func permitsReuse(_ eligible: () -> Bool) throws(ReadingError) -> Bool {
        let before = eligible()
        let current = try checkedDeadline()
        guard before, eligible() else { return false }
        guard current?.expired(at: .now) != true else { throw .stale }
        try checkRevocation()
        return true
    }

    /// Only install immediate cancellation signals. Cleanup runs on the worker that owns the task.
    func cancelOnRevoke(_ cancel: @escaping @Sendable () -> Void) throws(ReadingError) -> UUID {
        let id = UUID()
        let registered = state.withLock { access in
            if case .revoked = access.state { return false }
            guard deadline?.expired != true else { return false }
            access.cancellations[id] = cancel
            return true
        }
        guard registered else { throw .stale }
        return id
    }

    func finished(_ id: UUID) {
        _ = state.withLock { $0.cancellations.removeValue(forKey: id) }
    }

    func revoke() {
        let outstanding = state.withLock { access in
            defer { access = Access(state: .revoked) }
            return access.cancellations
        }
        for cancel in outstanding.values { cancel() }
    }
}

extension SessionPermit {
    func require(_ scope: Protection) throws(ReadingError) {
        _ = try storageKey(in: scope)
    }

    /// Storage workers never receive a raw key. Copy authority under the lock, do bounded work outside it,
    /// then recheck before returning any result to the storage worker.
    private func storageKey(in scope: Protection) throws(ReadingError) -> SymmetricKey? {
        guard deadline?.expired != true else { throw .stale }
        switch (state.withLock { $0.state }, scope) {
        case (.ordinary, .ordinary): return nil
        case (.authorized(let key), .protected): return key
        case (.revoked, _): throw .stale
        default: throw .restricted
        }
    }

    func encode(_ data: Data, for record: StoredRecord, in scope: Protection) throws -> Data {
        let key = try storageKey(in: scope)
        try Task.checkCancellation()
        guard let key else { return data }
        guard let box = try? AES.GCM.seal(data, using: key, authenticating: record.context),
            let encoded = box.combined
        else { throw StorageFailure.unavailable }
        try check()
        try Task.checkCancellation()
        return encoded
    }

    func decode(_ data: Data, for record: StoredRecord, in scope: Protection) throws -> Data {
        let key = try storageKey(in: scope)
        try Task.checkCancellation()
        guard let key else { return data }
        guard let box = try? AES.GCM.SealedBox(combined: data),
            let decoded = try? AES.GCM.open(box, using: key, authenticating: record.context)
        else { throw StorageFailure.corrupt }
        try check()
        try Task.checkCancellation()
        return decoded
    }
}
