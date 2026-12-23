import Foundation

/// A session grant alone does not grant consent for scheduled network activity.
/// Validate the same reservation at each point that can initiate a request.
enum RequestAuthorization: Sendable {
    case automatic(LibraryStore, RefreshAttempt)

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
