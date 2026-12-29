import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures
import os

@testable import UnboundRendering

private let address = "https://manuals.example.com/current"

@MainActor private final class RecheckOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@MainActor private func recheckUntil(_ ready: () -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while !ready() {
        guard ContinuousClock.now < deadline else { throw TransportFailure.timedOut }
        try await Task.sleep(for: .milliseconds(10))
    }
}

@Test(.readerFixture) @MainActor
func closingTheLibraryRechecksAnUpdateThatExpiredBehindIt() async throws {
    let fixture = try await SavedReader(
        [
            .init(304, headers: ["Cache-Control": "no-store"]),
            .init(
                200, headers: ["Cache-Control": "max-age=30, must-revalidate"],
                body: ReferenceManual.pdf(.inserted)),
        ], policy: "public")
    defer { fixture.close() }
    fixture.clock.withLock { $0 = Date() }
    let original = try await fixture.save(check: true)
    let reader = try await fixture.cold()
    defer { reader.close() }
    await reader.restoreWindow(fixture.window)?.value
    try #require(reader.savedOnline != nil)
    reader.showLibrary()
    let panel = try #require(reader.libraryID)
    let store = try #require(reader.library.store)
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    let peer = WindowSession(scope: .ordinary)
    defer { peer.close() }
    _ = try await client.check(original.document, permit: peer.permit())
    try await recheckUntil { !reader.isOpening }
    let fresh = try #require(reader.savedUpdate)
    try #require(fresh.offlineLifetime == 30)

    fixture.clock.withLock { $0?.addTimeInterval(30) }
    try #require(reader.dismissLibrary(panel))
    #expect(reader.savedUpdate == nil && reader.savedChange == nil)
    try await recheckUntil { !reader.isOpening }
    #expect(reader.savedUpdate?.id == fresh.id && reader.savedUpdate?.reuse == .connectionRequired)
    #expect(reader.acceptSavedUpdate(fresh) == nil)
    #expect(reader.display.reading == nil && fixture.server.requests.count == 3)
}

@Test(.readerFixture) @MainActor
func readerReinspectionKeepsTheLibraryFileRemovalActionAvailable() async throws {
    let fixture = try await SavedReader(
        [.init(304, headers: ["Cache-Control": "no-store"])], policy: "public")
    defer { fixture.close() }
    _ = try await fixture.save(check: true)
    let file = fixture.root.appending(component: "Other.pdf")
    try ReferenceManual.pdf(.inserted).write(to: file)
    let writer = try await fixture.cold(UUID())
    defer { writer.close() }
    await writer.openFile(file).value
    await writer.remember()?.value
    let other = try #require(writer.rememberedDocument)
    let reader = try await fixture.cold()
    defer { reader.close() }
    await reader.checkLibrary()
    await reader.restoreWindow(fixture.window)?.value
    reader.showLibrary()
    let panel = try #require(reader.libraryID)
    try #require(reader.browse(.select(other), from: panel))
    let lookup = try #require(reader.reinspectSavedAvailability())
    let review = try #require(reader.requestRemoval(other))
    await lookup.value
    await review.value
    #expect(reader.removal.prompt?.document == other && reader.removal.state == .ready)
    reader.removal.cancel()
    #expect(reader.dismissLibrary(panel) && reader.savedOnline != nil)
    #expect(reader.display.reading == nil && fixture.server.requests.count == 2)
}

@Test(.readerFixture) @MainActor
func readerReinspectionLeavesAFailedLookupBehindLibraryStorageUntilDismissal() async throws {
    let fixture = try await SavedReader(
        [.init(304, headers: ["Cache-Control": "no-store"])], scope: .protected, policy: "public")
    defer { fixture.close() }
    _ = try await fixture.save(check: true)
    let reader = try await fixture.cold()
    defer { reader.close() }
    await reader.restoreWindow(fixture.window)?.value
    let old = try #require(reader.savedOnline)
    reader.showLibrary()
    let panel = try #require(reader.libraryID)
    let storage = try #require(reader.manageStorage(from: panel))
    try await recheckUntil { reader.storage.usage != nil }

    let files = FileManager.default
    let backup = fixture.root.deletingLastPathComponent().appending(component: UUID().uuidString)
    try files.moveItem(at: fixture.root, to: backup)
    defer { try? files.removeItem(at: backup) }
    try Data([1]).write(to: fixture.root)
    let lookup = try #require(reader.reinspectSavedAvailability())
    await lookup.value
    #expect(reader.savedOnline == nil && reader.reconnectHost == nil)
    #expect(reader.problem == .publisher(.storage) && reader.acceptOnline(old) == nil)
    try #require(reader.retry() == nil && reader.libraryID == panel && reader.storage.id == storage)

    try files.removeItem(at: fixture.root)
    try files.moveItem(at: backup, to: fixture.root)
    try #require(reader.storage.back(storage) && reader.dismissLibrary(panel))
    let retry = try #require(reader.retry())
    await retry.value
    #expect(reader.savedOnline != nil && reader.acceptOnline(old) == nil)
    #expect(reader.display.reading == nil && fixture.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func readerRechecksAStaleSavedLinkAfterShowingTheOfflinePage(restoring: Bool) async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_744_170_000))
    let store = LibraryStore(root: root, scope: .ordinary, now: { clock.withLock { $0 } })
    let server = try await ReaderFixture.publisher([
        .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
        .init(200, body: Data([1]), hold: true),
        .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted)),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let first = ReaderWindow(session: WindowSession(scope: .ordinary), client: client)
    let window = first.session.id
    let draft = try #require(first.enterLink(address))
    await first.submitLink(draft)?.value
    try await first.display.go(to: 1)
    let before = try #require(first.display.reading)
    #expect(await first.finishWrites())
    first.close()
    #expect(server.requests.count == 1)
    clock.withLock { $0.addTimeInterval(60) }
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary, id: window), client: client)
    defer { reader.close() }
    if restoring {
        let open = try #require(reader.restoreWindow(window))
        await open.value
    } else {
        let approved = try #require(reader.enterLink(address))
        let open = try #require(reader.submitLink(approved))
        await open.value
    }
    #expect(!reader.isOpening && reader.display.reading?.revision == before.revision)
    #expect(reader.display.reading?.anchor.page == (restoring ? 1 : 0))
    let focus = try #require(reader.display.focus)
    try await server.waitForRequest(2)
    #expect(reader.link.isChecking && reader.transfer == nil && reader.problem == nil)
    #expect(server.requests.last?.fields["if-none-match"] == "\"a\"")
    reader.link.cancelCheck()
    try await recheckUntil { !reader.link.isChecking }
    #expect(reader.link.failure == .interrupted && reader.display.focus?.id == focus.id)
    let retry = try #require(reader.link.check())
    await retry.value
    #expect(reader.link.failure == nil && reader.link.choices.first?.action == .viewUpdate)
    #expect(reader.display.reading?.revision == before.revision && reader.display.focus?.id == focus.id)
    #expect(server.requests.count == 3 && reader.problem == nil)
    #expect(await reader.finishWrites())
}

@Test(.readerFixture) @MainActor
func readerRechecksOnlyAfterAnAuthorizedPrivateRestoreAndStopsOnLock() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_744_170_000))
    let store = LibraryStore(root: root, scope: .protected, now: { clock.withLock { $0 } })
    let server = try await ReaderFixture.publisher([
        .init(
            200, headers: ["ETag": "\"a\"", "Cache-Control": "max-age=90"],
            body: ReferenceManual.pdf(.original)),
        .init(200, hold: true),
    ])
    defer { server.stop() }
    let owner = WindowSession(scope: .protected, authenticator: RecheckOwner())
    let reader = ReaderWindow(session: owner, client: LinkedLibrary(store: store, route: server.route))
    defer { reader.close() }
    try await owner.unlock()
    let draft = try #require(reader.enterLink(address))
    await reader.submitLink(draft)?.value
    #expect(await reader.finishWrites())
    owner.lock()
    clock.withLock { $0.addTimeInterval(60) }
    #expect(reader.restoreWindow(owner.id) == nil)
    try await owner.unlock()
    await reader.restoreWindow(owner.id)?.value
    try await recheckUntil { reader.link.item?.isFresh == true }
    #expect(!reader.link.isChecking && server.requests.count == 1)
    #expect(await reader.finishWrites())
    owner.lock()
    clock.withLock { $0.addTimeInterval(30) }
    #expect(reader.restoreWindow(owner.id) == nil && server.requests.count == 1)
    try await owner.unlock()
    await reader.restoreWindow(owner.id)?.value
    try await server.waitForRequest(2)
    #expect(reader.link.isChecking && reader.display.reading != nil)
    owner.lock()
    #expect(!reader.link.isChecking && reader.display.reading == nil && reader.link.item == nil)
    #expect(reader.link.check() == nil && server.requests.count == 2)
}

@Test(.readerFixture) @MainActor
func readerSkipsAnImmediateExtraRequestAfterDownloadOrForegroundRevalidation() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    // Time advances on every read so a duplicate check would be due, even
    // if validation and display occur within the same real clock tick.
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_744_170_000))
    let store = LibraryStore(
        root: root, scope: .ordinary,
        now: {
            clock.withLock { instant in
                instant.addTimeInterval(1)
                return instant
            }
        })
    let server = try await ReaderFixture.publisher([
        .init(
            200, headers: ["ETag": "\"a\"", "Cache-Control": "no-cache"], body: ReferenceManual.pdf(.original)
        ),
        .init(304),
    ])
    defer { server.stop() }
    let reader = ReaderWindow(
        session: WindowSession(scope: .ordinary),
        client: LinkedLibrary(store: store, route: server.route))
    defer { reader.close() }
    for count in 1...2 {
        let draft = try #require(reader.enterLink(address))
        let action = try #require(reader.submitLink(draft))
        await action.value
        try await recheckUntil { reader.link.item != nil && !reader.link.isChecking }
        #expect(reader.problem == nil && reader.link.failure == nil)
        #expect(reader.link.item?.reuse == .connectionRequired && server.requests.count == count)
        #expect(await reader.finishWrites())
    }
    #expect(server.requests.last?.fields["if-none-match"] == "\"a\"")
}

@Test(.readerFixture) @MainActor
func readerUpdatesLinkStatusAcrossWindowsWithoutMovingAnotherViewport() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: .ordinary)
    let server = try await ReaderFixture.publisher([
        .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
        .init(404), .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted)),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let first = ReaderWindow(session: WindowSession(scope: .ordinary), client: client)
    let second = ReaderWindow(session: WindowSession(scope: .ordinary), client: client)
    defer {
        first.close()
        second.close()
    }
    for window in [first, second] {
        let draft = try #require(window.enterLink(address))
        try draft.choose(.manualOnly)
        await window.submitLink(draft)?.value
        try await recheckUntil { window.link.status == .ready }
        #expect(await window.finishWrites())
    }
    let grant = try first.session.permit()
    let a = try #require(first.link.item)
    let focus = try #require(second.display.focus)
    _ = try await store.pin(a.id, enabled: true, permit: grant)
    try await recheckUntil { first.link.item?.isPinned == true && second.link.item?.isPinned == true }
    let missing = try #require(first.link.check())
    await missing.value
    try await recheckUntil { second.link.failure == .notFound }
    let retry = try #require(first.link.check())
    await retry.value
    try await recheckUntil { second.link.choices.first?.action == .viewUpdate }
    let b = try #require(first.link.choices.first)
    #expect(second.link.choices.first?.id == b.id && second.link.failure == nil)
    #expect(second.display.reading?.revision == a.revision && second.display.focus?.id == focus.id)
    let other = WindowSession(scope: .ordinary)
    defer { other.close() }
    try await other.openSaved(a.id, from: store)
    let update = try #require(try await other.revisionChoices(in: store).first)
    #expect(try await other.activate(update, in: store) == .displayed(b.id))
    try await recheckUntil {
        second.link.item?.defaultRevision == b.id && first.link.item?.defaultRevision == b.id
    }
    #expect(second.link.item?.revision == a.revision && second.link.item?.isPinned == false)
    #expect(first.display.reading?.revision == a.revision && second.display.focus?.id == focus.id)
    try await store.setUpdates(.automatic, for: a.id, permit: grant)
    try await recheckUntil { second.link.item?.updates == .automatic }
    #expect(server.requests.count == 3)
}

@Test(.readerFixture) @MainActor
func readerReceivesPolicyWithdrawalOnlyForTheRightStoreAndActiveGrant() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: .protected)
    let server = try await ReaderFixture.publisher([
        .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
        .init(304, headers: ["Cache-Control": "no-store"]),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let owner = RecheckOwner()
    let one = ReaderWindow(session: WindowSession(scope: .protected, authenticator: owner), client: client)
    let two = ReaderWindow(session: WindowSession(scope: .protected, authenticator: owner), client: client)
    defer {
        one.close()
        two.close()
    }
    for window in [one, two] {
        try await window.session.unlock()
        let input = try #require(window.enterLink(address))
        try input.choose(.manualOnly)
        await window.submitLink(input)?.value
        try await recheckUntil { window.link.status == .ready }
        #expect(await window.finishWrites())
    }
    let a = try #require(one.link.item)
    two.session.lock()
    let authorized = WindowSession(scope: .protected, authenticator: owner)
    defer { authorized.close() }
    try await authorized.unlock()
    #expect(try await client.check(a.id, permit: authorized.permit()) == .onlineOnly)
    try await recheckUntil { one.link.item?.reuse == .onlineOnly }
    #expect(one.display.progress.status == .inactive && one.display.reading?.revision == a.revision)
    #expect(!one.link.canCheck && one.link.item?.byteCount == 0)
    #expect(two.link.item == nil && two.link.host == nil && two.display.reading == nil)
    try await two.session.unlock()
    #expect(two.link.item == nil && two.link.host == nil && two.link.status == .inactive)
    #expect(server.requests.count == 2)
}
