import Darwin
import Foundation
import UnboundCore
import UnboundFixtures

/// Terminate the real writer in the two intervals that straddle removal of the immutable body.
@MainActor
enum PolicyRestart {
    static func worker(_ operation: Operation, phase: ColdRestart.Phase, profile: URL) async throws {
        let root = profile.appending(component: operation.rawValue)
        let beforeUnlink = operation == .recoverWithdrawal
        let point: StorageCheckpoint = beforeUnlink ? .recordedOnlinePolicy : .removedRevokedBody
        let store = LibraryStore(
            root: root, scope: .ordinary, now: { Date(timeIntervalSince1970: 1_700_000_000) },
            checkpoint: { if $0 == point { kill(getpid(), SIGKILL) } })
        let session = WindowSession(scope: .ordinary)
        defer { session.close() }
        let grant = try session.permit()
        switch phase {
        case .write:
            let pdf = ReferenceManual.pdf(.original)
            let server = try await LocalPublisher.start([
                .init(200, headers: ["ETag": "\"a\""], body: pdf),
                .init(
                    beforeUnlink ? 304 : 200, headers: ["Cache-Control": "no-store"],
                    body: beforeUnlink ? Data() : pdf),
            ])
            defer { server.stop() }
            let client = LinkedLibrary(store: store, route: server.route)
            let link = try PublisherURL("https://manuals.example.com/current")
            guard let item = try await session.openLink(link, using: client).item
            else { throw InputError.profileFailure }
            _ = try await store.pin(item.id, enabled: true, permit: grant)
            try await session.showPage(1, at: SourcePosition(page: 1, offset: 334))
            try await store.save(session.captureProgress(.focusedNavigation))
            guard try containsQuote(root, includeBody: false) else { throw InputError.profileFailure }
            _ = try await client.check(item.id, permit: grant)
            throw InputError.profileFailure
        case .inspect:
            let report = try await store.recover(permit: grant)
            let ids = try await store.documentIDs(permit: grant)
            guard report.orphans == (beforeUnlink ? 1 : 0), report.stages == 0,
                report.missing == 0, report.interrupted == 0, ids.count == 1, let id = ids.first
            else { throw InputError.profileFailure }
            let item = try await store.item(id, permit: grant)
            guard item.reuse == .onlineOnly, item.byteCount == 0, item.title == nil, !item.isPinned,
                try !containsQuote(root, includeBody: true)
            else { throw InputError.profileFailure }
            do {
                try await session.openSaved(id, from: store)
                throw InputError.profileFailure
            } catch ReadingError.restricted {}
        }
    }

    private static func containsQuote(_ root: URL, includeBody: Bool) throws -> Bool {
        let directory = root.appending(component: "Ordinary.noindex")
        let manager = FileManager.default
        for file in try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            guard try manager.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType == .typeRegular
            else { throw InputError.profileFailure }
            if file.pathExtension == "body" {
                if includeBody { throw InputError.profileFailure }
                continue
            }
            if try Data(contentsOf: file).range(of: Data("Compare the two readings".utf8)) != nil {
                return true
            }
        }
        return false
    }
}
