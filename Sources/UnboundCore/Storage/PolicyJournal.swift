import Darwin
import Foundation

extension ManagedFiles {
    func policyPath(_ attempt: UUID) -> URL {
        directory.appending(component: attempt.uuidString + ".policy")
    }

    func retirePolicy(_ attempt: UUID) throws {
        if unlink(policyPath(attempt).path) != 0 && errno != ENOENT { throw StorageFailure.unavailable }
    }
}

/// A refresh can lose SQLite write access after the publisher has already
/// withdrawn permission. Reserve a separate record before contact. Only
/// a complete, authenticated entry allows the catalog to serve a response.
struct PolicyJournal: Sendable {
    enum Entry: Codable, Equatable, Sendable {
        case checking
        case requiresValidation([UUID])
        case withdrawn([UUID], verified: Date)
    }

    let files: ManagedFiles
    let permit: SessionPermit
    private static let maximum = 4 * 1024 * 1024

    func reserve(_ attempt: UUID) throws {
        let handle = try openRecord(attempt, creating: true, writing: true)
        defer { try? handle.close() }
        try write(.checking, to: handle, attempt: attempt)
        let parent = Darwin.open(files.directory.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard parent >= 0 else { throw StorageFailure.unavailable }
        defer { Darwin.close(parent) }
        guard fsync(parent) == 0 else { throw StorageFailure.unavailable }
    }

    func record(_ entry: Entry, for attempt: UUID) throws {
        guard entry != .checking else { throw StorageFailure.conflict }
        let handle = try openRecord(attempt, creating: false, writing: true)
        defer { try? handle.close() }
        guard try decode(handle, attempt: attempt) == .checking else { throw StorageFailure.conflict }
        try write(entry, to: handle, attempt: attempt)
    }

    func read(_ attempt: UUID) throws -> Entry {
        let handle = try openRecord(attempt, creating: false, writing: false)
        defer { try? handle.close() }
        return try decode(handle, attempt: attempt)
    }

    private func openRecord(_ attempt: UUID, creating: Bool, writing: Bool) throws -> FileHandle {
        try permit.require(files.scope)
        try Task.checkCancellation()
        var flags = O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | (writing ? O_RDWR : O_RDONLY)
        if creating { flags |= O_CREAT | O_EXCL }
        let fd = Darwin.open(files.policyPath(attempt).path, flags, 0o600)
        guard fd >= 0 else {
            switch errno {
            case ENOENT, ELOOP: throw StorageFailure.corrupt
            case EEXIST: throw StorageFailure.conflict
            case ENOSPC, EDQUOT: throw StorageFailure.outOfSpace
            default: throw StorageFailure.unavailable
            }
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var shape = stat()
        guard fstat(fd, &shape) == 0, shape.st_mode & S_IFMT == S_IFREG, shape.st_nlink == 1,
            shape.st_size <= Self.maximum
        else { throw StorageFailure.corrupt }
        guard flock(fd, (writing ? LOCK_EX : LOCK_SH) | LOCK_NB) == 0 else { throw StorageFailure.conflict }
        return handle
    }

    private func decode(_ handle: FileHandle, attempt: UUID) throws -> Entry {
        guard let data = try handle.read(upToCount: Self.maximum + 1), !data.isEmpty,
            data.count <= Self.maximum
        else { throw StorageFailure.corrupt }
        let clear = try permit.decode(data, for: .policy(attempt), in: files.scope)
        guard let entry = try? JSONDecoder().decode(Entry.self, from: clear) else {
            throw StorageFailure.corrupt
        }
        return entry
    }

    private func write(_ entry: Entry, to handle: FileHandle, attempt: UUID) throws {
        let bytes = try permit.encode(JSONEncoder().encode(entry), for: .policy(attempt), in: files.scope)
        guard bytes.count <= Self.maximum else { throw StorageFailure.tooLarge }
        // A torn replacement must never decode as the old checking entry.
        try handle.seek(toOffset: 0)
        try handle.truncate(atOffset: 0)
        try files.write(bytes, handle: handle)
        try files.finish(handle)
    }
}
