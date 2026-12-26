import Darwin
import Foundation

/// A busy profile has not committed. Incomplete means cleanup must be
/// retried and setup cannot safely proceed.
public enum PrivateRemovalFailure: Error, Sendable {
    case busy, incomplete
}

extension PrivateLibraryLease {
    static func pending(_ files: ManagedFiles) throws -> Bool {
        guard files.scope == .protected else { throw ReadingError.restricted }
        let root = files.directory.deletingLastPathComponent()
        let fd = Darwin.open(root.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        if fd < 0 && errno == ENOENT { return false }
        guard fd >= 0 else { throw StorageFailure.unavailable }
        defer { Darwin.close(fd) }
        var shape = stat()
        if fstatat(fd, reserved, &shape, AT_SYMLINK_NOFOLLOW) == 0 { return true }
        guard errno == ENOENT else { throw StorageFailure.unavailable }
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
    /// Startup and every device authentication share this path. Never use
    /// the authenticated-window permit to finish a committed removal.
    public func resumePrivateRemoval() async throws {
        try await resumePrivateRemoval(using: MacOwnerChallenge(store: self))
    }

    package func resumePrivateRemoval(using challenge: any OwnerChallenge) async throws {
        guard scope == .protected else { throw ReadingError.restricted }
        do {
            guard try PrivateLibraryLease.pending(files) else { return }
            let lease = try PrivateLibraryLease(files, exclusive: true, create: false)
            guard try lease.contains(PrivateLibraryLease.reserved) else { return }
            let retired = try lease.openDirectory(PrivateLibraryLease.reserved)
            defer { Darwin.close(retired) }
            try await finishPrivateRemoval(lease, retired: retired, using: challenge)
        } catch { throw PrivateRemovalFailure.incomplete }
    }

    func finishPrivateRemoval(
        _ lease: PrivateLibraryLease, retired: Int32, using challenge: any OwnerChallenge
    ) async throws {
        let name = PrivateLibraryLease.reserved
        guard try !lease.contains(files.directory.lastPathComponent), lease.owns(retired, named: name)
        else { throw PrivateRemovalFailure.incomplete }
        needsCleanup()
        await changes.warnings.discard()
        try lease.synchronize()
        try await challenge.deleteKey()
        checkpoint(.deletedPrivateKey)
        try removeContents(of: retired)
        guard lease.owns(retired, named: name), unlinkat(lease.descriptor, name, AT_REMOVEDIR) == 0 else {
            throw PrivateRemovalFailure.incomplete
        }
        try lease.synchronize()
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
