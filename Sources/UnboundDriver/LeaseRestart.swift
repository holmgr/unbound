import Darwin
import Foundation
import UnboundCore
import UnboundFixtures

/// One live window, a competing process that also opens the revision, and a
/// fresh process after both a forced exit and a normal close. No transport.
@MainActor
enum LeaseRestart {
    private static let instant = Date(timeIntervalSince1970: 1_700_000_000)
    private static let position = SourcePosition(page: 1, offset: 334)

    private static func library(_ root: URL) -> LibraryStore {
        LibraryStore(root: root, scope: .ordinary, now: { [instant] in instant })
    }

    static func run(_ profile: URL, session: WindowSession) async throws {
        let grant = try session.permit()
        let root = profile.appending(component: Operation.recoverLease.rawValue)
        let store = library(root)
        let reader = WindowSession(scope: .ordinary)
        defer { reader.close() }
        let access = try reader.permit()
        let link = try PublisherURL("https://manuals.example.com/current")
        let response = Representation(
            effective: link, headers: ["Cache-Control": "public"], requested: instant, received: instant)
        let transfer = try await store.startLink(link, response: response, permit: access)
        try await store.append(ReferenceManual.pdf(.original), to: transfer.ticket)
        let item = try await store.finishLink(transfer).item
        _ = try await store.pin(item.id, enabled: true, permit: access)
        try await reader.openSaved(item.id, from: store)
        try await reader.showPage(position.page, at: position)
        try await store.save(reader.captureProgress(.focusedNavigation))
        try await ColdRestart.launch(.recoverLease, .write, profile)
        try session.validate(grant)
        guard try reader.perform(.inspect).anchor == position,
            try await store.item(item.id, permit: access).isPinned,
            try await store.downloadUsage(permit: access).count == 1
        else { throw InputError.profileFailure }
        reader.close()
        try await ColdRestart.launch(.recoverLease, .inspect, profile)
        try session.validate(grant)
        guard try await store.linkedItems(permit: grant).isEmpty,
            try await store.downloadUsage(permit: grant).bytes == 0
        else { throw InputError.profileFailure }
        try FileManager.default.removeItem(at: root)
    }

    static func worker(_ phase: ColdRestart.Phase, profile: URL) async throws {
        let store = library(profile.appending(component: Operation.recoverLease.rawValue))
        let session = WindowSession(scope: .ordinary)
        defer { session.close() }
        let permit = try session.permit()
        _ = try await store.recover(permit: permit)
        let items = try await store.linkedItems(permit: permit)
        guard items.count == 1, let entry = items.first, entry.pinRequested, entry.hasDownloads else {
            throw InputError.profileFailure
        }
        if phase == .write {
            for action in [LinkRemoval.Action.download, .link] {
                let removal = try await session.reviewRemoval(action, of: entry, in: store)
                do {
                    try await session.confirmRemoval(removal)
                    throw InputError.profileFailure
                } catch LinkRemovalFailure.inUse {}
            }
            let reading = try await session.openSaved(entry.id, from: store)
            guard reading.anchor == position,
                try session.originalBytes(for: reading.revision) == ReferenceManual.pdf(.original)
            else { throw InputError.profileFailure }
            kill(getpid(), SIGKILL)
            throw InputError.profileFailure
        }
        try await session.confirmRemoval(session.reviewRemoval(.download, of: entry, in: store))
        guard let detached = try await store.linkedItems(permit: permit).first,
            detached.id == entry.id, !detached.pinRequested, !detached.hasDownloads,
            detached.updates == .manualOnly, try await store.downloadUsage(permit: permit).bytes == 0
        else { throw InputError.profileFailure }
        try await session.confirmRemoval(session.reviewRemoval(.link, of: detached, in: store))
        guard try await store.recover(permit: permit).orphans == 0 else { throw InputError.profileFailure }
    }
}
