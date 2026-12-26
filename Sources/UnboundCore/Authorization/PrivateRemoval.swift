import Foundation
import os

/// Single-use authority, independent of the window grant intentionally
/// revoked during the drain. An external lock can still cancel until rename.
final class PrivateRemovalRequest: Sendable {
    private enum State { case pending, cancelled, committing }
    private let state = OSAllocatedUnfairLock(initialState: State.pending)
    let challenge: any OwnerChallenge

    init(_ challenge: any OwnerChallenge) { self.challenge = challenge }

    func cancel() {
        let interrupt = state.withLock { state in
            guard state == .pending else { return false }
            state = .cancelled
            return true
        }
        if interrupt { Task { await challenge.invalidate() } }
    }

    func check() throws {
        guard !Task.isCancelled, state.withLock({ $0 == .pending }) else { throw ReadingError.cancelled }
    }

    /// Hand off to the kernel without making Lock wait on filesystem I/O.
    func beginCommit() throws {
        try state.withLock { state in
            guard !Task.isCancelled, state == .pending else { throw ReadingError.cancelled }
            state = .committing
        }
    }
}

@MainActor
enum PrivateRemoval {
    private static let devices = NSHashTable<DeviceAuthenticator>.weakObjects()
    private static var pending = [String: PrivateRemovalRequest]()

    static func register(_ device: DeviceAuthenticator, window: WindowSession) {
        device.window = window
        devices.add(device)
    }

    static func isRemoving(_ store: LibraryStore) -> Bool { pending[store.root.path] != nil }

    static func interrupt(_ device: DeviceAuthenticator) {
        pending[device.store.root.path]?.cancel()
    }

    static func remove(using device: DeviceAuthenticator, drainTimeout: Duration) async throws {
        let store = device.store
        guard store.scope == .protected, !isRemoving(store) else { throw PrivateRemovalFailure.busy }
        guard !Task.isCancelled, device.visible() else { throw ReadingError.cancelled }
        let request = PrivateRemovalRequest(device.make())
        pending[store.root.path] = request
        defer { pending[store.root.path] = nil }
        do {
            try await withTaskCancellationHandler {
                let target = try await PrivateRemovalTarget.capture(in: store.root)
                try request.check()
                guard device.visible() else { throw ReadingError.cancelled }
                do {
                    try await request.challenge.confirmRemoval()
                } catch {
                    try request.check()
                    if error is CancellationError { throw ReadingError.cancelled }
                    throw ReadingError.authenticationFailed
                }
                try request.check()
                guard device.visible() else { throw ReadingError.cancelled }
                let deadline = ContinuousClock.now.advanced(by: drainTimeout)
                var stores = [ObjectIdentifier(store): store]
                for peer in devices.allObjects where peer.store.root.path == store.root.path {
                    stores[ObjectIdentifier(peer.store)] = peer.store
                    peer.window?.lockForPrivateRemoval()
                }
                for peer in stores.values { await peer.drainPrivateTransfers() }
                do {
                    try await store.commitPrivateRemoval(
                        request, target: target, before: deadline, stores: Array(stores.values))
                } catch {
                    for peer in stores.values { await peer.endPrivateDrain() }
                    throw error
                }
                for peer in stores.values { await peer.endPrivateDrain() }
            } onCancel: {
                request.cancel()
            }
        } catch {
            await request.challenge.invalidate()
            throw error
        }
        await request.challenge.invalidate()
    }
}
