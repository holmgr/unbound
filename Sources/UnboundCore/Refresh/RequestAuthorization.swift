import Darwin
import Foundation

/// Removing a download or forgetting a link can end even an explicit check.
/// Validate the same reservation at each point that can initiate a request.
enum RequestAuthorization: Sendable {
    case refresh(LibraryStore, RefreshAttempt, automatic: Bool)

    /// Waiting for the next chunk would keep a stalled connection alive.
    /// The catalog retires this attempt's marker only after committing a
    /// replacement, removal or opt-out. Watching it conveys no read access.
    func observeRevocation(_ stop: @escaping @Sendable () -> Void) throws
        -> any DispatchSourceFileSystemObject
    {
        switch self {
        case .refresh(let store, let attempt, _):
            try attempt.permit.require(store.scope)
            let path = store.files.policyPath(attempt.id)
            let fd = Darwin.open(path.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else {
                if errno == ENOENT { throw CancellationError() }
                throw StorageFailure.unavailable
            }
            var shape = stat()
            guard fstat(fd, &shape) == 0, shape.st_mode & S_IFMT == S_IFREG, shape.st_nlink == 1 else {
                Darwin.close(fd)
                throw StorageFailure.corrupt
            }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.delete, .rename, .revoke], queue: .global(qos: .utility))
            source.setEventHandler(handler: stop)
            source.setCancelHandler { Darwin.close(fd) }
            source.activate()
            return source
        }
    }

    /// Navigation withdraws permission for further requests. A response to a
    /// request already sent still needs its ordinary catalog and policy checks.
    func checkBeforeContact() async throws {
        try await check()
        switch self {
        case .refresh(_, let attempt, _):
            try await attempt.requirePassage?()
        }
    }

    func check() async throws {
        try Task.checkCancellation()
        switch self {
        case .refresh(let store, let attempt, let automatic):
            try await store.requireCheck(attempt, automatic: automatic)
        }
    }
}

extension LibraryStore {
    fileprivate func requireCheck(_ attempt: RefreshAttempt, automatic: Bool) throws {
        do {
            try CatalogDatabase.transaction(files, .read, permit: attempt.permit) { db in
                let current = try db.current(attempt)
                guard current.automaticRefreshID == (automatic ? attempt.id : nil),
                    current.source == attempt.source
                else {
                    throw CancellationError()
                }
            }
        } catch ReadingError.stale {
            try attempt.permit.require(scope)
            throw CancellationError()
        } catch StorageFailure.notFound {
            throw CancellationError()
        }
    }
}
