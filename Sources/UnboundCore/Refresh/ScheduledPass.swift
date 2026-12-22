import Darwin
import Foundation

extension LinkedLibrary {
    public enum ScheduledPass: Sendable { case finished, deferred }

    /// The application can run one pass per library. Keep a second slot free
    /// for the reader, and return control to macOS between publishers.
    public func runScheduledChecks(
        permit: SessionPermit, shouldDefer: @MainActor @Sendable () -> Bool = { false }
    ) async throws -> ScheduledPass {
        try permit.require(store.scope)
        try Task.checkCancellation()
        guard !(await shouldDefer()) else { return .deferred }
        for document in try await store.scheduledDocuments(permit: permit) {
            try permit.check()
            try Task.checkCancellation()
            guard !(await shouldDefer()) else { return .deferred }
            do {
                _ = try await checkIfDue(document, on: .scheduled, permit: permit)
            } catch {
                // Checks record their own failure and retry time. Neither one
                // unavailable host nor a per-link opt-out blocks the next one.
                try permit.check()
                try Task.checkCancellation()
            }
        }
        try permit.check()
        try Task.checkCancellation()
        return .finished
    }
}

extension LibraryStore {
    fileprivate func scheduledDocuments(permit: SessionPermit) throws -> [UUID] {
        try permit.require(scope)
        try Task.checkCancellation()
        var info = stat()
        guard lstat(files.directory.path, &info) == 0 else {
            if errno == ENOENT { return [] }
            throw StorageFailure.unavailable
        }
        try prepareForReading(permit: permit)
        return try dueDocuments(permit: permit)
    }
}
