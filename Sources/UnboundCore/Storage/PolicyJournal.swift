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
        case withdrawn([UUID], verified: Date, displayed: [UUID]? = nil)
    }

    // The original withdrawal fields remain authoritative if optional
    // display evidence is unreadable. Authentication still covers the entry.
    private enum RequiredDecision: Decodable {
        case withdrawn([UUID], verified: Date)
    }

    let files: ManagedFiles
    let permit: SessionPermit
    private static let maximum = 4 * 1024 * 1024

    func reserve(_ attempt: UUID) throws {
        let bytes = try seal(.checking, for: attempt)
        try Task.checkCancellation()
        try create(files.policyPath(attempt), with: bytes)
    }

    private func create(_ url: URL, with bytes: Data) throws {
        let handle = try openFile(url, creating: true)
        defer { try? handle.close() }
        try files.write(bytes, handle: handle)
        try files.finish(handle)
        try syncDirectory()
    }

    private func syncDirectory() throws {
        let parent = Darwin.open(files.directory.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard parent >= 0 else { throw StorageFailure.unavailable }
        defer { Darwin.close(parent) }
        guard fsync(parent) == 0 else { throw StorageFailure.unavailable }
    }

    func record(_ entry: Entry, for attempt: UUID) throws {
        guard entry != .checking, try read(attempt) == .checking else { throw StorageFailure.conflict }
        try create(files.restrictionPath(attempt), with: seal(entry, for: attempt))
    }

    /// Called only in the writer transaction. The terminal entry is a separate
    /// file, so an interrupted write cannot damage the checking record.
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
            // This create-only write needs no live key or PDF access.
            try create(files.restrictionPath(attempt), with: bytes)
            return true
        } catch {
            // A missing or torn record suspends reuse of this document.
            _ = unlink(files.policyPath(attempt).path)
            return false
        }
    }

    func read(_ attempt: UUID) throws -> Entry {
        try permit.require(files.scope)
        var shape = stat()
        if lstat(files.restrictionPath(attempt).path, &shape) == 0 {
            let decision = try decode(files.restrictionPath(attempt), attempt: attempt)
            guard decision != .checking else { throw StorageFailure.corrupt }
            return decision
        }
        guard errno == ENOENT else { throw StorageFailure.unavailable }
        return try decode(files.policyPath(attempt), attempt: attempt)
    }

    private func openFile(_ url: URL, creating: Bool) throws -> FileHandle {
        let flags = O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | (creating ? O_RDWR | O_CREAT | O_EXCL : O_RDONLY)
        let fd = Darwin.open(url.path, flags, 0o600)
        guard fd >= 0 else {
            switch errno {
            case ENOENT, ELOOP, EACCES, EPERM, EIO: throw StorageFailure.corrupt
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
        guard flock(fd, (creating ? LOCK_EX : LOCK_SH) | LOCK_NB) == 0 else { throw StorageFailure.conflict }
        return handle
    }

    private func decode(_ url: URL, attempt: UUID) throws -> Entry {
        try Task.checkCancellation()
        let handle = try openFile(url, creating: false)
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: Self.maximum + 1), !data.isEmpty,
            data.count <= Self.maximum
        else { throw StorageFailure.corrupt }
        let clear = try permit.decode(data, for: .policy(attempt), in: files.scope)
        let decoder = JSONDecoder()
        if let entry = try? decoder.decode(Entry.self, from: clear) { return entry }
        if case .withdrawn(let ids, let verified) = try? decoder.decode(RequiredDecision.self, from: clear) {
            return .withdrawn(ids, verified: verified)
        }
        throw StorageFailure.corrupt
    }

    private func seal(_ entry: Entry, for attempt: UUID) throws -> Data {
        let bytes = try permit.encode(JSONEncoder().encode(entry), for: .policy(attempt), in: files.scope)
        guard bytes.count <= Self.maximum else {
            if case .withdrawn(let ids, let verified, .some) = entry {
                return try seal(.withdrawn(ids, verified: verified), for: attempt)
            }
            throw StorageFailure.tooLarge
        }
        return bytes
    }
}
