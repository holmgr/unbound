import Foundation

public enum CheckFailure: String, Sendable, Codable {
    case notFound, invalidPDF, interrupted, timedOut, offline, downloadLimit, outOfSpace, storage, policy,
        unavailable

    init(_ error: any Error) {
        switch error {
        case TransportFailure.notFound: self = .notFound
        case TransportFailure.notPDF, is PDFReadError: self = .invalidPDF
        case TransportFailure.truncated, is CancellationError: self = .interrupted
        case TransportFailure.timedOut: self = .timedOut
        case TransportFailure.offline, LinkFailure.resolutionFailed: self = .offline
        case StorageFailure.downloadLimit: self = .downloadLimit
        case StorageFailure.outOfSpace: self = .outOfSpace
        case is StorageFailure: self = .storage
        case is LinkFailure, TransportFailure.untrusted, TransportFailure.authentication,
            TransportFailure.costRestricted, TransportFailure.redirectLimit, TransportFailure.tooLarge:
            self = .policy
        default: self = .unavailable
        }
    }
}

extension PublisherTransfer: StagedResponse {}

extension LinkedLibrary {
    public func check(
        _ document: UUID, permit: SessionPermit, automatic: Bool = false,
        progress: @escaping @Sendable (TransferProgress) async -> Void = { _ in }
    ) async throws -> RefreshResult {
        guard
            let result = try await store.checks.run(
                document, using: self, permit: permit, automatic: automatic, trigger: nil, progress: progress
            )
        else { throw ReadingError.restricted }
        return result
    }

    func check(
        _ attempt: RefreshAttempt, automatic: Bool,
        progress: @escaping @Sendable (TransferProgress) async -> Void
    ) async throws -> RefreshResult {
        let permit = attempt.permit
        do {
            for conditional in [true, false] {
                try permit.check()
                try Task.checkCancellation()
                let result = try await request(
                    attempt, conditional: conditional, automatic: automatic, progress: progress
                ).result
                try permit.check()
                if result != .retryUnconditionally {
                    attempt.activity.finish()
                    await store.changes.changedLink(attempt.document, in: store)
                    return result
                }
            }
            throw TransportFailure.invalidResponse
        } catch {
            // Preserve the original failure even if revocation or a full disk prevents an update.
            try? await store.failed(attempt, problem: CheckFailure(error))
            attempt.activity.finish()
            await store.changes.changedLink(attempt.document, in: store)
            throw error
        }
    }

    /// A check publishes only the result. A body with no storage permission
    /// is scoped to the transfer that received it, never a later inspection.
    enum Delivery: Sendable {
        case completed(RefreshResult)
        case temporary(Data)

        var result: RefreshResult {
            switch self {
            case .completed(let outcome): outcome
            case .temporary: .onlineOnly
            }
        }
    }

    func request(
        _ attempt: RefreshAttempt, conditional: Bool, automatic: Bool,
        progress: @escaping @Sendable (TransferProgress) async -> Void
    ) async throws -> Delivery {
        let authorization = RequestAuthorization.refresh(store, attempt, automatic: automatic)
        let sink = PDFResponse(store: store, permit: attempt.permit, progress: progress) { response in
            try await store.startResponse(attempt, response: response)
        }
        do {
            await progress(.connecting)
            let result = try await http.transfer(
                from: attempt.source, validating: conditional ? attempt : nil, automatic: automatic,
                permit: attempt.permit, authorization: authorization,
                now: store.now,
                receive: { part in
                    if case .response(let header) = part {
                        try await authorization.check()
                        if header.head.status == 304 { return }
                    }
                    try await sink.consume(part)
                })
            if result.head.status == 304 {
                guard conditional, !result.sent.isEmpty else { throw TransportFailure.invalidResponse }
                return .completed(
                    try await store.notModified(
                        attempt, at: result.destination, sent: result.sent,
                        headers: result.head.fields, requested: result.requested, received: result.received))
            }
            let body = try await sink.finish()
            try await authorization.check()
            switch body {
            case .stored(let transfer): return .completed(try await store.finishResponse(transfer))
            case .online(let response, let bytes):
                _ = try await store.finishOnlineCheck(attempt, response: response, bytes: bytes)
                return .temporary(bytes)
            }
        } catch {
            await sink.cancel()
            throw error
        }
    }
}

extension LibraryStore {
    func failed(_ attempt: RefreshAttempt, problem: CheckFailure) throws {
        try CatalogDatabase.transaction(files, .write, permit: attempt.permit) { db in
            var document = try db.current(attempt)
            document.refreshID = nil
            document.lastFailure = problem
            try db.save(document)
        }
    }
}
