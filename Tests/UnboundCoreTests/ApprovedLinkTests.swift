import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [LinkRemoval.Action.link, .download])
@MainActor
func removingALinkBeforeLookupWithdrawsOnlyTheOutstandingApproval(
    scope: Protection, action: LinkRemoval.Action
) async throws {
    let space = try ScratchSpace()
    let otherSpace = try ScratchSpace()
    defer {
        try? space.remove()
        try? otherSpace.remove()
    }
    let owner = StorageOwner()
    let reader = WindowSession(scope: scope, authenticator: owner)
    let manager = WindowSession(scope: scope, authenticator: owner)
    defer {
        reader.close()
        manager.close()
    }
    if scope == .protected {
        try await reader.unlock()
        try await manager.unlock()
    }
    let store = LibraryStore(root: space.root, scope: scope)
    let source = "https://manuals.example.com/current?id=" + UUID().uuidString
    let seed = WindowSession(scope: scope, authenticator: owner)
    if scope == .protected { try await seed.unlock() }
    let setup = try await LocalPublisher.start([.manual(.original, etag: "\"a\"")])
    defer { setup.stop() }
    let first = try await seed.openApproved(
        LinkDraft(in: seed, text: source).submit(), using: LinkedLibrary(store: store, route: setup.route))
    seed.close()
    try #require(setup.requests.count == 1)
    let old = try LinkDraft(in: reader, text: source + "#page4").submit()
    let distinct = try LinkDraft(in: reader, text: source + "&other=1").submit()
    let peer = LibraryStore(root: space.root.resolvingSymlinksInPath(), scope: scope)
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"b\""), .manual(.inserted, etag: "\"c\""),
        .manual(.original, etag: "\"d\""),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: peer, route: server.route)
    let entry = try #require(try await store.linkedItems(permit: manager.permit()).first)
    try await manager.confirmRemoval(manager.reviewRemoval(action, of: entry, in: store))
    await #expect(throws: ReadingError.stale) { try await reader.openApproved(old, using: client) }
    #expect(server.activity.routed == 0 && server.requests.isEmpty)
    #expect(throws: ReadingError.empty) { _ = try reader.perform(.read) }

    // New intent for that same address remains valid. Re-registration
    // must not revive the approval from before the removal.
    let fresh = try LinkDraft(in: reader, text: source).submit()
    let reopened = try await reader.openApproved(fresh, using: client)
    #expect((reopened.document == first.document) == (action == .download))
    await #expect(throws: ReadingError.stale) { try await reader.openApproved(old, using: client) }
    #expect(server.activity.routed == 1 && server.requests.count == 1)
    let different = try await reader.openApproved(distinct, using: client)
    #expect(different.document != reopened.document)
    let independent = LibraryStore(root: otherSpace.root, scope: scope)
    let other = try await reader.openApproved(
        old, using: LinkedLibrary(store: independent, route: server.route))
    #expect(other.document != reopened.document)
    #expect(server.activity.routed == 3 && server.requests.count == 3)
}

@Test(.libraryFixture) @MainActor
func approvedAddressResumesTheExactSourceOfflineWithItsExistingConsentAndPosition() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""),
        .manual(.inserted, etag: "\"b\""),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let window = WindowSession(scope: .ordinary)
    defer { window.close() }
    let source = "https://manuals.example.com/current?q=1"
    let entry = try LinkDraft(in: window, text: source)
    try entry.choose(.manualOnly)
    #expect(server.requests.isEmpty && space.files.isEmpty)
    let original = try await window.openApproved(entry.submit(), using: client)
    let page = try await window.showPage(2)
    try await store.save(window.captureProgress(.focusedNavigation))
    let peer = WindowSession(scope: .ordinary)
    defer { peer.close() }
    let repeated = try LinkDraft(in: peer, text: source + "#p4")
    let resumed = try await peer.openApproved(repeated.submit(), using: client)
    #expect(resumed.document == original.document && resumed.revision == original.revision)
    #expect(resumed.anchor == page.anchor && server.requests.count == 1)
    #expect(try await store.item(original.document, permit: peer.permit()).updates == .manualOnly)
    let distinct = try LinkDraft(in: peer, text: "https://manuals.example.com/current?q=2")
    let second = try await peer.openApproved(distinct.submit(), using: client)
    #expect(second.document != original.document && second.summary.pageCount == 5)
    #expect(server.requests.count == 2)
    #expect(try window.perform(.inspect).anchor == page.anchor)
}

@Test(.libraryFixture) @MainActor
func approvedNoCacheEntryValidatesEachReuseAndNoStoreNeverRegisters() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let server = try await LocalPublisher.start([
        .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.original)),
        .init(
            200, headers: ["Cache-Control": "no-cache", "ETag": "\"a\""], body: ReferenceManual.pdf(.original)
        ),
        .init(304),
        .manual(.inserted, etag: "\"b\""),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let address = "https://manuals.example.com/book"
    let request = try LinkDraft(in: reader, text: address).submit()
    var arrivals = PublisherRequests(server)
    defer { arrivals.expectAtLeast(1) }
    let transient = try await reader.openApproved(request, using: client)
    #expect(transient.origin == .onlineOnly && space.files.isEmpty)
    defer { arrivals.expectAtLeast(2) }
    let initial = try await reader.openApproved(request, using: client)
    #expect(initial.origin == .linked)
    defer { arrivals.expectAtLeast(3) }
    let second = try await reader.openApproved(request, using: client)
    #expect(second.document == initial.document && second.revision == initial.revision)
    #expect(server.requests.count == 3)
    #expect(server.requests.last?.fields["if-none-match"] == "\"a\"")
    defer { arrivals.expectAtLeast(4) }
    await #expect(throws: ReadingError.stale) { try await reader.openApproved(request, using: client) }
    #expect(try reader.perform(.inspect).revision == initial.revision)
    #expect(try await reader.revisionChoices(in: store).count == 1)
    #expect(try await store.documentIDs(permit: reader.permit()) == [initial.document])
}

@Test(.libraryFixture) @MainActor
func approvedURLIsRejectedBeforeLookupOrTransportAcrossGrants() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let server = try await LocalPublisher.start([.manual(.original)])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { owner.close() }
    try await owner.unlock()
    let request = try LinkDraft(in: owner, text: "https://manuals.example.com/book").submit()
    owner.lock()
    await #expect(throws: ReadingError.locked) { try await owner.openApproved(request, using: client) }
    try await owner.unlock()
    await #expect(throws: ReadingError.stale) { try await owner.openApproved(request, using: client) }
    #expect(server.requests.isEmpty && space.files.isEmpty)
}

private actor FirstOpenPause {
    private let gate = AsyncStream<Void>.makeStream()
    private var waiting = false
    nonisolated func resume() { gate.continuation.finish() }

    func stop() async {
        waiting = true
        for await _ in gate.stream { break }
    }

    func observe(at location: SourceLocation = #_sourceLocation) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(3))
        while !waiting {
            try Task.checkCancellation()
            guard ContinuousClock.now < end else {
                Issue.record("Approved opening did not reach the expected state", sourceLocation: location)
                throw TransportFailure.timedOut
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

private enum ConcurrentDecision: CaseIterable, Sendable {
    case noStore, noCache, forget, removeDownload, acceptUpdate
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], ConcurrentDecision.allCases) @MainActor
private func delayedFirstOpenCannotIgnoreAnotherWindowsRegistrationOrRemoval(
    scope: Protection, decision: ConcurrentDecision
) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: scope)
    let peer = LibraryStore(root: space.root, scope: scope)
    let owner = StorageOwner()
    let a = WindowSession(scope: scope, authenticator: owner)
    let b = WindowSession(scope: scope, authenticator: owner)
    let manager = WindowSession(scope: scope, authenticator: owner)
    defer {
        a.close()
        b.close()
        manager.close()
    }
    if scope == .protected {
        try await a.unlock()
        try await b.unlock()
        try await manager.unlock()
    }
    let policy = decision == .noStore ? "no-store" : (decision == .noCache ? "no-cache" : "public")
    let server = try await LocalPublisher.start([
        .manual(.original, policy: "public", etag: "\"a\""),
        .manual(decision == .acceptUpdate ? .inserted : .original, policy: policy, etag: "\"b\""),
    ])
    defer { server.stop() }
    let marker = UUID()
    let input = "https://manuals.example.com/current?q=\(marker)"
    let queued = try LinkDraft(in: b, text: input + "#page4").submit()
    let pause = FirstOpenPause()
    let delayed = Task {
        try await b.openApproved(queued, using: LinkedLibrary(store: peer, route: server.route)) { event in
            if event == .connecting { await pause.stop() }
        }
    }
    defer {
        pause.resume()
        delayed.cancel()
    }
    try await pause.observe()
    let first = try LinkDraft(in: a, text: input)
    try first.choose(.manualOnly)
    let original = try await a.openApproved(
        first.submit(), using: LinkedLibrary(store: store, route: server.route))
    #expect(server.requests.count == 1)
    let grant = try manager.permit()
    if decision == .acceptUpdate {
        // The waiting window joined A's registration. A peer can accept B
        // before the connecting callback returns without replacing the download.
        let client = LinkedLibrary(store: store, route: server.route)
        _ = try await client.check(original.document, permit: grant)
        let update = try #require(try await a.revisionChoices(in: store).first { $0.action == .viewUpdate })
        let result = try await a.activate(update, in: store, resolution: .beginning)
        try #require(result == .displayed(update.id) && update.id != original.revision)
        pause.resume()
        await #expect(throws: ReadingError.stale) { try await delayed.value }
        #expect(throws: ReadingError.empty) { try b.perform(.inspect) }
        #expect(try await peer.item(original.document, permit: grant).revision == update.id)
    } else if decision == .forget || decision == .removeDownload {
        a.close()
        let entry = try #require(try await store.linkedItems(permit: grant).first)
        let removal = try await manager.reviewRemoval(
            decision == .forget ? .link : .download, of: entry, in: store)
        try await manager.confirmRemoval(removal)
        pause.resume()
        await #expect(throws: ReadingError.stale) { try await delayed.value }
        let items = try await peer.linkedItems(permit: grant)
        #expect(items.count == (decision == .forget ? 0 : 1))
        #expect(items.allSatisfy { $0.updates == .manualOnly && !$0.hasDownloads })
        #expect(!space.files.contains { $0.pathExtension == "body" })
    } else {
        pause.resume()
        let joined = try await delayed.value
        #expect(joined.document == original.document && joined.revision == original.revision)
        let item = try await peer.item(original.document, permit: grant)
        #expect(item.updates == .manualOnly && item.reuse == .offline)
    }
    #expect(server.requests.count == (decision == .acceptUpdate ? 2 : 1))
    #expect(!space.files.contains { $0.pathExtension == "partial" })
    if scope == .protected { #expect(try !MarkerCheck(marker).detectsFiles(in: space.root)) }
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], ["public", "no-cache", "no-store"])
@MainActor
private func overlappingApprovedViewsReuseOnlyWhatTheWinnerAllows(scope: Protection, policy: String)
    async throws
{
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: scope)
    let peer = LibraryStore(root: space.root, scope: scope)
    let owner = StorageOwner()
    let a = WindowSession(scope: scope, authenticator: owner)
    let b = WindowSession(scope: scope, authenticator: owner)
    defer {
        a.close()
        b.close()
    }
    if scope == .protected {
        try await a.unlock()
        try await b.unlock()
    }
    let server = try await LocalPublisher.start([
        .manual(.original, policy: policy, etag: "\"a\""),
        policy == "no-cache" ? .init(304) : .manual(.inserted, policy: "no-store"),
    ])
    defer { server.stop() }
    let source = "https://manuals.example.com/current"
    let one = try LinkDraft(in: a, text: source).submit()
    let two = try LinkDraft(in: b, text: source).submit()
    let verifying = FirstOpenPause()
    let connecting = FirstOpenPause()
    var arrivals = PublisherRequests(server)
    defer { arrivals.expectAtLeast(1) }
    let first = Task {
        try await a.openApproved(one, using: LinkedLibrary(store: store, route: server.route)) { event in
            if event == .verifying { await verifying.stop() }
        }
    }
    defer {
        verifying.resume()
        first.cancel()
    }
    try await verifying.observe()
    defer { arrivals.expectAtLeast(policy == "public" ? 1 : 2) }
    let second = Task {
        try await b.openApproved(two, using: LinkedLibrary(store: peer, route: server.route)) { event in
            if event == .connecting { await connecting.stop() }
        }
    }
    defer {
        connecting.resume()
        second.cancel()
    }
    try await connecting.observe()
    connecting.resume()
    verifying.resume()
    let initial = try await first.value
    let companion = try await second.value
    #expect(initial.summary.pageCount == 4)
    if policy == "no-store" {
        #expect(initial.origin == .onlineOnly && companion.origin == .onlineOnly)
        #expect(companion.summary.pageCount == 5 && companion.document != initial.document)
        #expect(server.requests.count == 2 && space.files.isEmpty)
    } else {
        #expect(companion.revision == initial.revision && companion.document == initial.document)
        #expect(try await store.documentIDs(permit: a.permit()) == [initial.document])
        if policy == "no-cache" {
            #expect(server.requests.count == 2)
            #expect(server.requests.last?.fields["if-none-match"] == "\"a\"")
            #expect(try await store.item(initial.document, permit: a.permit()).reuse == .connectionRequired)
        } else {
            #expect(server.requests.count == 1)
        }
    }
}
