import Foundation
import UnboundCore

struct LinkRecovery {
    let problem: ReaderProblem
    let retry: ReaderRequest
    var host: String?
    var offer: SavedUpdate?
    var online: OnlineUpdate?
    var notice: SavedChangeNotice?
}

extension ReaderRequest {
    @MainActor
    func linkRecovery(
        _ failure: Error, session: WindowSession, store: LibraryStore?, permit: SessionPermit,
        openingHost: String?
    ) async -> LinkRecovery? {
        if let store {
            do {
                if let review = try await reviewLink(
                    after: failure, session: session, store: store, permit: permit)
                {
                    return review
                }
            } catch {
                return LinkRecovery(problem: .publisher(PublisherProblem(error)), retry: original)
            }
        }
        switch self {
        case .online:
            return LinkRecovery(
                problem: .publisher(PublisherProblem(failure)), retry: self, host: openingHost)
        case .savedRevision:
            return LinkRecovery(
                problem: .publisher(PublisherProblem(failure)), retry: original, host: openingHost)
        case .linked(let document, let restoring, let explicit):
            guard let store else { return nil }
            if explicit != .restore {
                return LinkRecovery(
                    problem: .publisher(PublisherProblem(failure)), retry: self, host: openingHost)
            }
            // Only a deliberate retry can reconnect a restored window.
            let item = try? await store.item(
                document, permit: permit, restoring: restoring ? session.id : nil)
            if let item, item.reuse == .connectionRequired {
                return LinkRecovery(
                    problem: .publisher(.restricted),
                    retry: .linked(document, restoring: restoring, access: .reconnect), host: item.host)
            }
            return LinkRecovery(problem: .publisher(.storage), retry: self)
        case .publisher(let link):
            let problem: ReaderProblem
            switch failure {
            case TransportFailure.tooLarge, PDFReadError.tooLarge: problem = .tooLarge
            case TransportFailure.notPDF, PDFReadError.invalid: problem = .invalid
            case PDFReadError.passwordRequired: problem = .password
            default: problem = .publisher(PublisherProblem(failure))
            }
            // Bind a failed repeat open to its saved identity. Forgetting the
            // link must also withdraw this window's old permission to retry.
            if let store, let id = try? await link.savedDocument(in: store, for: session) {
                return LinkRecovery(
                    problem: problem, retry: .linked(id, restoring: false, access: .reconnect),
                    host: openingHost)
            }
            return LinkRecovery(problem: problem, retry: self)
        default: return nil
        }
    }
}

extension ReaderRequest {
    /// A failed restoration can review a different permitted revision. Do not
    /// try to read an expired old body, or validate the update before consent.
    @MainActor private func reviewLink(
        after failure: Error, session: WindowSession, store: LibraryStore, permit: SessionPermit
    ) async throws -> LinkRecovery? {
        let document: UUID
        let restoring: Bool
        let notice: SavedChangeNotice
        let recheckTarget: Bool
        let connectionFailure: PublisherProblem?
        switch failure {
        case ReadingError.stale, ReadingError.restricted, ReadingError.invalidPosition,
            StorageFailure.notFound, StorageFailure.corrupt:
            connectionFailure = nil
        case is TransportFailure, is LinkFailure, is PDFReadError, StorageFailure.downloadLimit,
            StorageFailure.outOfSpace:
            switch self {
            case .linked(_, _, .restore): return nil
            case .savedRevision(let offer, _) where offer.reuse != .connectionRequired: return nil
            case .linked, .online(_, .some), .savedRevision: connectionFailure = PublisherProblem(failure)
            default: return nil
            }
        default: return nil
        }
        let stale = (failure as? ReadingError) == .stale
        let restricted = (failure as? ReadingError) == .restricted
        switch self {
        case .linked(let id, let restore, let access):
            document = id
            restoring = restore
            notice = .available
            switch access {
            case .selected: recheckTarget = false
            case .restore: recheckTarget = stale
            case .reconnect:
                // A no-store response can withdraw the requested revision
                // while a peer makes a different Library default readable.
                recheckTarget = stale || restricted
            }
        case .publisher(let link):
            guard stale || restricted,
                let saved = try await link.savedDocument(in: store, for: session)
            else { return nil }
            document = saved
            restoring = false
            notice = .available
            recheckTarget = false
        case .online(let update, .some(let restore)):
            document = update.document
            restoring = restore
            notice = .superseded
            recheckTarget = stale
        case .savedRevision(let previous, _):
            document = previous.document
            restoring = previous.restoring
            notice = .superseded
            recheckTarget = stale || restricted
        default: return nil
        }
        try Task.checkCancellation()
        try session.validate(permit)
        // A peer or publisher can restore access while this window is deciding.
        // Retry the saved target, never the obsolete approval. A restored
        // window may still need a different revision than the Library default.
        var reconnect: LinkRecovery?
        if recheckTarget {
            let item = try await store.item(document, permit: permit, restoring: restoring ? session.id : nil)
            switch item.reuse {
            case .offline, .offlineUntil:
                return LinkRecovery(
                    problem: .savedAccessChanged, retry: .linked(document, restoring: restoring),
                    host: item.host)
            case .connectionRequired:
                reconnect = LinkRecovery(
                    problem: .publisher(.restricted),
                    retry: .linked(document, restoring: restoring, access: .reconnect), host: item.host)
            case .onlineOnly: break
            }
        }
        let review = try await session.reviewSavedUpdate(
            document, in: store, restoring: restoring, includingPrevious: true)
        // Preserve the publisher error when there is no offline alternative.
        if connectionFailure != nil, review?.isPreviousVersion != true, review?.previousVersion == nil {
            if review != nil { session.cancelOpen() }
            return nil
        }
        guard let offer = review else {
            guard let online = try await session.reviewOnlineUpdate(document, in: store) else {
                return reconnect
            }
            return LinkRecovery(
                problem: .publisher(.restricted), retry: .linked(document, restoring: restoring),
                host: online.host, online: online)
        }
        let host = try await store.publisherHost(document, permit: permit)
        if offer.isPreviousVersion {
            let online = try await session.reviewOnlineUpdate(document, in: store)
            return LinkRecovery(
                problem: .publisher(connectionFailure ?? .restricted),
                retry: .linked(document, restoring: restoring, access: .reconnect),
                host: host, offer: offer, online: online, notice: .available)
        }
        return LinkRecovery(
            problem: .publisher(connectionFailure ?? .changed),
            retry: .linked(document, restoring: restoring),
            host: host, offer: offer, notice: connectionFailure == nil ? notice : .available)
    }
}
