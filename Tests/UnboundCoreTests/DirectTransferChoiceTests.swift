import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

private enum DirectTransfer: CaseIterable {
    case address, validated
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], DirectTransfer.allCases)
@MainActor private func directTransferKeepsTheReadersRevisionWhenAPeerAcceptsWhileConnecting(
    scope: Protection, transfer: DirectTransfer
) async throws {
    try await checkDirectTransfer(scope: scope, transfer: transfer, queued: false)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], DirectTransfer.allCases)
@MainActor private func directTransferRechecksTheReadersRevisionBeforeSendingAQueuedRequest(
    scope: Protection, transfer: DirectTransfer
) async throws {
    try await checkDirectTransfer(scope: scope, transfer: transfer, queued: true)
}

@MainActor private func checkDirectTransfer(
    scope: Protection, transfer: DirectTransfer, queued: Bool
) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: scope)
    let owner = StorageOwner()
    let reader = WindowSession(scope: scope, authenticator: owner)
    let peer = WindowSession(scope: scope, authenticator: owner)
    defer {
        reader.close()
        peer.close()
    }
    if scope == .protected {
        try await reader.unlock()
        try await peer.unlock()
    }
    let grant = try reader.permit()
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""), .manual(.inserted, etag: "\"b\""), .init(304),
    ])
    defer { server.stop() }
    var arrivals = PublisherRequests(server)
    var expected = 1
    defer { arrivals.expectAtLeast(expected) }
    let client = LinkedLibrary(store: store, route: server.route)
    let address = "https://manuals.example.com/current"
    let source = try PublisherURL(address)
    let a = try await peer.openLink(source, using: client, updates: .manualOnly).reading
    try await reader.openSaved(a.document, from: store)
    expected = 2
    _ = try await client.check(a.document, permit: grant)
    let choices = try await peer.revisionChoices(in: store)
    let b = try #require(choices.first { $0.action == .viewUpdate })

    // Repeating the approved address before peer acceptance reuses A without a request.
    let draft = try LinkDraft(in: reader, text: address)
    try draft.choose(.manualOnly)
    let approved = try await reader.openApproved(draft.submit(), using: client)
    try #require(approved.revision == a.revision && server.requests.count == 2)
    let before = try await store.publisherTarget(a.document, permit: grant)
    try #require(before.revision == a.revision && b.id != a.revision)

    let held = PublisherChecks.ViewSlot(checks: store.checks)
    defer { held.finish() }
    if queued { try await held.wait(for: a.document, permit: grant) }
    // A transfer already underway can finish, but a queued one must not contact the publisher.
    let progress: @Sendable (TransferProgress) async -> Void = { value in
        guard !queued, value == .connecting else { return }
        do {
            _ = try await peer.activate(b, in: store, resolution: .beginning)
        } catch {
            Issue.record("Peer could not accept B during the transfer")
        }
    }
    if !queued { expected = 3 }
    let opening = Task { @MainActor in
        switch transfer {
        case .validated:
            try await reader.openValidated(a.document, using: client, progress: progress)
        case .address:
            try await reader.openLink(
                source, using: client, updates: .manualOnly, progress: progress
            ).reading
        }
    }
    defer { opening.cancel() }
    if queued {
        let end = ContinuousClock.now.advanced(by: .seconds(3))
        while await store.checks.waitingReaders(for: a.document) != 1 {
            guard ContinuousClock.now < end else { throw TransportFailure.timedOut }
            try await Task.sleep(for: .milliseconds(5))
        }
        _ = try await peer.activate(b, in: store, resolution: .beginning)
        held.finish()
    }
    await #expect(throws: ReadingError.stale) { try await opening.value }
    let after = try await store.publisherTarget(a.document, permit: grant)
    #expect(after.generation == before.generation && after.revision == b.id)
    #expect(try peer.perform(.inspect).revision == b.id)
    #expect(try reader.perform(.inspect).revision == a.revision)
    let validators: [String?] = queued ? [nil, "\"a\""] : [nil, "\"a\"", "\"b\""]
    #expect(server.requests.map { $0.fields["if-none-match"] } == validators)
}
