import Foundation
import UnboundCore
import UnboundFixtures
import os

struct LinkState {
    enum Edition: String, CaseIterable, Codable { case original, inserted, temporary }
    enum Update: String, CaseIterable, Codable { case none, available, deferred, online, onlineDeferred }
    enum Check: String, CaseIterable, Codable {
        case verified, checking, offline, interrupted, downloadLimit, failed
    }
    let edition: Edition
    let update: Update
    let check: Check
    let hasBookmark: Bool?
    let pinned: Bool
    let automaticUpdates: Bool
    let checkDue: Bool
    let offline: Bool
    let downloads: Int?
    let atLimit: Bool?
}

private struct Outage: PublisherRoute {
    func socket(for source: PublisherURL, automatic: Bool, permit: SessionPermit) async throws
        -> PublisherSocket
    {
        throw TransportFailure.offline
    }
    func checkPeer(_ address: String?) throws { throw TransportFailure.offline }
}

@MainActor
final class LinkedScenario {
    private let root: URL
    private let session: WindowSession
    private let date = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_700_000_000))
    private var document: UUID?
    private var store: LibraryStore

    init(profile: URL, session: WindowSession) {
        root = profile.appending(component: "Links")
        self.session = session
        store = LibraryStore(root: root, scope: session.scope, now: { [date] in date.withLock { $0 } })
    }

    func advance(_ milliseconds: Int) {
        date.withLock { $0.addTimeInterval(TimeInterval(milliseconds) / 1000) }
    }

    func observe() async throws -> LinkState? {
        guard let document, let reading = try? session.perform(.inspect) else { return nil }
        if reading.origin == .onlineOnly {
            return LinkState(
                edition: .temporary, update: .none, check: .verified, hasBookmark: nil, pinned: false,
                automaticUpdates: false,
                checkDue: false, offline: false, downloads: nil, atLimit: nil)
        }
        guard reading.document == document else { return nil }
        let grant = try session.permit()
        let item = try await store.item(document, permit: grant)
        let offer = try await session.revisionChoices(in: store).first { $0.action == .viewUpdate }
        let online =
            item.hasOnlineUpdate
            ? try await session.reviewOnlineUpdate(document, in: store) : nil
        let usage = try await store.downloadUsage(permit: grant)
        guard let total = usage.bytes, let limit = usage.limit, let count = usage.count else {
            throw ReadingError.stale
        }
        let due = try await store.dueDocuments(permit: grant).contains(document)
        try session.validate(grant)
        let check: LinkState.Check
        switch item.lastFailure {
        case nil: check = item.isCheckingPublisher ? .checking : .verified
        case .offline: check = .offline
        case .interrupted: check = .interrupted
        case .downloadLimit: check = .downloadLimit
        default: check = .failed
        }
        let update: LinkState.Update =
            if let online { online.isDeferred ? .onlineDeferred : .online } else {
                offer.map { $0.isDeferred ? .deferred : .available } ?? .none
            }
        return LinkState(
            edition: reading.summary.pageCount == 4 ? .original : .inserted,
            update: update, check: check, hasBookmark: try await !session.bookmarks(in: store).isEmpty,
            pinned: item.isPinned, automaticUpdates: item.updates == .automatic,
            checkDue: due, offline: item.reuse == .offline, downloads: count, atLimit: total >= limit.bytes)
    }

    func apply(_ operation: Operation) async throws {
        let permit = try session.permit()
        if operation == .linkManual {
            let server = try await LocalPublisher.start([
                .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original))
            ])
            defer { server.stop() }
            let client = LinkedLibrary(store: store, route: server.route)
            let draft = try LinkDraft(in: session, text: "https://manuals.example.com/current")
            let opened = try await session.openApproved(draft.submit(), using: client)
            guard opened.origin == .linked, server.requests.count == (document == nil ? 1 : 0),
                document == nil || document == opened.document
            else { throw InputError.profileFailure }
            document = opened.document
            return
        }
        guard let document else { throw ReadingError.empty }
        if operation == .reopenLink {
            store = LibraryStore(root: root, scope: session.scope, now: { [date] in date.withLock { $0 } })
            try await session.openSaved(document, from: store, restoring: true)
            return
        }
        let reading = try session.perform(.inspect)
        guard reading.document == document || reading.origin == .onlineOnly else { throw ReadingError.stale }
        if operation == .saveProgress {
            try await store.save(session.captureProgress(.focusedNavigation))
            return
        }
        if operation == .pin {
            let item = try await session.linkedItem(in: store)
            _ = try await store.pin(item.id, enabled: true, permit: permit, expecting: item)
            return
        }
        guard reading.document == document else { throw ReadingError.restricted }
        switch operation {
        case .addBookmark:
            try await session.addBookmark(in: store)
        case .visitBookmark, .removeBookmark:
            guard let mark = try await session.bookmarks(in: store).first else { throw ReadingError.empty }
            if operation == .removeBookmark {
                try await session.removeBookmark(mark, in: store)
            } else {
                guard try await session.visit(mark, in: store) == .displayed else {
                    throw ReadingError.invalidPosition
                }
            }
        case .limitToUsage, .standardLimit:
            let usage = try await store.downloadUsage(permit: permit)
            guard let total = usage.bytes, let exact = DownloadLimit(bytes: total) else {
                throw ReadingError.empty
            }
            try await session.setDownloadLimit(
                operation == .limitToUsage ? exact : .standard, reviewing: usage)
        case .manualUpdates, .automaticUpdates:
            try await store.setUpdates(
                operation == .manualUpdates ? .manualOnly : .automatic, for: document, permit: permit)
        case .runSchedule:
            let server = try await LocalPublisher.start([
                .init(
                    200, headers: ["ETag": "\"b\"", "Cache-Control": "max-age=3600"],
                    body: ReferenceManual.pdf(.inserted))
            ])
            defer { server.stop() }
            let client = LinkedLibrary(store: store, route: server.route)
            let result = try await client.checkIfDue(document, on: .scheduled, permit: permit)
            let requests = server.requests
            guard requests.count == (result == nil ? 0 : 1),
                requests.allSatisfy({ $0.fields["if-none-match"] != nil })
            else { throw InputError.profileFailure }
        case .checkOutage:
            let client = LinkedLibrary(store: store, route: Outage())
            do {
                _ = try await client.check(document, permit: permit)
                throw InputError.profileFailure
            } catch TransportFailure.offline {}
        case .check304, .checkUpdate, .checkOnline, .cancelCheck, .checkOverLimit:
            try await check(operation, document: document, permit: permit)
        case .openOnline:
            try await openOnline(document)
        case .later, .viewUpdate, .rollback:
            if operation == .later, try await store.item(document, permit: permit).hasOnlineUpdate,
                let offer = try await session.reviewOnlineUpdate(document, in: store)
            {
                try await session.later(offer)
                return
            }
            let action: RevisionChoice.Action = operation == .rollback ? .rollback : .viewUpdate
            guard
                let choice = try await session.revisionChoices(in: store).first(where: { $0.action == action }
                )
            else { throw ReadingError.empty }
            if operation == .later {
                try await session.later(choice, in: store)
            } else {
                guard try await session.activate(choice, in: store) == .displayed(choice.id) else {
                    throw ReadingError.invalidPosition
                }
            }
        default: throw InputError.unknownCommand
        }
    }

    private func openOnline(_ document: UUID) async throws {
        guard let offer = try await session.reviewOnlineUpdate(document, in: store) else {
            throw ReadingError.empty
        }
        let marker = UUID()
        let fresh = ReferenceManual.pdf(.deleted, sentinel: marker)
        let server = try await LocalPublisher.start([
            .init(200, headers: ["Cache-Control": "no-store"], body: fresh)
        ])
        defer { server.stop() }
        let client = LinkedLibrary(store: store, route: server.route)
        let reading = try await session.openOnline(offer, using: client)
        guard reading.origin == .onlineOnly, reading.document != document,
            server.requests.count == 1, server.requests.first?.fields["if-none-match"] == nil,
            try session.originalBytes(for: reading.revision) == fresh,
            try !MarkerCheck(marker).detectsFiles(in: root)
        else { throw InputError.profileFailure }
    }

    private func check(_ operation: Operation, document: UUID, permit: SessionPermit) async throws {
        date.withLock { $0.addTimeInterval(3600) }
        let reply: LocalPublisher.Reply
        switch operation {
        case .check304: reply = .init(304)
        case .checkUpdate, .checkOverLimit:
            reply = .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted))
        case .checkOnline:
            reply = .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.inserted))
        case .cancelCheck: reply = .init(200, body: Data([1]), hold: true)
        default: throw InputError.unknownCommand
        }
        let server = try await LocalPublisher.start([reply])
        defer { server.stop() }
        let client = LinkedLibrary(store: store, route: server.route)
        if operation == .cancelCheck {
            let transfer = Task { try await client.check(document, permit: permit) }
            defer { transfer.cancel() }
            try await server.waitForRequest(1)
            guard try await observe()?.check == .checking else { throw InputError.profileFailure }
            transfer.cancel()
            do {
                _ = try await transfer.value
                throw InputError.profileFailure
            } catch is CancellationError {}
        } else if operation == .checkOverLimit {
            do {
                _ = try await client.check(document, permit: permit)
                throw InputError.profileFailure
            } catch StorageFailure.downloadLimit {}
        } else {
            _ = try await client.check(document, permit: permit)
        }
        guard server.requests.count == 1, server.requests.first?.fields["if-none-match"] != nil else {
            throw InputError.profileFailure
        }
    }
}
