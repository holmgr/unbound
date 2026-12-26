import Darwin
import Foundation

/// A locked window has no session lease. Retain the directory itself through
/// the prompt so an inode cannot be reused for a newly enrolled library.
final class PrivateRemovalTarget: Sendable {
    private let name: String?
    private let descriptor: Int32

    private init(name: String? = nil, descriptor: Int32 = -1) {
        self.name = name
        self.descriptor = descriptor
    }

    static func capture(in root: URL) async throws -> PrivateRemovalTarget {
        let flags = O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW
        let parent = Darwin.open(root.path, flags)
        if parent < 0 && errno == ENOENT { return PrivateRemovalTarget() }
        guard parent >= 0 else { throw PrivateRemovalFailure.busy }
        defer { Darwin.close(parent) }
        for name in [PrivateLibraryLease.reserved, "Protected.noindex"] {
            let fd = openat(parent, name, flags)
            if fd >= 0 { return PrivateRemovalTarget(name: name, descriptor: fd) }
            guard errno == ENOENT else {
                throw name == PrivateLibraryLease.reserved
                    ? PrivateRemovalFailure.incomplete : PrivateRemovalFailure.busy
            }
        }
        return PrivateRemovalTarget()
    }

    func requireCurrent(in lease: PrivateLibraryLease) throws {
        if let name {
            guard lease.owns(descriptor, named: name) else { throw ReadingError.stale }
        } else {
            guard try !lease.contains(PrivateLibraryLease.reserved), try !lease.contains("Protected.noindex")
            else { throw ReadingError.stale }
        }
    }

    deinit {
        if descriptor >= 0 { Darwin.close(descriptor) }
    }
}
