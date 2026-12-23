import Darwin
import Foundation

/// A store-owned directory on the target volume. Callers can supply only opaque object identities.
struct ManagedFiles: Sendable {
    let directory: URL
    let scope: Protection
    let identity = CatalogDatabase.Identity()

    let checkpoint: @Sendable (StorageCheckpoint) -> Void

    init(
        root: URL, scope: Protection, checkpoint: @escaping @Sendable (StorageCheckpoint) -> Void = { _ in }
    ) {
        self.checkpoint = checkpoint
        self.scope = scope
        directory = root.appending(component: scope == .ordinary ? "Ordinary.noindex" : "Protected.noindex")
    }

    func prepare() throws {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard
                try FileManager.default.attributesOfItem(atPath: directory.path)[.type]
                    as? FileAttributeType == .typeDirectory
            else { throw StorageFailure.unavailable }
        } catch { throw Self.failure(error) }
    }

    func path(_ id: UUID, staged: Bool) -> URL {
        directory.appending(component: id.uuidString + (staged ? ".partial" : ".body"))
    }

    func create(_ id: UUID) throws -> FileHandle {
        try prepare()
        let fd = Darwin.open(
            path(id, staged: true).path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Self.posix(errno) }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    func read(_ receipt: BodyReceipt, staged: Bool, permit: SessionPermit) throws -> Data {
        try permit.require(receipt.scope)
        try Task.checkCancellation()
        let fd = Darwin.open(
            path(receipt.id, staged: staged).path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw Self.posix(errno) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var status = stat()
        guard fstat(fd, &status) == 0, (status.st_mode & S_IFMT) == S_IFREG else {
            throw StorageFailure.corrupt
        }
        return try receipt.open(permit: permit) { count in
            // FileHandle can autorelease a full frame. Bound temporary storage to
            // one read even when the calling executor has a long-lived pool.
            try autoreleasepool {
                do {
                    var data = try handle.read(upToCount: count) ?? Data()
                    while !data.isEmpty, data.count < count,
                        let next = try handle.read(upToCount: count - data.count), !next.isEmpty
                    { data.append(next) }
                    return data
                } catch { throw Self.failure(error) }
            }
        }
    }

    func write(_ bytes: Data, handle: FileHandle) throws {
        do { try handle.write(contentsOf: bytes) } catch { throw Self.failure(error) }
    }

    func finish(_ handle: FileHandle) throws {
        guard fcntl(handle.fileDescriptor, F_FULLFSYNC) == 0 else { throw Self.posix(errno) }
        do { try handle.close() } catch { throw Self.failure(error) }
    }

    func install(_ id: UUID) throws {
        let source = path(id, staged: true)
        let destination = path(id, staged: false)
        let fd = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Self.posix(errno) }
        defer { Darwin.close(fd) }
        guard
            renameatx_np(
                fd, source.lastPathComponent, fd, destination.lastPathComponent, UInt32(RENAME_EXCL)
            ) == 0
        else { throw Self.posix(errno) }
        guard fsync(fd) == 0 else { throw Self.posix(errno) }
    }

    func remove(_ id: UUID, staged: Bool) throws {
        if unlink(path(id, staged: staged).path) != 0 && errno != ENOENT { throw Self.posix(errno) }
    }

    private static func posix(_ code: Int32) -> StorageFailure {
        switch code {
        case ENOENT: .notFound
        case ENOSPC, EDQUOT: .outOfSpace
        case EEXIST: .conflict
        default: .unavailable
        }
    }

    private static func failure(_ error: any Error) -> StorageFailure {
        if let storage = error as? StorageFailure { return storage }
        let cause = error as NSError
        if cause.domain == NSCocoaErrorDomain && cause.code == NSFileWriteOutOfSpaceError {
            return .outOfSpace
        }
        if cause.domain == NSPOSIXErrorDomain { return posix(Int32(clamping: cause.code)) }
        if let underlying = cause.userInfo[NSUnderlyingErrorKey] as? NSError,
            underlying.domain == NSPOSIXErrorDomain
        {
            return posix(Int32(clamping: underlying.code))
        }
        return .unavailable
    }
}
