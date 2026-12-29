import Foundation
import UnboundCore
import UnboundFixtures

/// The writer alone has a controlled publisher. The inspector and parent
/// reopen the catalog after expiry without creating any transport.
@MainActor
enum OfflineVersionRestart {
    private static let instant = Date(timeIntervalSince1970: 1_700_000_000)
    private enum Pending: String, CaseIterable {
        case online = "no-store"
        case validation = "no-cache"
    }

    private static func windowID(in profile: URL) throws -> UUID {
        guard let id = UUID(uuidString: String(profile.lastPathComponent.dropFirst("unbound-".count)))
        else { throw InputError.profileFailure }
        return id
    }

    static func worker(_ phase: ColdRestart.Phase, profile: URL) async throws {
        let online = WindowSession(scope: .ordinary)
        let deferred = WindowSession(scope: .ordinary, id: try windowID(in: profile))
        defer {
            online.close()
            deferred.close()
        }
        let root = profile.appending(component: Operation.recoverOfflineVersion.rawValue)
        for policy in Pending.allCases {
            let session = policy == .online ? online : deferred
            try await exercise(
                phase, policy: policy, root: root.appending(component: policy.rawValue), session: session)
        }
        if phase == .write { stopFixtureProcess() }
    }

    private static func exercise(
        _ phase: ColdRestart.Phase, policy: Pending, root: URL, session: WindowSession
    ) async throws {
        let time = instant.addingTimeInterval(phase == .write ? 0 : 60)
        let store = LibraryStore(root: root, scope: .ordinary, now: { time })
        let permit = try session.permit()
        switch phase {
        case .write:
            let publisher = try await LocalPublisher.start([
                .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
                .init(
                    200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                    body: ReferenceManual.pdf(.inserted)),
                .init(
                    200, headers: ["Cache-Control": policy.rawValue, "ETag": "\"c\""],
                    body: ReferenceManual.pdf(.deleted)),
            ])
            defer { publisher.stop() }
            let client = LinkedLibrary(store: store, route: publisher.route)
            let url = try PublisherURL("https://manuals.example.com/current")
            let first = try await session.openLink(url, using: client).reading
            let id = first.document
            _ = try await client.check(id, permit: permit)
            guard let update = try await session.revisionChoices(in: store).first,
                update.action == .viewUpdate,
                try await session.activate(update, in: store, resolution: .beginning)
                    == .displayed(update.id)
            else { throw InputError.profileFailure }
            let result = try await client.check(id, permit: permit)
            if policy == .validation {
                guard let pending = try await session.revisionChoices(in: store).first,
                    result == .candidate(pending.id), pending.reuse == .connectionRequired
                else { throw InputError.profileFailure }
                try await session.later(pending, in: store)
            } else if result != .onlineOnly {
                throw InputError.profileFailure
            }
            guard publisher.requests.count == 3 else { throw InputError.profileFailure }
        case .inspect:
            _ = try await store.recover(permit: permit)
            guard let id = try await store.documentIDs(permit: permit).first else {
                throw InputError.profileFailure
            }
            do {
                try await session.openSaved(id, from: store)
                throw InputError.profileFailure
            } catch ReadingError.restricted {}
            let before = try await store.item(id, permit: permit)
            guard
                let review = try await session.reviewSavedUpdate(
                    id, in: store, restoring: policy == .validation, includingPrevious: true)
            else { throw InputError.profileFailure }
            let offer: SavedUpdate
            if policy == .validation {
                guard review.id == before.publisher, review.isDeferred, review.reuse == .connectionRequired,
                    let previous = review.previousVersion
                else { throw InputError.profileFailure }
                offer = previous
            } else {
                offer = review
            }
            guard before.reuse == .connectionRequired, before.revision != offer.id,
                offer.isPreviousVersion, offer.reuse == .offline,
                try await store.item(id, permit: permit).revision == before.revision,
                try await session.acceptSavedUpdate(offer, resolution: .beginning) == .displayed(offer.id),
                try await store.item(id, permit: permit).publisher == before.publisher
            else { throw InputError.profileFailure }
        }
    }

    static func verifyDefault(_ root: URL, session: WindowSession) async throws {
        let time = instant.addingTimeInterval(60)
        let permit = try session.permit()
        for policy in Pending.allCases {
            let store = LibraryStore(
                root: root.appending(component: policy.rawValue), scope: .ordinary, now: { time })
            guard let id = try await store.documentIDs(permit: permit).first else {
                throw InputError.profileFailure
            }
            let status = try await store.item(id, permit: permit)
            guard status.hasOnlineUpdate == (policy == .online),
                status.publisher != status.revision, status.reuse == .offline,
                try await session.openSaved(id, from: store).revision == status.revision,
                try session.originalBytes(for: status.revision) == ReferenceManual.pdf(.original)
            else { throw InputError.profileFailure }
            if policy == .validation {
                let sameWindow = WindowSession(
                    scope: .ordinary, id: try windowID(in: root.deletingLastPathComponent()))
                defer { sameWindow.close() }
                guard let update = try await session.revisionChoices(in: store).first,
                    update.action == .viewUpdate, update.id == status.publisher,
                    update.reuse == .connectionRequired, !update.isDeferred,
                    try await sameWindow.openSaved(id, from: store, restoring: true).revision
                        == status.revision,
                    let pending = try await sameWindow.revisionChoices(in: store).first,
                    pending.id == update.id, pending.isDeferred
                else { throw InputError.profileFailure }
            }
        }
    }
}
