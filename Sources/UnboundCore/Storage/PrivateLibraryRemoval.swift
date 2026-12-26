import Darwin
import Foundation

/// A busy profile has not committed. Incomplete means cleanup must be
/// retried and setup cannot safely proceed.
public enum PrivateRemovalFailure: Error, Sendable {
    case busy, incomplete
}

public enum PrivateRemovalStatus: Sendable {
    case ready, incomplete
}

extension PrivateLibraryLease {
    static func pending(_ files: ManagedFiles, beforeSync: () throws -> Void) throws -> Bool {
        guard files.scope == .protected else { throw ReadingError.restricted }
        let root = files.directory.deletingLastPathComponent()
        let fd = Darwin.open(root.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        if fd < 0 && errno == ENOENT { return false }
        guard fd >= 0 else { throw StorageFailure.unavailable }
        defer { Darwin.close(fd) }
        var shape = stat()
        if fstatat(fd, reserved, &shape, AT_SYMLINK_NOFOLLOW) == 0 { return true }
        guard errno == ENOENT else { throw StorageFailure.unavailable }
        // The last cleanup may have unlinked the marker but failed to sync.
        // Re-establish durability before reporting success, even on relaunch.
        try beforeSync()
        guard fsync(fd) == 0 else { throw StorageFailure.unavailable }
        return false
    }

    /// Keep a lock on the directory itself too, including during Keychain
    /// access. Another process can still be finishing a pre-upgrade transfer.
    func openDirectory(_ name: String) throws -> Int32 {
        let fd = openat(descriptor, name, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw StorageFailure.unavailable }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0, owns(fd, named: name) else {
            Darwin.close(fd)
            throw StorageFailure.conflict
        }
        return fd
    }

    func owns(_ fd: Int32, named name: String) -> Bool {
        var path = stat()
        var held = stat()
        return fstat(fd, &held) == 0 && fstatat(descriptor, name, &path, AT_SYMLINK_NOFOLLOW) == 0
            && path.st_ino == held.st_ino && path.st_dev == held.st_dev
    }

    func synchronize() throws {
        guard fsync(descriptor) == 0 else { throw StorageFailure.unavailable }
    }
}

extension LibraryStore {
    /// A locked window can distinguish incomplete cleanup from a bad credential.
    /// No prompt, catalog access or mutation of the profile is needed.
    public func privateRemovalStatus() throws -> PrivateRemovalStatus {
        guard scope == .protected else { throw ReadingError.restricted }
        do {
            return try hasRetiredPrivateLibrary() ? .incomplete : .ready
        } catch { return .incomplete }
    }

    /// The gate must distinguish evidence of a prior removal from an
    /// unreadable profile. An unavailable check alone proves no deletion.
    public func hasRetiredPrivateLibrary() throws -> Bool {
        guard scope == .protected else { throw ReadingError.restricted }
        return try PrivateLibraryLease.pending(files, beforeSync: beforePrivateSync)
    }

    /// After retrying a committed removal, a ready store may already
    /// contain a replacement library. Check both names under the same
    /// lease and require durable absence before returning to setup.
    public func privateRemovalFinished() throws -> Bool {
        guard scope == .protected else { throw ReadingError.restricted }
        let lease = try PrivateLibraryLease(files, exclusive: true, create: false, gate: .enrollment)
        guard try !lease.contains(PrivateLibraryLease.reserved) else {
            throw PrivateRemovalFailure.incomplete
        }
        guard try !lease.contains(files.directory.lastPathComponent) else { return false }
        try synchronizePrivateRoot(lease)
        return true
    }

    /// Startup and every device authentication share this path. Never use
    /// the authenticated-window permit to finish a committed removal.
    public func resumePrivateRemoval() async throws {
        try await resumePrivateRemoval(using: MacOwnerChallenge(store: self))
    }

    package func resumePrivateRemoval(using challenge: any OwnerChallenge) async throws {
        guard scope == .protected else { throw ReadingError.restricted }
        do {
            guard try PrivateLibraryLease.pending(files, beforeSync: beforePrivateSync) else { return }
            let lease = try PrivateLibraryLease(files, exclusive: true, create: false)
            guard try lease.contains(PrivateLibraryLease.reserved) else { return }
            let retired = try lease.openDirectory(PrivateLibraryLease.reserved)
            defer { Darwin.close(retired) }
            try await finishPrivateRemoval(lease, retired: retired, using: challenge)
        } catch { throw PrivateRemovalFailure.incomplete }
    }

    func synchronizePrivateRoot(_ lease: PrivateLibraryLease) throws {
        try beforePrivateSync()
        try lease.synchronize()
    }

    func finishPrivateRemoval(
        _ lease: PrivateLibraryLease, retired: Int32, using challenge: any OwnerChallenge
    ) async throws {
        let name = PrivateLibraryLease.reserved
        guard try !lease.contains(files.directory.lastPathComponent), lease.owns(retired, named: name)
        else { throw PrivateRemovalFailure.incomplete }
        needsCleanup()
        await changes.warnings.discard()
        try synchronizePrivateRoot(lease)
        try await challenge.deleteKey()
        checkpoint(.deletedPrivateKey)
        try removeContents(of: retired)
        guard lease.owns(retired, named: name), unlinkat(lease.descriptor, name, AT_REMOVEDIR) == 0 else {
            throw PrivateRemovalFailure.incomplete
        }
        try synchronizePrivateRoot(lease)
    }

    /// The catalog, journals and managed objects are all flat files. Unlink
    /// links themselves. A subdirectory is unexpected and needs manual review.
    private func removeContents(of directory: Int32) throws {
        let fd = openat(directory, ".", O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_RDONLY)
        guard fd >= 0 else { throw StorageFailure.unavailable }
        guard let stream = fdopendir(fd) else {
            Darwin.close(fd)
            throw StorageFailure.unavailable
        }
        defer { closedir(stream) }
        while true {
            errno = 0
            guard let item = readdir(stream) else {
                guard errno == 0 else { throw StorageFailure.unavailable }
                return
            }
            try withUnsafeBytes(of: item.pointee.d_name) { buffer in
                let name = buffer.bindMemory(to: CChar.self)
                guard let start = name.baseAddress else { throw StorageFailure.unavailable }
                if strcmp(start, ".") == 0 || strcmp(start, "..") == 0 { return }
                guard unlinkat(directory, start, 0) == 0 else { throw StorageFailure.unavailable }
                checkpoint(.deletedPrivateEntry)
            }
        }
    }
}

extension LibraryStore {
    func commitPrivateRemoval(
        _ request: PrivateRemovalRequest, target: PrivateRemovalTarget,
        before deadline: ContinuousClock.Instant, stores: [LibraryStore]
    ) async throws {
        guard scope == .protected else { throw ReadingError.restricted }
        while true {
            try request.check()
            guard ContinuousClock.now < deadline else { throw PrivateRemovalFailure.busy }
            do {
                let lease = try PrivateLibraryLease(files, exclusive: true)
                try target.requireCurrent(in: lease)
                let active = files.directory.lastPathComponent
                let reserved = PrivateLibraryLease.reserved
                if try lease.contains(reserved) {
                    // A retry never moves a second library under an old marker.
                    guard let retired = try? lease.openDirectory(reserved) else {
                        throw PrivateRemovalFailure.incomplete
                    }
                    defer { Darwin.close(retired) }
                    try request.beginCommit()
                    do {
                        try await finishPrivateRemoval(lease, retired: retired, using: request.challenge)
                        return
                    } catch { throw PrivateRemovalFailure.incomplete }
                }
                let existing = try lease.contains(active)
                let held = existing ? try lease.openDirectory(active) : nil
                defer { if let held { Darwin.close(held) } }
                guard ContinuousClock.now < deadline else { throw PrivateRemovalFailure.busy }
                try request.beginCommit()
                if existing {
                    guard
                        renameatx_np(
                            lease.descriptor, active, lease.descriptor, reserved, UInt32(RENAME_EXCL)) == 0
                    else {
                        throw PrivateRemovalFailure.busy
                    }
                } else {
                    // Even a key with no catalog needs a durable restart marker.
                    guard mkdirat(lease.descriptor, reserved, 0o700) == 0 else {
                        throw PrivateRemovalFailure.busy
                    }
                }
                checkpoint(.renamedPrivateLibrary)
                do {
                    for peer in stores {
                        await peer.needsCleanup()
                        await peer.changes.warnings.discard()
                    }
                    let retired = try held ?? lease.openDirectory(reserved)
                    defer { if held == nil { Darwin.close(retired) } }
                    try await finishPrivateRemoval(lease, retired: retired, using: request.challenge)
                    return
                } catch { throw PrivateRemovalFailure.incomplete }
            } catch StorageFailure.conflict {
                do { try await Task.sleep(for: .milliseconds(20)) } catch { throw ReadingError.cancelled }
            } catch is StorageFailure {
                throw PrivateRemovalFailure.busy
            }
        }
    }
}
