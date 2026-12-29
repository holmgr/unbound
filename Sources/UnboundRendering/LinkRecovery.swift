import Foundation
import UnboundCore

struct LinkRecovery {
    let problem: ReaderProblem
    let retry: ReaderRequest
    var host: String?
    var offer: SavedUpdate?
    var online: OnlineUpdate?
    var notice: SavedChangeNotice?
    var failedReconnect: FailedReconnect?

    // A settings change renews the controls. Keep the failed attempt's
    // feedback without retaining a grant or an old approval.
    struct FailedReconnect {
        let problem: PublisherProblem
        let revision: UUID
        let reuse: Reuse
        let generation: UUID
        let previous: UUID
        let update: UUID?
        let online: Bool
        let attempt: Date
        let failure: CheckFailure

        func matches(_ item: LibraryItem) -> Bool {
            item.revision == revision && item.reuse == reuse
                && item.lastAttempt == attempt && item.lastFailure == failure
        }
    }
}

extension ReaderRequest {
    @MainActor
    func linkRecovery(
        _ failure: Error, session: WindowSession, store: LibraryStore?, permit: SessionPermit,
        openingHost: String?, failedReconnect: LinkRecovery.FailedReconnect?
    ) async -> LinkRecovery? {
        if let store {
            do {
                if let review = try await reviewLink(
                    after: failure, session: session, store: store, permit: permit,
                    failedReconnect: failedReconnect)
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
        case .linked(let target, let explicit):
            guard let store else { return nil }
            if explicit != .restore {
                return LinkRecovery(
                    problem: .publisher(PublisherProblem(failure)), retry: self, host: openingHost)
            }
            // Only a deliberate retry can reconnect a restored window.
            let item = try? await store.item(
                target.document, permit: permit, restoring: target.restoring ? session.id : nil)
            if let item, item.reuse == .connectionRequired {
                return LinkRecovery(
                    problem: .publisher(.restricted),
                    retry: .linked(target, access: .reconnect), host: item.host)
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
            if let store, let saved = try? await link.savedDocument(in: store, for: session) {
                let target = SavedTarget(saved.id, restoring: false, generation: saved.generation)
                return LinkRecovery(
                    problem: problem, retry: .linked(target, access: .reconnect),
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
        after failure: Error, session: WindowSession, store: LibraryStore, permit: SessionPermit,
        failedReconnect: LinkRecovery.FailedReconnect?
    ) async throws -> LinkRecovery? {
        var target: SavedTarget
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
            case .linked(_, .restore): return nil
            case .savedRevision(let offer, _) where offer.reuse != .connectionRequired: return nil
            case .linked, .online(_, .some), .savedRevision: connectionFailure = PublisherProblem(failure)
            default: return nil
            }
        default: return nil
        }
        let stale = (failure as? ReadingError) == .stale
        let restricted = (failure as? ReadingError) == .restricted
        switch self {
        case .linked(let saved, let access):
            target = saved
            notice = .available
            switch access {
            case .selected, .restore: recheckTarget = stale
            case .reconnect:
                // A no-store response can withdraw the requested revision
                // while a peer makes a different Library default readable.
                recheckTarget = stale || restricted
            }
        case .publisher(let link):
            guard stale || restricted,
                let saved = try await link.savedDocument(in: store, for: session)
            else { return nil }
            target = SavedTarget(saved.id, restoring: false, generation: saved.generation)
            notice = .available
            recheckTarget = false
        case .online(let update, .some(let restore)):
            target = SavedTarget(update.document, restoring: restore, generation: update.downloadGeneration)
            notice = .superseded
            recheckTarget = stale
        case .savedRevision(let previous, _):
            target = SavedTarget(previous)
            notice = .superseded
            recheckTarget = stale || restricted
        default: return nil
        }
        try Task.checkCancellation()
        try session.validate(permit)
        let document = target.document
        let restoring = target.restoring
        let window = restoring ? session.id : nil
        // A peer or publisher can restore access while this window is deciding.
        // Retry the saved target, never the obsolete approval. A restored
        // window may still need a different revision than the Library default.
        var reconnect: LinkRecovery?
        var feedback: LinkRecovery.FailedReconnect?
        if recheckTarget {
            let item = try await store.item(document, permit: permit, restoring: window)
            target.revision = item.revision
            if let failedReconnect, failedReconnect.matches(item) { feedback = failedReconnect }
            switch item.reuse {
            case .offline, .offlineUntil:
                return LinkRecovery(
                    problem: .savedAccessChanged, retry: .linked(target),
                    host: item.host)
            case .connectionRequired:
                reconnect = LinkRecovery(
                    problem: .publisher(.restricted),
                    retry: .linked(target, access: .reconnect), host: item.host)
            case .onlineOnly: break
            }
        }
        let review = try await session.reviewSavedUpdate(
            document, in: store, restoring: restoring, includingPrevious: true)
        let previous = review?.isPreviousVersion == true ? review?.id : review?.previousVersion?.id
        // Preserve the publisher error when there is no offline alternative.
        if connectionFailure != nil, previous == nil {
            if review != nil { session.cancelOpen() }
            return nil
        }
        guard let offer = review else {
            guard let online = try await session.reviewOnlineUpdate(document, in: store) else {
                return reconnect
            }
            return LinkRecovery(
                problem: .publisher(.restricted), retry: .linked(target),
                host: online.host, online: online)
        }
        let host = try await store.publisherTarget(document, permit: permit).host
        target.revision = offer.displayedRevision
        // An offline copy can be offered alone or alongside a restricted update.
        // Retain feedback only while both choices still describe the same request.
        let online = offer.isPreviousVersion ? try await session.reviewOnlineUpdate(document, in: store) : nil
        let update = offer.isPreviousVersion ? nil : offer.id
        if let connectionFailure, let previous,
            let item = try? await store.item(document, permit: permit, restoring: window),
            item.revision == offer.displayedRevision, let failure = item.lastFailure
        {
            feedback = LinkRecovery.FailedReconnect(
                problem: connectionFailure, revision: item.revision, reuse: item.reuse,
                generation: offer.downloadGeneration, previous: previous, update: update,
                online: online != nil, attempt: item.lastAttempt, failure: failure)
        } else if feedback?.revision != offer.displayedRevision
            || feedback?.generation != offer.downloadGeneration
            || feedback?.previous != previous || feedback?.update != update
            || feedback?.online != (online != nil)
        {
            feedback = nil
        }
        let problem = connectionFailure ?? feedback?.problem
        if offer.isPreviousVersion {
            return LinkRecovery(
                problem: .publisher(problem ?? .restricted),
                retry: .linked(target, access: .reconnect),
                host: host, offer: offer, online: online, notice: .available, failedReconnect: feedback)
        }
        return LinkRecovery(
            problem: .publisher(problem ?? .changed),
            retry: .linked(target),
            host: host, offer: offer, notice: problem == nil ? notice : .available, failedReconnect: feedback)
    }
}
