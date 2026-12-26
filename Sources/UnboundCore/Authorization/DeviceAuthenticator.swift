import CryptoKit
import Foundation

/// One short-lived OS credential context per attempt, even in the same window.
package protocol OwnerChallenge: Actor {
    func confirmRemoval() async throws
    func deleteKey() throws
    func confirmOwner() async throws
    func readKey() throws -> SymmetricKey?
    func addKey() throws
    func invalidate()
}

@MainActor
final class DeviceAuthenticator: SessionAuthenticating {
    weak var window: WindowSession?
    let store: LibraryStore
    let visible: @MainActor () -> Bool
    let make: @MainActor () -> any OwnerChallenge
    private var sessionLease: PrivateLibraryLease?
    private var setupApproved = false
    private var active:
        (id: UUID, work: Task<(SymmetricKey, PrivateLibraryLease), Error>, challenge: any OwnerChallenge)?

    init(
        store: LibraryStore, visible: @escaping @MainActor () -> Bool,
        make: @escaping @MainActor () -> any OwnerChallenge
    ) {
        self.store = store
        self.visible = visible
        self.make = make
    }

    func approveSetup() { setupApproved = true }
    func withdrawSetup() { setupApproved = false }

    func authenticate() async throws -> SymmetricKey {
        let mayEnroll = setupApproved
        setupApproved = false
        guard store.scope == .protected, active == nil, !PrivateRemoval.isRemoving(store) else {
            throw ReadingError.restricted
        }
        guard visible() else { throw CancellationError() }
        try Task.checkCancellation()
        let id = UUID()
        let challenge = make()
        let work = Task { [store, visible] in
            try Task.checkCancellation()
            guard visible() else { throw CancellationError() }
            try await store.resumePrivateRemoval(using: challenge)
            let lease = try await store.credentialLease()
            try Task.checkCancellation()
            guard visible() else { throw CancellationError() }
            try await challenge.confirmOwner()
            try Task.checkCancellation()
            guard visible() else { throw CancellationError() }
            let key: SymmetricKey
            if let stored = try await challenge.readKey() {
                key = stored
            } else {
                guard mayEnroll else { throw ReadingError.authenticationFailed }
                guard visible() else { throw CancellationError() }
                try await store.enrollIfEmpty {
                    try Task.checkCancellation()
                    try await challenge.addKey()
                }
                try Task.checkCancellation()
                guard visible() else { throw CancellationError() }
                // Read back under the access control. Never unlock on a proposed key.
                guard let enrolled = try await challenge.readKey() else {
                    throw ReadingError.authenticationFailed
                }
                key = enrolled
            }
            try Task.checkCancellation()
            guard visible() else { throw CancellationError() }
            try await store.validateKey(key)
            return (key, lease)
        }
        active = (id, work, challenge)
        defer { if active?.id == id { active = nil } }
        let result = await withTaskCancellationHandler {
            await work.result
        } onCancel: {
            work.cancel()
            Task { await challenge.invalidate() }
        }
        await challenge.invalidate()
        try Task.checkCancellation()
        guard active?.id == id, visible() else { throw CancellationError() }
        let (key, lease) = try result.get()
        sessionLease = lease
        return key
    }

    func cancel() {
        sessionLease = nil
        setupApproved = false
        guard let attempt = active else { return }
        active = nil
        attempt.work.cancel()
        let challenge = attempt.challenge
        Task { await challenge.invalidate() }
    }
}
