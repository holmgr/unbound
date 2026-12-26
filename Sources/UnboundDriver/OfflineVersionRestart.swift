import Foundation
import UnboundCore
import UnboundFixtures

/// The writer alone has a controlled publisher. The inspector and parent
/// reopen the catalog after expiry without creating any transport.
@MainActor
enum OfflineVersionRestart {
    private static let instant = Date(timeIntervalSince1970: 1_700_000_000)

    static func worker(_ phase: ColdRestart.Phase, profile: URL) async throws {
        let session = WindowSession(scope: .ordinary)
        defer { session.close() }
        let root = profile.appending(component: Operation.recoverOfflineVersion.rawValue)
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
                .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.deleted)),
            ])
            let client = LinkedLibrary(store: store, route: publisher.route)
            let url = try PublisherURL("https://manuals.example.com/current")
            let first = try await session.openLink(url, using: client).reading
            let id = first.document
            _ = try await client.check(id, permit: permit)
            guard let update = try await session.revisionChoices(in: store).first,
                update.action == .viewUpdate,
                try await session.activate(update, in: store, resolution: .beginning)
                    == .displayed(update.id),
                try await client.check(id, permit: permit) == .onlineOnly,
                publisher.requests.count == 3
            else { throw InputError.profileFailure }
            publisher.stop()
            stopFixtureProcess()
        case .inspect:
            _ = try await store.recover(permit: permit)
            guard let id = try await store.documentIDs(permit: permit).first else {
                throw InputError.profileFailure
            }
            do {
                try await session.openSaved(id, from: store)
                throw InputError.profileFailure
            } catch ReadingError.restricted {}
            guard let offer = try await session.reviewSavedUpdate(id, in: store, includingPrevious: true),
                offer.isPreviousVersion, offer.reuse == .offline,
                try await store.item(id, permit: permit).revision != offer.id,
                try await session.acceptSavedUpdate(offer, resolution: .beginning) == .displayed(offer.id)
            else { throw InputError.profileFailure }
        }
    }

    static func verifyDefault(_ root: URL, session: WindowSession) async throws {
        let time = instant.addingTimeInterval(60)
        let store = LibraryStore(root: root, scope: .ordinary, now: { time })
        let permit = try session.permit()
        guard let id = try await store.documentIDs(permit: permit).first else {
            throw InputError.profileFailure
        }
        let status = try await store.item(id, permit: permit)
        guard status.hasOnlineUpdate, status.publisher != status.revision, status.reuse == .offline,
            try await session.openSaved(id, from: store).revision == status.revision,
            try session.originalBytes(for: status.revision) == ReferenceManual.pdf(.original)
        else { throw InputError.profileFailure }
    }
}
