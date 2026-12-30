import CryptoKit
import Darwin
import Foundation
import os

/// Coordinate the gap before a source has a catalog ID. There is no
/// persistent address, even when the first response turns out to be no-store.
final class FirstOpen: Sendable {
    private struct Root: Equatable, Sendable {
        let volume: dev_t
        let inode: ino_t
    }

    /// One process owns first registrations in this profile while any are
    /// active. Its windows can still fetch unrelated sources concurrently.
    /// The kernel releases this lock if the process dies.
    private final class Owner: Sendable {
        let root: Root
        let descriptor: Int32
        let salt = SymmetricKey(size: .bits256)
        init(root: Root, descriptor: Int32) throws {
            guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
                throw errno == EWOULDBLOCK ? StorageFailure.conflict : StorageFailure.unavailable
            }
            self.root = root
            self.descriptor = descriptor
        }
        deinit {
            while flock(descriptor, LOCK_UN) != 0 && errno == EINTR {}
            Darwin.close(descriptor)
        }
    }

    private typealias Waiting = CheckedContinuation<PublisherRegistration?, any Error>
    private struct Request: Sendable {
        let id: UUID
        let owner: Owner
        let scope: Protection
        let address: Data
        var sending = false
        var registered: PublisherRegistration?
        var waiting: Waiting?

        func matches(_ other: Request) -> Bool {
            owner === other.owner && scope == other.scope && address == other.address
        }
    }
    private static let requests = OSAllocatedUnfairLock(initialState: [Request]())
    private let id = UUID()
    private let permit: SessionPermit

    init(files: ManagedFiles, source: PublisherURL, permit: SessionPermit) throws {
        try permit.require(files.scope)
        try Task.checkCancellation()
        self.permit = permit
        let parent = files.directory.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: parent, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let fd = Darwin.open(parent.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw StorageFailure.unavailable }
        var inherited = false
        defer { if !inherited { Darwin.close(fd) } }
        var shape = stat()
        guard fstat(fd, &shape) == 0 else { throw StorageFailure.unavailable }
        let root = Root(volume: shape.st_dev, inode: shape.st_ino)
        inherited = try Self.requests.withLock { list in
            let owner: Owner
            if let current = list.first(where: { $0.owner.root == root }) {
                owner = current.owner
            } else {
                owner = try Owner(root: root, descriptor: fd)
            }
            let address = HMAC<SHA256>.authenticationCode(
                for: Data(source.url.absoluteString.utf8), using: owner.salt)
            list.append(Request(id: id, owner: owner, scope: files.scope, address: Data(address)))
            return owner.descriptor == fd
        }
    }

    /// Enter after the connecting callback. A prior winner can be used
    /// only by its original registration, including the first revision.
    func enter(publishing: Bool = false) async throws -> PublisherRegistration? {
        try Task.checkCancellation()
        let hook = try permit.cancelOnRevoke { [weak self] in self?.withdraw(ReadingError.stale) }
        defer { permit.finished(hook) }
        let result: PublisherRegistration? = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { ready in
                Self.requests.withLock { list in
                    if Task.isCancelled {
                        ready.resume(throwing: CancellationError())
                        return
                    }
                    guard let index = list.firstIndex(where: { $0.id == id }) else {
                        ready.resume(throwing: ReadingError.stale)
                        return
                    }
                    let current = list[index]
                    if let registration = current.registered {
                        ready.resume(returning: registration)
                    } else if current.sending && publishing {
                        ready.resume(returning: nil)
                    } else if current.sending || current.waiting != nil {
                        ready.resume(throwing: StorageFailure.conflict)
                    } else if list.contains(where: { $0.sending && current.matches($0) }) {
                        list[index].waiting = ready
                    } else {
                        list[index].sending = true
                        ready.resume(returning: nil)
                    }
                }
            }
        } onCancel: {
            self.withdraw(CancellationError())
        }
        try Task.checkCancellation()
        try permit.check()
        return result
    }

    /// Called only on a successful catalog commit, before any observer can
    /// remove the link. Include windows still in their connecting callback.
    func registered(_ document: PublisherRegistration) {
        Self.requests.withLock { list in
            guard let current = list.first(where: { $0.id == id && $0.sending }) else { return }
            for i in list.indices where list[i].matches(current) && list[i].registered == nil {
                list[i].registered = document
                list[i].sending = false
                list[i].waiting?.resume(returning: document)
                list[i].waiting = nil
            }
        }
    }

    private func withdraw(_ error: any Error) {
        Self.requests.withLock { list in
            guard let i = list.firstIndex(where: { $0.id == id && !$0.sending }) else { return }
            list.remove(at: i).waiting?.resume(throwing: error)
        }
    }

    func finish() {
        Self.requests.withLock { list in
            guard let i = list.firstIndex(where: { $0.id == id }) else { return }
            let done = list.remove(at: i)
            done.waiting?.resume(throwing: CancellationError())
            // The first request failed or was online-only. The next reader
            // gets a fresh request, never another window's temporary body.
            if done.sending, let next = list.firstIndex(where: { done.matches($0) && $0.waiting != nil }) {
                list[next].sending = true
                list[next].waiting?.resume(returning: nil)
                list[next].waiting = nil
            }
        }
    }

    deinit { finish() }
}
