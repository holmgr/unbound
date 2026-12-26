import Darwin
import Foundation

/// FirstOpen separately locks the profile root. Use an empty, stable sibling
/// for coordination across renames and an open parent descriptor for paths.
/// The sibling contains no library files and is never unlinked under waiters.
final class PrivateLibraryLease: Sendable {
    static let reserved = "RemovingProtected.noindex"
    enum Gate: String {
        case access = ".LibraryCoordination"
        case enrollment = ".LibraryEnrollment"
    }
    let descriptor: Int32
    private let lock: Int32

    static func access(_ files: ManagedFiles) throws -> PrivateLibraryLease? {
        guard files.scope == .protected else { return nil }
        return try PrivateLibraryLease(files, exclusive: false)
    }

    /// Separate from session access so a window can authenticate removal
    /// without dropping its own grant until the owner actually consents.
    static func removalIntent(in root: URL) async throws -> PrivateLibraryLease {
        do {
            return try PrivateLibraryLease(
                ManagedFiles(root: root, scope: .protected), exclusive: true, gate: .enrollment)
        } catch { throw PrivateRemovalFailure.busy }
    }

    init(_ files: ManagedFiles, exclusive: Bool, create: Bool = true, gate: Gate = .access) throws {
        guard files.scope == .protected else { throw ReadingError.restricted }
        let root = files.directory.deletingLastPathComponent()
        if create {
            do {
                try FileManager.default.createDirectory(
                    at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } catch { throw StorageFailure.unavailable }
        }
        let flags = O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW
        let parent = Darwin.open(root.path, flags)
        guard parent >= 0 else {
            throw errno == ENOENT ? StorageFailure.notFound : StorageFailure.unavailable
        }
        var keep = false
        defer { if !keep { Darwin.close(parent) } }
        if mkdirat(parent, gate.rawValue, 0o700) != 0 && errno != EEXIST { throw StorageFailure.unavailable }
        let fd = openat(parent, gate.rawValue, flags)
        guard fd >= 0 else { throw StorageFailure.unavailable }
        defer { if !keep { Darwin.close(fd) } }
        guard flock(fd, (exclusive ? LOCK_EX : LOCK_SH) | LOCK_NB) == 0 else {
            throw errno == EWOULDBLOCK ? StorageFailure.conflict : StorageFailure.unavailable
        }
        var info = stat()
        var path = stat()
        guard fstat(fd, &info) == 0, fstatat(parent, gate.rawValue, &path, AT_SYMLINK_NOFOLLOW) == 0,
            info.st_dev == path.st_dev, info.st_ino == path.st_ino
        else { throw StorageFailure.conflict }
        descriptor = parent
        lock = fd
        keep = true
        if !exclusive, try contains(Self.reserved) { throw StorageFailure.conflict }
    }

    func contains(_ name: String) throws -> Bool {
        var info = stat()
        if fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { return true }
        guard errno == ENOENT else { throw StorageFailure.unavailable }
        return false
    }

    deinit {
        while flock(lock, LOCK_UN) != 0 && errno == EINTR {}
        Darwin.close(lock)
        Darwin.close(descriptor)
    }
}
