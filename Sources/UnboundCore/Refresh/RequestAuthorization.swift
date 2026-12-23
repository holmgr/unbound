import Darwin
import Foundation

/// A session grant alone does not grant consent for scheduled network activity.
/// Validate the same reservation at each point that can initiate a request.
enum RequestAuthorization: Sendable {
    case automatic(LibraryStore, RefreshAttempt)

    /// Waiting for the next chunk would keep a stalled connection alive.
    /// The catalog retires this attempt's marker only after committing a
    /// replacement, removal or opt-out. Watching it conveys no read access.
    func observeRevocation(_ stop: @escaping @Sendable () -> Void) throws
        -> any DispatchSourceFileSystemObject
    {
        switch self {
        case .automatic(let store, let attempt):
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

    func check() async throws {
        try Task.checkCancellation()
        switch self {
        case .automatic(let store, let attempt):
            try await store.requireAutomaticCheck(attempt)
        }
    }
}

extension LibraryStore {
    fileprivate func requireAutomaticCheck(_ attempt: RefreshAttempt) throws {
        do {
            try CatalogDatabase.transaction(files, .read, permit: attempt.permit) { db in
                let current = try db.current(attempt)
                guard current.automaticRefreshID == attempt.id, current.source == attempt.source else {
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
