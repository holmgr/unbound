import Darwin
import Foundation
import os

/// A live worker can explain an unacknowledged reservation to another
/// window. Only the durable interruption survives a process exit.
final class PublisherActivity: Sendable {
    private struct Owner: Sendable {
        let scope: Protection
        let volume: dev_t
        let inode: ino_t
        weak var permit: SessionPermit?
    }

    private static let active = OSAllocatedUnfairLock(initialState: [UUID: Owner]())
    let id = UUID()

    func begin(directory: Int32, scope: Protection, permit: SessionPermit) {
        var folder = stat()
        guard fstat(directory, &folder) == 0 else { return }
        let owner = Owner(scope: scope, volume: folder.st_dev, inode: folder.st_ino, permit: permit)
        Self.active.withLock { $0[id] = owner }
    }

    func finish() {
        _ = Self.active.withLock { $0.removeValue(forKey: id) }
    }

    deinit { finish() }

    /// Keep a weak identity across the observing window's own deadline
    /// check. Neither the grant nor the registry stays locked during it.
    struct Observation: Sendable {
        enum State { case checking, interrupted, finished }
        fileprivate let id: UUID
        fileprivate weak var permit: SessionPermit?
        fileprivate let deadline: WindowDeadline.Check?

        func state(at instant: ContinuousClock.Instant) -> State {
            let worker = permit
            let authorized = deadline?.expired(at: instant) != true && (try? worker?.checkRevocation()) != nil
            return PublisherActivity.active.withLock { owners in
                guard let owner = owners[id], owner.permit === worker else { return .finished }
                return authorized ? .checking : .interrupted
            }
        }
    }

    static func observation(_ id: UUID, in files: ManagedFiles) -> Observation? {
        guard let owner = active.withLock({ $0[id] }), owner.scope == files.scope,
            let permit = owner.permit
        else { return nil }
        let deadline: WindowDeadline.Check?
        do {
            deadline = try permit.checkedDeadline()
        } catch {
            return nil
        }
        // A copy of the catalog can contain the same attempt identifier.
        var folder = stat()
        guard lstat(files.directory.path, &folder) == 0,
            folder.st_dev == owner.volume, folder.st_ino == owner.inode
        else { return nil }
        return Observation(id: id, permit: permit, deadline: deadline)
    }
}
