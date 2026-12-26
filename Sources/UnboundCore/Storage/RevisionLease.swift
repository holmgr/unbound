import Darwin
import Foundation

/// Protect a displayed revision across windows and processes. The lock
/// belongs to an empty marker, so policy withdrawal can still unlink the
/// actual PDF immediately. A process exit releases all its locks.
final class RevisionLease: Sendable {
    private let descriptor: Int32
    private let marker: String?

    private let access: PrivateLibraryLease?

    init(_ files: ManagedFiles, revision: UUID, exclusive: Bool, createMarker: Bool = true) throws {
        access = try PrivateLibraryLease.access(files)
        let parent = Darwin.open(files.directory.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard parent >= 0 else { throw StorageFailure.unavailable }
        defer { Darwin.close(parent) }
        let name = revision.uuidString + ".view"
        let flags = O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | (createMarker ? O_CREAT : 0)
        let fd = openat(parent, name, flags, 0o600)
        guard fd >= 0 else {
            if !createMarker && errno == ENOENT { throw StorageFailure.notFound }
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
        marker = exclusive ? name : nil
        descriptor = fd
        keep = true
    }

    /// Only the exclusive holder can retire its own marker. A reader
    /// racing unlink must pass the inode check after acquiring its lock.
    func retire(in files: ManagedFiles) throws {
        guard let marker else { throw StorageFailure.conflict }
        let parent = Darwin.open(files.directory.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard parent >= 0 else { throw StorageFailure.unavailable }
        defer { Darwin.close(parent) }
        var actual = stat()
        var path = stat()
        guard fstat(descriptor, &actual) == 0,
            fstatat(parent, marker, &path, AT_SYMLINK_NOFOLLOW) == 0,
            actual.st_dev == path.st_dev, actual.st_ino == path.st_ino,
            path.st_nlink == 1, path.st_size == 0
        else { throw StorageFailure.conflict }
        guard unlinkat(parent, marker, 0) == 0 else { throw StorageFailure.unavailable }
    }

    deinit {
        while flock(descriptor, LOCK_UN) != 0 && errno == EINTR {}
        Darwin.close(descriptor)
    }
}

extension LibraryStore {
    func reserveRevision(
        _ revision: UUID, forReclaiming: Bool, permit: SessionPermit, createMarker: Bool = true
    ) throws -> RevisionLease {
        try permit.require(scope)
        try Task.checkCancellation()
        let lease = try RevisionLease(
            files, revision: revision, exclusive: forReclaiming, createMarker: createMarker)
        try permit.check()
        return lease
    }
}
