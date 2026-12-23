import Darwin
import Foundation

extension ManagedFiles {
    func policyPath(_ attempt: UUID) -> URL {
        directory.appending(component: attempt.uuidString + ".policy")
    }

    func restrictionPath(_ attempt: UUID) -> URL {
        directory.appending(component: attempt.uuidString + ".restriction")
    }

    func retirePolicy(_ attempt: UUID) throws {
        // Remove the earlier checking record first. Even interrupted cleanup
        // must never leave a checking record in place of a restriction.
        for url in [policyPath(attempt), restrictionPath(attempt)] {
            if unlink(url.path) != 0 && errno != ENOENT { throw StorageFailure.unavailable }
        }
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
        try write(seal(.checking, for: attempt), to: handle)
        try syncDirectory()
    }

    private func syncDirectory() throws {
        let parent = Darwin.open(files.directory.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard parent >= 0 else { throw StorageFailure.unavailable }
        defer { Darwin.close(parent) }
        guard fsync(parent) == 0 else { throw StorageFailure.unavailable }
    }

    func record(_ entry: Entry, for attempt: UUID) throws {
        guard entry != .checking else { throw StorageFailure.conflict }
        try replaceChecking(with: seal(entry, for: attempt), attempt: attempt)
    }

    private func replaceChecking(with bytes: Data, attempt: UUID) throws {
        let handle = try openRecord(attempt, creating: false, writing: true)
        defer { try? handle.close() }
        guard try decode(handle, attempt: attempt) == .checking else { throw StorageFailure.conflict }
        try write(bytes, to: handle)
    }

    /// Called only in the writer transaction after authenticating the current
    /// checking record. A concurrent reader or immutable inode can prevent an
    /// in-place update. Publish an independent terminal entry in that case.
    /// Always allow SQLite to commit the restriction, even on a full volume.
    func restrict(_ entry: Entry, for attempt: UUID, checkpoint: (StorageCheckpoint) -> Void = { _ in })
        -> Bool
    {
        // Seal the denial before authorizing publication. Once the checking
        // record has been verified, cancellation cannot discard the denial or
        // strand a missing policy reference in a rolled-back transaction.
        guard entry != .checking, let bytes = try? seal(entry, for: attempt),
            (try? read(attempt)) == .checking
        else { return false }
        checkpoint(.authorizedRestriction)
        do {
            try replaceChecking(with: bytes, attempt: attempt)
            return true
        } catch {
            checkpoint(.willWriteRestrictionFallback)
            do {
                // This one create-only write needs no live key or PDF access.
                let handle = try openFile(files.restrictionPath(attempt), creating: true, writing: true)
                defer { try? handle.close() }
                try write(bytes, to: handle)
                try syncDirectory()
                return true
            } catch {
                // Invalidate the old checking record if storage cannot accept
                // either write. A missing or torn record blocks future reads.
                _ = unlink(files.policyPath(attempt).path)
                return false
            }
        }
    }

    func read(_ attempt: UUID) throws -> Entry {
        try permit.require(files.scope)
        var shape = stat()
        if lstat(files.restrictionPath(attempt).path, &shape) == 0 {
            let handle = try openRecord(attempt, creating: false, writing: false, restriction: true)
            defer { try? handle.close() }
            let decision = try decode(handle, attempt: attempt)
            guard decision != .checking else { throw StorageFailure.corrupt }
            return decision
        }
        guard errno == ENOENT else { throw StorageFailure.unavailable }
        let handle = try openRecord(attempt, creating: false, writing: false)
        defer { try? handle.close() }
        return try decode(handle, attempt: attempt)
    }

    private func openRecord(_ attempt: UUID, creating: Bool, writing: Bool, restriction: Bool = false) throws
        -> FileHandle
    {
        try permit.require(files.scope)
        try Task.checkCancellation()
        let url = restriction ? files.restrictionPath(attempt) : files.policyPath(attempt)
        return try openFile(url, creating: creating, writing: writing)
    }

    private func openFile(_ url: URL, creating: Bool, writing: Bool) throws -> FileHandle {
        var flags = O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | (writing ? O_RDWR : O_RDONLY)
        if creating { flags |= O_CREAT | O_EXCL }
        let fd = Darwin.open(url.path, flags, 0o600)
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

    private func seal(_ entry: Entry, for attempt: UUID) throws -> Data {
        let bytes = try permit.encode(JSONEncoder().encode(entry), for: .policy(attempt), in: files.scope)
        guard bytes.count <= Self.maximum else { throw StorageFailure.tooLarge }
        return bytes
    }

    private func write(_ bytes: Data, to handle: FileHandle) throws {
        // A torn replacement must never decode as the old checking entry.
        try handle.seek(toOffset: 0)
        try handle.truncate(atOffset: 0)
        try files.write(bytes, handle: handle)
        try files.finish(handle)
    }
}
