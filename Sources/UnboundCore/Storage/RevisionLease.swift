import Darwin
import Foundation

/// Protect a displayed revision across windows and processes. The lock
/// belongs to an empty marker, so policy withdrawal can still unlink the
/// actual PDF immediately. A process exit releases all its locks.
final class RevisionLease: Sendable {
    private let descriptor: Int32

    init(_ files: ManagedFiles, revision: UUID, exclusive: Bool) throws {
        let parent = Darwin.open(files.directory.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard parent >= 0 else { throw StorageFailure.unavailable }
        defer { Darwin.close(parent) }
        let name = revision.uuidString + ".view"
        let fd = openat(parent, name, O_RDWR | O_CLOEXEC | O_CREAT | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else {
            if errno == ENOSPC || errno == EDQUOT { throw StorageFailure.outOfSpace }
            throw StorageFailure.unavailable
        }
        var keep = false
        defer { if !keep { Darwin.close(fd) } }
        var status = stat()
        guard fstat(fd, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
            status.st_size == 0, status.st_nlink == 1
        else { throw StorageFailure.corrupt }
        guard flock(fd, (exclusive ? LOCK_EX : LOCK_SH) | LOCK_NB) == 0 else {
            throw errno == EWOULDBLOCK ? StorageFailure.conflict : StorageFailure.unavailable
        }
        var current = stat()
        guard fstatat(parent, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
            current.st_dev == status.st_dev, current.st_ino == status.st_ino, current.st_nlink == 1
        else { throw StorageFailure.conflict }
        descriptor = fd
        keep = true
    }

    deinit {
        while flock(descriptor, LOCK_UN) != 0 && errno == EINTR {}
        Darwin.close(descriptor)
    }
}

extension LibraryStore {
    func reserveRevision(_ revision: UUID, forReclaiming: Bool, permit: SessionPermit) throws -> RevisionLease
    {
        try permit.require(scope)
        try Task.checkCancellation()
        let lease = try RevisionLease(files, revision: revision, exclusive: forReclaiming)
        try permit.check()
        return lease
    }
}
