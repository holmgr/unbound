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

    static func isActive(_ id: UUID, in files: ManagedFiles) -> Bool {
        guard let owner = active.withLock({ $0[id] }), owner.scope == files.scope,
            let permit = owner.permit, (try? permit.check()) != nil
        else { return false }
        // A copy of the catalog can contain the same attempt identifier.
        var folder = stat()
        guard lstat(files.directory.path, &folder) == 0,
            folder.st_dev == owner.volume, folder.st_ino == owner.inode
        else { return false }
        // Completion can race the grant and directory checks. Keep both
        // outside the registry lock and confirm the same worker is still live.
        return active.withLock { $0[id]?.permit === permit }
    }
}
