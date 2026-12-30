import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures
import os

@testable import UnboundRendering

@MainActor private final class ReconnectOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@MainActor final class SavedReader {
    let clock = OSAllocatedUnfairLock<Date?>(initialState: nil)
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let server: LocalPublisher
    let scope: Protection
    private let owner = ReconnectOwner()
    let window = UUID()
    let address = "https://manuals.example.com/current?personal=1"

    init(_ replies: [LocalPublisher.Reply], scope: Protection = .ordinary, policy: String = "no-cache")
        async throws
    {
        self.scope = scope
        server = try await ReaderFixture.publisher(
            [
                .init(
                    200, headers: ["Cache-Control": policy, "ETag": "\"a\""],
                    body: ReferenceManual.pdf(.original))
            ] + replies)
    }

    func close() {
        server.stop()
        try? FileManager.default.removeItem(at: root)
    }

    func cold(_ id: UUID? = nil) async throws -> ReaderWindow {
        let session = WindowSession(scope: scope, id: id ?? window, authenticator: owner)
        if scope == .protected { try await session.unlock() }
        let store = LibraryStore(
            root: root, scope: scope, now: { [clock] in clock.withLock { $0 ?? Date() } })
        return ReaderWindow(session: session, client: LinkedLibrary(store: store, route: server.route))
    }

    func save(check: Bool = false, focused: Bool = true) async throws -> ReadingSnapshot {
        let reader = try await cold()
        defer { reader.close() }
        reader.checkFocus { focused }
        let input = try #require(reader.enterLink(address))
        try input.choose(.manualOnly)
        let opening = try #require(reader.submitLink(input))
        await opening.value
        try await reader.display.go(to: 1)
        let focus = try #require(reader.display.focus)
        try await reader.display.follow(SourcePosition(page: 1, offset: 334), from: focus)
        #expect(await reader.finishWrites())
        if check {
            await reader.link.inspect()?.value
            let check = try #require(reader.link.check())
            await check.value
        }
        return try #require(reader.display.reading)
    }
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func libraryEntryDisclosesTheHostBeforeRetryingAnExpiredPin(scope: Protection) async throws {
    let fixture = try await SavedReader(
        [.init(404), .init(304, headers: ["Cache-Control": "must-revalidate, max-age=600"])],
        scope: scope, policy: "must-revalidate, max-age=60")
    defer { fixture.close() }
    fixture.clock.withLock { $0 = Date(timeIntervalSince1970: 1_744_170_000) }
    let saved = try await fixture.save()
    do {
        let previous = try await fixture.cold()
        defer { previous.close() }
        await previous.restoreWindow(fixture.window)?.value
        await previous.link.inspect()?.value
        let item = try #require(previous.link.item)
        await previous.link.change(.pin(true), for: item)?.value
        // A window-only move must not become the position of a new Library open.
        previous.checkFocus { false }
        try await previous.display.go(to: 2)
        try #require(await previous.finishWrites())
    }
    fixture.clock.withLock { $0?.addTimeInterval(60) }
    let reader = try await fixture.cold()
    defer { reader.close() }
    await reader.checkLibrary()
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    let row = try #require(reader.library.pinnedLinks.first)
    let open = try #require(reader.openEntry(row, from: token))
    await open.value
    try #require(fixture.server.requests.count == 1)
    #expect(reader.libraryID == nil && reader.display.reading == nil)
    #expect(reader.problem == .publisher(.restricted) && reader.reconnectHost == "manuals.example.com")
    let reconnect = try #require(reader.retry())
    await reconnect.value
    #expect(reader.problem == .publisher(.missing) && reader.reconnectHost == "manuals.example.com")
    #expect(reader.display.reading == nil && fixture.server.requests.count == 2)
    // A settings notification alone should not replace the publisher's
    // actual failure with a generic connection prompt.
    reader.linkedDocumentChanged(saved.document, removed: nil)
    #expect(!reader.isOpening && reader.problem == .publisher(.missing) && reader.canRetry)
    let retry = try #require(reader.retry())
    await retry.value
    await reader.link.inspect()?.value
    #expect(reader.problem == nil && reader.reconnectHost == nil && reader.link.item?.isPinned == true)
    #expect(
        reader.display.reading?.revision == saved.revision && reader.display.reading?.anchor == saved.anchor)
    #expect(fixture.server.requests.count == 3)
    #expect(await reader.finishWrites())
}

@Test(.readerFixture, arguments: [true, false]) @MainActor
func continueReadingAsksBeforeRetrievingMissingOrRestrictedBytes(missing: Bool) async throws {
    let fixture = try await SavedReader([.init(404)], policy: missing ? "public" : "no-cache")
    defer { fixture.close() }
    _ = try await fixture.save()
    if missing {
        let files = FileManager.default
        let folder = fixture.root.appending(component: "Ordinary.noindex")
        let items = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        try files.removeItem(at: #require(items.first { $0.pathExtension == "body" }))
    }
    let reader = try await fixture.cold(UUID())
    defer { reader.close() }
    await reader.checkLibrary()
    let row = try #require(reader.library.linkedItems.first)
    let open = try #require(reader.openEntry(row))
    await open.value
    #expect(reader.problem == .publisher(.restricted) && reader.reconnectHost == "manuals.example.com")
    #expect(reader.display.reading == nil && reader.canRetry && fixture.server.requests.count == 1)
    reader.dismissProblem()
    #expect(reader.retry() == nil && fixture.server.requests.count == 1)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerReconnectDoesNotContactThePublisherUntilTheReaderRequestsIt(scope: Protection) async throws {
    let fixture = try await SavedReader([.init(404), .init(304)], scope: scope)
    defer { fixture.close() }
    let reading = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    let restore = try #require(reader.restoreWindow(fixture.window))
    await restore.value
    #expect(reader.problem == .publisher(.restricted) && reader.canRetry && reader.display.reading == nil)
    #expect(reader.reconnectHost == "manuals.example.com" && fixture.server.requests.count == 1)
    let attempt = try #require(reader.retry())
    await attempt.value
    #expect(reader.problem == .publisher(.missing) && reader.reconnectHost == "manuals.example.com")
    #expect(reader.display.reading == nil && fixture.server.requests.count == 2)
    let retry = try #require(reader.retry())
    await retry.value
    #expect(reader.problem == nil && reader.reconnectHost == nil && !reader.canRetry)
    #expect(
        reader.display.reading?.revision == reading.revision
            && reader.display.reading?.anchor == reading.anchor)
    #expect(fixture.server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"a\""])
    #expect(await reader.finishWrites())
}

@Test(.readerFixture) @MainActor
func readerReconnectRequiresTheSameGrantAndARecordedSource() async throws {
    let fixture = try await SavedReader([.init(304)], scope: .protected)
    defer { fixture.close() }
    let reading = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    let restore = try #require(reader.restoreWindow(fixture.window))
    await restore.value
    #expect(reader.reconnectHost == "manuals.example.com")
    reader.session.lock()
    #expect(
        reader.reconnectHost == nil && reader.retry() == nil && reader.reopenLinked(reading.document) == nil)
    try await reader.session.unlock()
    #expect(reader.retry() == nil && fixture.server.requests.count == 1)
    let missing = try #require(reader.reopenLinked(UUID()))
    await missing.value
    #expect(reader.reconnectHost == nil && reader.problem != nil && fixture.server.requests.count == 1)
    let open = try #require(reader.reopenLinked(reading.document))
    await open.value
    #expect(
        reader.display.reading?.revision == reading.revision
            && reader.display.reading?.anchor == reading.anchor)
    #expect(fixture.server.requests.count == 2)
}

@Test(.readerFixture) @MainActor
func readerReconnectNeverRequestsAnEligibleOfflineCopy() async throws {
    let fixture = try await SavedReader([], policy: "public")
    defer { fixture.close() }
    let a = try await fixture.save()
    let reader = try await fixture.cold(UUID())
    defer { reader.close() }
    let open = try #require(reader.reopenLinked(a.document))
    await open.value
    #expect(reader.display.reading?.revision == a.revision && reader.display.reading?.anchor == a.anchor)
    #expect(reader.problem == nil && reader.reconnectHost == nil && fixture.server.requests.count == 1)
}

@Test(.readerFixture) @MainActor
func readerReconnectDoesNotPromoteABackgroundWindowsPosition() async throws {
    let fixture = try await SavedReader([], policy: "public")
    defer { fixture.close() }
    let a = try await fixture.save(focused: false)
    let fresh = try await fixture.cold(UUID())
    defer { fresh.close() }
    let open = try #require(fresh.reopenLinked(a.document))
    await open.value
    #expect(fresh.display.reading?.page.index == 0)
    let previous = try await fixture.cold()
    defer { previous.close() }
    let restore = try #require(previous.restoreWindow(fixture.window))
    await restore.value
    #expect(previous.display.reading?.anchor == a.anchor && fixture.server.requests.count == 1)
}

@Test(.readerFixture) @MainActor
func readerReconnectDistinguishesEntryFailuresAndForgetsTheRetryOnDismissal() async throws {
    let fixture = try await SavedReader(
        [
            .init(200, headers: ["Content-Type": "text/html"], body: Data("html".utf8)), .init(401),
        ], policy: "public")
    defer { fixture.close() }
    let previous = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    let restored = try #require(reader.restoreWindow(fixture.window))
    await restored.value
    let focus = try #require(reader.display.focus)
    let draft = try #require(reader.enterLink(fixture.address + "&another"))
    let submit = try #require(reader.submitLink(draft))
    await submit.value
    #expect(reader.problem == .invalid && reader.canRetry && reader.reconnectHost == nil)
    #expect(reader.display.reading?.revision == previous.revision && reader.display.focus?.id == focus.id)
    let retry = try #require(reader.retry())
    await retry.value
    #expect(reader.problem == .publisher(.authentication) && reader.canRetry && reader.reconnectHost == nil)
    #expect(reader.display.reading?.revision == previous.revision && reader.display.focus?.id == focus.id)
    reader.dismissProblem()
    #expect(reader.problem == nil && reader.retry() == nil && fixture.server.requests.count == 3)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerSavedUpdateOffersTheVerifiedReplacementWithoutOpeningOrValidatingARestrictedBody(scope: Protection)
    async throws
{
    let fixture = try await SavedReader(
        [
            .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted))
        ], scope: scope)
    defer { fixture.close() }
    let previous = try await fixture.save(check: true)
    let reader = try await fixture.cold()
    defer { reader.close() }
    let restore = try #require(reader.restoreWindow(fixture.window))
    await restore.value
    let offer = try #require(reader.savedUpdate)
    #expect(offer.savedPage == 1 && !offer.hasTextContext && offer.reuse == .offline)
    #expect(reader.savedChange == .available && reader.reconnectHost == "manuals.example.com")
    #expect(reader.display.reading == nil && reader.relinkTarget == nil && reader.canRetry == false)
    #expect(reader.retry() == nil && reader.acceptSavedChange() == nil)
    #expect(reader.acceptSavedUpdate(offer, resolution: .samePage) == nil)
    let review = try #require(reader.acceptSavedUpdate(offer))
    await review.value
    #expect(reader.savedChange == .choose(.missing(section: nil)) && reader.display.reading == nil)
    #expect(
        reader.savedUpdate?.id == offer.id
            && reader.acceptSavedUpdate(offer, resolution: .match(previous.anchor)) == nil)
    let choice = try #require(reader.acceptSavedUpdate(offer, resolution: .samePage))
    await choice.value
    #expect(reader.savedChange == nil && reader.savedUpdate == nil && reader.reconnectHost == nil)
    #expect(reader.problem == nil && reader.display.reading?.page.index == 1)
    #expect(reader.display.reading?.revision == offer.id && reader.display.reading?.anchor != previous.anchor)
    #expect(await reader.finishWrites())
    reader.close()
    let fresh = try await fixture.cold(UUID())
    defer { fresh.close() }
    let open = try #require(fresh.reopenLinked(previous.document))
    await open.value
    #expect(fresh.display.reading?.revision == offer.id && fresh.display.reading?.page.index == 1)
    #expect(fixture.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func readerSavedUpdateAsksAgainIfTheAddressNowReturnsAnotherPDF(entered: Bool) async throws {
    let fixture = try await SavedReader([
        .init(
            200, headers: ["Cache-Control": "no-cache", "ETag": "\"b\""], body: ReferenceManual.pdf(.inserted)
        ),
        .init(200, headers: ["ETag": "\"c\""], body: ReferenceManual.pdf(.deleted)),
    ])
    defer { fixture.close() }
    let a = try await fixture.save()
    let reader = try await fixture.cold(UUID())
    defer { reader.close() }
    let request: Task<Void, Never>?
    if entered {
        let draft = try #require(reader.enterLink(fixture.address))
        request = reader.submitLink(draft)
    } else {
        request = reader.reopenLinked(a.document)
    }
    let open = try #require(request)
    await open.value
    let b = try #require(reader.savedUpdate)
    #expect(b.reuse == .connectionRequired && reader.savedChange == .available)
    let next = try #require(reader.acceptSavedUpdate(b))
    await next.value
    #expect(reader.savedChange == .choose(.missing(section: nil)) && fixture.server.requests.count == 2)
    let start = try #require(reader.acceptSavedUpdate(b, resolution: .beginning))
    await start.value
    let c = try #require(reader.savedUpdate)
    #expect(reader.savedChange == .superseded && c.id != b.id && c.reuse == .offline)
    #expect(reader.display.reading == nil && reader.acceptSavedUpdate(b) == nil)
    reader.dismissProblem()
    #expect(reader.savedUpdate == nil && reader.acceptSavedUpdate(c) == nil)
    let reopen = try #require(reader.reopenLinked(a.document))
    await reopen.value
    let current = try #require(reader.savedUpdate)
    #expect(current.id == c.id && reader.acceptSavedUpdate(c) == nil)
    await reader.acceptSavedUpdate(current)?.value
    let begin = try #require(reader.acceptSavedUpdate(current, resolution: .beginning))
    await begin.value
    #expect(reader.display.reading?.revision == c.id && reader.display.reading?.page.index == 0)
    #expect(fixture.server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"b\""])
}

@Test(.readerFixture) @MainActor
func readerSavedUpdateClearsReviewAndHostOnLockAndRejectsRetainedActions() async throws {
    let fixture = try await SavedReader(
        [
            .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted))
        ], scope: .protected)
    defer { fixture.close() }
    _ = try await fixture.save(check: true)
    let reader = try await fixture.cold()
    defer { reader.close() }
    await reader.restoreWindow(fixture.window)?.value
    let b = try #require(reader.savedUpdate)
    reader.session.lock()
    #expect(reader.savedUpdate == nil && reader.savedChange == nil && reader.reconnectHost == nil)
    try await reader.session.unlock()
    await reader.restoreWindow(fixture.window)?.value
    #expect(reader.savedUpdate?.id == b.id && reader.acceptSavedUpdate(b) == nil)
    #expect(reader.display.reading == nil && fixture.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerSavedUpdateLaterRetainsTheOriginalPositionAndWaitsForAWritableLibrary(scope: Protection)
    async throws
{
    let fixture = try await SavedReader(
        [
            .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted))
        ], scope: scope)
    defer { fixture.close() }
    let a = try await fixture.save(check: true)
    let reader = try await fixture.cold()
    defer { reader.close() }
    await reader.restoreWindow(fixture.window)?.value
    let b = try #require(reader.savedUpdate)
    let files = FileManager.default
    let moved = fixture.root.deletingLastPathComponent().appending(component: UUID().uuidString)
    try files.moveItem(at: fixture.root, to: moved)
    defer { try? files.removeItem(at: moved) }
    try Data([1]).write(to: fixture.root)
    let later = try #require(reader.postponeSavedUpdate(b))
    #expect(reader.hasPendingWrites && reader.postponeSavedUpdate(b) == nil)
    #expect(reader.acceptSavedUpdate(b) == nil)
    #expect(await !reader.finishWrites())
    await later.value
    #expect(reader.savedUpdate?.id == b.id && reader.savedLaterFailed)
    try files.removeItem(at: fixture.root)
    try files.moveItem(at: moved, to: fixture.root)
    reader.retryWrite()
    #expect(await reader.finishWrites())
    #expect(reader.savedUpdate == nil && reader.savedChange == nil && reader.problem == nil)
    #expect(reader.display.reading == nil && reader.postponeSavedUpdate(b) == nil)
    reader.close()
    let fresh = try await fixture.cold()
    defer { fresh.close() }
    await fresh.restoreWindow(fixture.window)?.value
    let current = try #require(fresh.savedUpdate)
    #expect(current.id == b.id && current.isDeferred && current.savedPage == a.anchor.page)
    #expect(fresh.postponeSavedUpdate(current) == nil)
    #expect(fixture.server.requests.count == 2 && fresh.display.reading == nil)
}

@Test(.readerFixture) @MainActor
func readerSavedUpdateLaterDoesNotOutliveAuthorizationOrCancelTheNextReview() async throws {
    let fixture = try await SavedReader(
        [
            .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted))
        ], scope: .protected)
    defer { fixture.close() }
    _ = try await fixture.save(check: true)
    let reader = try await fixture.cold()
    defer { reader.close() }
    await reader.restoreWindow(fixture.window)?.value
    let old = try #require(reader.savedUpdate)
    let later = try #require(reader.postponeSavedUpdate(old))
    reader.session.lock()
    #expect(reader.savedUpdate == nil && !reader.isPostponing && !reader.hasPendingWrites)
    await later.value
    try await reader.session.unlock()
    await reader.restoreWindow(fixture.window)?.value
    let current = try #require(reader.savedUpdate)
    #expect(current.id == old.id && !current.isDeferred)
    reader.cancelSavedUpdate(old)
    #expect(reader.savedUpdate != nil && reader.postponeSavedUpdate(old) == nil)
    reader.cancelSavedUpdate(current)
    #expect(reader.savedUpdate == nil && reader.reconnectHost == nil && fixture.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerOnlineUpdateKeepsTheOldPinnedCopyAndNeverOffersTheBodyOfTheCheck(scope: Protection) async throws {
    let fixture = try await SavedReader(
        [
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.inserted)),
            .init(404),
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.deleted)),
        ], scope: scope, policy: "public")
    defer { fixture.close() }
    let a = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    await reader.restoreWindow(fixture.window)?.value
    await reader.link.inspect()?.value
    let item = try #require(reader.link.item)
    await reader.link.change(.pin(true), for: item)?.value
    let check = try #require(reader.link.check())
    await check.value
    let offer = try #require(reader.link.onlineUpdate)
    #expect(offer.host == "manuals.example.com" && reader.link.item?.isPinned == true)
    #expect(reader.versions.update == nil && reader.link.item?.hasOnlineUpdate == true)
    #expect(reader.display.reading?.revision == a.revision && reader.display.reading?.anchor == a.anchor)
    await reader.link.inspect()?.value
    #expect(reader.acceptOnline(offer) == nil && fixture.server.requests.count == 2)
    let current = try #require(reader.link.onlineUpdate)
    let attempt = try #require(reader.acceptOnline(current))
    await attempt.value
    #expect(
        reader.problem == .publisher(.missing) && reader.canRetry
            && reader.display.reading?.revision == a.revision)
    let retry = try #require(reader.retry())
    await retry.value
    let new = try #require(reader.display.reading)
    #expect(new.origin == .onlineOnly && new.summary.pageCount == 3 && new.document != a.document)
    #expect(reader.link.status == .temporary && reader.link.host == "manuals.example.com")
    #expect(reader.display.progress.status == .inactive && !reader.canRemember)
    #expect(
        reader.link.onlineUpdate == nil && reader.savedOnline == nil && reader.acceptOnline(current) == nil)
    #expect(fixture.server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", nil, nil])
    let previous = try await fixture.cold(UUID())
    defer { previous.close() }
    await previous.reopenLinked(a.document)?.value
    #expect(previous.display.reading?.revision == a.revision && previous.display.reading?.anchor == a.anchor)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func readerOnlineUpdateOffersExplicitConsentAfterACompleteWithdrawal(entered: Bool) async throws {
    let fixture = try await SavedReader(
        [
            .init(304, headers: ["Cache-Control": "no-store"]),
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.original)),
        ], scope: .protected, policy: "public")
    defer { fixture.close() }
    _ = try await fixture.save(check: true)
    let reader = try await fixture.cold()
    defer { reader.close() }
    if entered {
        let input = try #require(reader.enterLink(fixture.address))
        await reader.submitLink(input)?.value
    } else {
        await reader.restoreWindow(fixture.window)?.value
    }
    let old = try #require(reader.savedOnline)
    #expect(reader.display.reading == nil && reader.reconnectHost == "manuals.example.com")
    #expect(!reader.canRetry && reader.savedChange == nil && fixture.server.requests.count == 2)
    reader.session.lock()
    #expect(reader.savedOnline == nil && reader.reconnectHost == nil && old.host == nil)
    try await reader.session.unlock()
    await reader.restoreWindow(fixture.window)?.value
    let offer = try #require(reader.savedOnline)
    #expect(reader.acceptOnline(old) == nil && fixture.server.requests.count == 2)
    let accept = try #require(reader.acceptOnline(offer))
    await accept.value
    #expect(reader.display.reading?.origin == .onlineOnly && reader.link.host == "manuals.example.com")
    #expect(reader.problem == nil && reader.savedOnline == nil && fixture.server.requests.count == 3)
}

@Test(.readerFixture) @MainActor
func readerOnlineUpdateRequiresConsentAgainIfThePublisherOffersASavedCandidate() async throws {
    let fixture = try await SavedReader(
        [
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.inserted)),
            .init(200, headers: ["ETag": "\"c\""], body: ReferenceManual.pdf(.duplicated)),
        ], policy: "public")
    defer { fixture.close() }
    let a = try await fixture.save(check: true)
    let reader = try await fixture.cold()
    defer { reader.close() }
    await reader.restoreWindow(fixture.window)?.value
    await reader.link.inspect()?.value
    let update = try #require(reader.link.onlineUpdate)
    let open = try #require(reader.acceptOnline(update))
    await open.value
    #expect(reader.link.onlineUpdate == nil && reader.versions.update != nil && reader.savedUpdate == nil)
    #expect(
        reader.problem == nil && reader.display.reading?.anchor == a.anchor
            && reader.display.reading?.revision == a.revision)
    #expect(fixture.server.requests.count == 3 && reader.versions.problem == .superseded)
    reader.close()
    #expect(reader.versions.problem == nil && reader.versions.update == nil)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerOnlineUpdateRemembersLaterOnlyForTheChoosingWindowAndOnlyForThisCheck(scope: Protection)
    async throws
{
    let fixture = try await SavedReader(
        [
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.inserted)),
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.deleted)),
        ], scope: scope, policy: "public")
    defer { fixture.close() }
    let a = try await fixture.save(check: true)
    let reader = try await fixture.cold()
    defer { reader.close() }
    await reader.restoreWindow(fixture.window)?.value
    await reader.link.inspect()?.value
    let offer = try #require(reader.link.onlineUpdate)
    let item = try #require(reader.link.item)
    let later = try #require(reader.link.change(.later(offer), for: item))
    #expect(reader.hasPendingWrites && reader.acceptOnline(offer) == nil)
    #expect(await reader.finishWrites())
    await later.value
    #expect(reader.link.onlineUpdate?.isDeferred == true && reader.display.reading?.revision == a.revision)
    #expect(reader.link.change(.later(offer), for: item) == nil && fixture.server.requests.count == 2)
    reader.close()
    let fresh = try await fixture.cold()
    defer { fresh.close() }
    await fresh.restoreWindow(fixture.window)?.value
    await fresh.link.inspect()?.value
    #expect(fresh.link.onlineUpdate?.isDeferred == true)
    let peer = try await fixture.cold(UUID())
    defer { peer.close() }
    await peer.reopenLinked(a.document)?.value
    await peer.link.inspect()?.value
    #expect(peer.link.onlineUpdate?.isDeferred == false && fixture.server.requests.count == 2)
    let store = LibraryStore(root: fixture.root, scope: scope)
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    let grant = try peer.session.permit()
    #expect(try await client.check(a.document, permit: grant) == .onlineOnly)
    await fresh.link.inspect()?.value
    #expect(fresh.link.onlineUpdate?.isDeferred == false && fresh.display.reading?.revision == a.revision)
    #expect(fixture.server.requests.count == 3)
}

extension SavedReader {
    func manager(id: UUID = UUID()) async throws -> WindowSession {
        let session = WindowSession(scope: scope, id: id, authenticator: owner)
        if scope == .protected { try await session.unlock() }
        return session
    }
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [LinkRemoval.Action.link, .download])
@MainActor
func readerRemovalDuringSavedPassageMappingCannotRestoreTheChoice(
    scope: Protection, action: LinkRemoval.Action
) async throws {
    let fixture = try await SavedReader(
        [.init(200, body: ReferenceManual.pdf(action == .link ? .duplicated : .deleted))],
        scope: scope, policy: "public")
    defer { fixture.close() }
    let original = try await fixture.save()
    let peer = try await fixture.manager()
    defer { peer.close() }
    let permit = try peer.permit()
    let eligibilityChecked = OSAllocatedUnfairLock(initialState: false)
    let store = LibraryStore(root: fixture.root, scope: scope) {
        eligibilityChecked.withLock { $0 = true }
        return Date()
    }
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    // Keep the passage but make the old default unavailable for a local reopen.
    let first = try #require(try await store.linkedItems(permit: permit).first)
    try await peer.confirmRemoval(peer.reviewRemoval(.download, of: first, in: store))
    _ = try await client.check(original.document, permit: permit)
    let entry = try #require(try await store.linkedItems(permit: permit).first)
    let removal = try await peer.reviewRemoval(action, of: entry, in: store)
    let reader = ReaderWindow(session: try await fixture.manager(id: fixture.window), client: client)
    defer { reader.close() }
    await reader.restoreWindow(fixture.window)?.value
    let offer = try #require(reader.savedUpdate)
    try #require(offer.hasTextContext && offer.reuse == .offline)

    // The eligibility check and the byte read run in one store turn. Hold
    // extraction so the peer can commit removal before mapping returns.
    let gate = ExtractionGate()
    defer { gate.release() }
    gate.close()
    eligibilityChecked.withLock { $0 = false }
    let opening = try #require(reader.acceptSavedUpdate(offer))
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while !eligibilityChecked.withLock({ $0 }) {
        guard .now < deadline else { throw TransportFailure.timedOut }
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(reader.isOpening && reader.openingHost != nil)
    try await peer.confirmRemoval(removal)
    #expect(reader.openingHost == nil && !reader.isOpening)
    gate.release()
    await opening.value
    #expect(reader.savedUpdate == nil && reader.savedChange == nil && reader.reconnectHost == nil)
    #expect(reader.problem == nil && reader.removedDestination == (action == .link))
    #expect(reader.acceptSavedUpdate(offer, resolution: .beginning) == nil && reader.retry() == nil)
    #expect(reader.display.reading == nil && fixture.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func peerReinspectionKeepsAnUnrelatedLibraryConfirmationAndSelection(
    scope: Protection, online: Bool
) async throws {
    let fixture = try await SavedReader(
        [
            .init(304, headers: ["Cache-Control": "no-store"]),
            .init(200, body: ReferenceManual.pdf(.inserted)),
            .init(
                200, headers: ["Cache-Control": online ? "no-store" : "public"],
                body: ReferenceManual.pdf(.deleted)),
        ], scope: scope, policy: "public")
    defer { fixture.close() }
    let original = try await fixture.save(check: true)
    let reader = try await fixture.cold()
    defer { reader.close() }
    let store = try #require(reader.library.store)
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    let peer = try await fixture.manager()
    defer { peer.close() }
    let other = try await peer.openLink(
        PublisherURL(fixture.address + "&other"), using: client, updates: .manualOnly
    ).reading.document
    await reader.checkLibrary()
    await reader.restoreWindow(fixture.window)?.value
    let old = try #require(reader.savedOnline)
    try #require(reader.savedChange == nil && reader.publisherRecoveryDocument == original.document)
    reader.showLibrary()
    let panel = try #require(reader.libraryID)
    let row = try #require(reader.library.linkedItems.first { $0.id == other })
    try #require(reader.browse(.select(other), from: panel))
    let management = try #require(reader.manageLink(row, from: panel))
    await reader.management.review(.link, from: management)?.value
    let prompt = try #require(reader.management.prompt)

    _ = try await client.check(original.document, permit: peer.permit())
    #expect(reader.savedOnline?.id != old.id && reader.acceptOnline(old) == nil)
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while reader.isOpening {
        guard .now < deadline else { throw TransportFailure.timedOut }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(reader.libraryID == panel && reader.management.id == management)
    #expect(reader.management.prompt?.id == prompt.id && reader.management.entry?.id == other)
    #expect(reader.library.selected(in: reader.library.results) == other)
    #expect(reader.display.reading == nil && fixture.server.requests.count == 4)
    if online {
        let current = try #require(reader.savedOnline)
        #expect(reader.acceptOnline(current) == nil)
        peer.close()
        let confirm = try #require(reader.management.confirm(prompt.id))
        await confirm.value
        #expect(reader.management.id == nil && !reader.library.linkedItems.contains { $0.id == other })
        try #require(reader.savedOnline?.id == current.id)
        let remaining = try #require(reader.library.linkedItems.first { $0.id == original.document })
        let pending = try #require(reader.reinspectSavedAvailability())
        let selected = try #require(reader.openEntry(remaining, from: panel))
        await pending.value
        await selected.value
        #expect(reader.libraryID == nil && reader.publisherRecoveryDocument == original.document)
        #expect(reader.savedOnline != nil && reader.acceptOnline(current) == nil)
    } else {
        let update = try #require(reader.savedUpdate)
        #expect(reader.acceptSavedUpdate(update) == nil && reader.postponeSavedUpdate(update) == nil)
        try #require(reader.management.cancel(prompt.id) && reader.management.back(management))
        let opening = try #require(reader.openEntry(row, from: panel))
        await opening.value
        #expect(reader.display.reading?.document == other && reader.libraryID == nil)
        #expect(reader.savedChange == nil && reader.problem == nil && reader.acceptSavedUpdate(update) == nil)
    }
    #expect(reader.acceptOnline(old) == nil && fixture.server.requests.count == 4)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func offlineReviewWithdrawsAnEvictedOrRestrictedCopyWhenAPeerChangesTheCatalog(
    scope: Protection, evict: Bool
) async throws {
    let fixture = try await SavedReader(
        [
            .init(
                200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted)),
            .init(
                200, headers: ["Cache-Control": "no-cache", "ETag": "\"c\""],
                body: ReferenceManual.pdf(.deleted)),
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.original)),
        ],
        scope: scope, policy: "public")
    defer { fixture.close() }
    let first = try await fixture.expireDefault(online: false)
    let reader = try await fixture.cold()
    defer { reader.close() }
    let store = try #require(reader.library.store)
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    let peer = try await fixture.manager()
    defer { peer.close() }
    let permit = try peer.permit()
    _ = try await client.check(first.document, permit: permit)
    await reader.restoreWindow(fixture.window)?.value
    let original = try #require(reader.savedUpdate)
    let previous = try #require(original.previousVersion)
    try #require(previous.id == first.revision && original.reuse == .connectionRequired)
    if evict {
        let usage = try await store.downloadUsage(permit: permit)
        try #require(usage.count == 3)
        let limit = try #require(DownloadLimit(bytes: (usage.bytes ?? 0) - 1))
        try await peer.setDownloadLimit(limit, reviewing: usage)
        #expect(try await store.downloadUsage(permit: permit).count == 2)
    } else {
        #expect(try await client.check(first.document, permit: permit) == .onlineOnly)
    }
    // Nothing from the original review remains actionable, even before
    // this window has finished looking up the new policy.
    #expect(reader.savedUpdate?.previousVersion == nil)
    try #require(reader.acceptSavedUpdate(previous) == nil)
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while reader.isOpening {
        guard .now < deadline else { throw TransportFailure.timedOut }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(reader.acceptSavedUpdate(original) == nil)
    #expect(reader.acceptSavedUpdate(previous, resolution: .previousPosition) == nil)
    if evict {
        #expect(reader.savedUpdate?.id == original.id && reader.savedUpdate?.previousVersion == nil)
    } else {
        #expect(reader.savedOnline != nil && reader.savedUpdate == nil)
    }
    #expect(reader.display.reading == nil && fixture.server.requests.count == (evict ? 3 : 4))
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func readerReconnectKeepsTheFailedUpdateBesideAnOfflineVersionThroughScheduleChanges(
    scope: Protection, evict: Bool
) async throws {
    let fixture = try await SavedReader(
        [
            .init(
                200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted)),
            .init(
                200, headers: ["Cache-Control": "no-cache", "ETag": "\"c\""],
                body: ReferenceManual.pdf(.deleted)),
            .init(404),
            .init(304, headers: ["Cache-Control": "no-cache"]),
        ], scope: scope, policy: "public")
    defer { fixture.close() }
    let first = try await fixture.expireDefault(online: false)
    let reader = try await fixture.cold()
    defer { reader.close() }
    let store = try #require(reader.library.store)
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    let peer = try await fixture.manager()
    defer { peer.close() }
    let permit = try peer.permit()
    _ = try await client.check(first.document, permit: permit)
    try await #require(reader.restoreWindow(fixture.window)).value
    let update = try #require(reader.savedUpdate)
    try #require(update.reuse == .connectionRequired && update.previousVersion?.id == first.revision)
    try await #require(reader.acceptSavedUpdate(update)).value
    try #require(reader.savedChange == .choose(.missing(section: nil)) && fixture.server.requests.count == 3)
    try await #require(reader.acceptSavedUpdate(update, resolution: .beginning)).value
    try #require(reader.problem == .publisher(.missing) && fixture.server.requests.count == 4)
    try #require(fixture.server.requests.last?.fields["if-none-match"] == "\"c\"")

    let routes = fixture.server.activity.routed
    for preference in [UpdatePreference.automatic, .manualOnly] {
        let prior = try #require(reader.savedUpdate)
        let previous = try #require(prior.previousVersion)
        try await store.setUpdates(preference, for: first.document, permit: permit)
        try await finishReinspection(reader)
        let current = try #require(reader.savedUpdate)
        let alternative = try #require(current.previousVersion)
        #expect(current.id == update.id && current.reuse == .connectionRequired)
        #expect(alternative.id == first.revision && alternative.isPreviousVersion)
        #expect(current.inspection != prior.inspection && reader.acceptSavedUpdate(prior) == nil)
        #expect(alternative.inspection != previous.inspection && reader.acceptSavedUpdate(previous) == nil)
        #expect(reader.problem == .publisher(.missing))
        #expect(reader.savedChange == .available && !reader.canRetry && reader.display.reading == nil)
        #expect(fixture.server.activity.routed == routes && fixture.server.requests.count == 4)
    }

    let current = try #require(reader.savedUpdate)
    if evict {
        let usage = try await store.downloadUsage(permit: permit)
        let limit = try #require(DownloadLimit(bytes: (usage.bytes ?? 0) - 1))
        try await peer.setDownloadLimit(limit, reviewing: usage)
    } else {
        // A successful validation can leave both choices unchanged.
        try #require(try await client.check(first.document, permit: permit) == .unchanged)
    }
    try await finishReinspection(reader)
    #expect(reader.problem == .publisher(.changed) && reader.acceptSavedUpdate(current) == nil)
    #expect(reader.savedUpdate?.id == update.id)
    #expect(reader.savedUpdate?.previousVersion?.id == (evict ? nil : first.revision))
    #expect(reader.display.reading == nil && fixture.server.requests.count == (evict ? 4 : 5))
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [LinkRemoval.Action.download, .link])
@MainActor
func readerReinspectionCannotRestoreWithdrawnChoices(
    scope: Protection, action: LinkRemoval.Action
) async throws {
    let fixture = try await SavedReader(
        [.init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted))], scope: scope)
    defer { fixture.close() }
    _ = try await fixture.save(check: true)
    let reader = try await fixture.cold()
    defer { reader.close() }
    let peer = try await fixture.manager()
    defer { peer.close() }
    let store = try #require(reader.library.store)
    await reader.restoreWindow(fixture.window)?.value
    let old = try #require(reader.savedUpdate)
    let cancelled = try #require(reader.reinspectSavedAvailability())
    if scope == .protected {
        reader.session.lock()
        try await reader.session.unlock()
    } else {
        reader.cancelOpen()
    }
    await cancelled.value
    #expect(reader.savedUpdate == nil && reader.savedChange == nil && !reader.isOpening)
    #expect(reader.acceptSavedUpdate(old) == nil && reader.reinspectSavedAvailability() == nil)
    await reader.restoreWindow(fixture.window)?.value
    let current = try #require(reader.savedUpdate)
    let entry = try #require(try await store.linkedItems(permit: peer.permit()).first)
    let removal = try await peer.reviewRemoval(action, of: entry, in: store)
    let first = try #require(reader.reinspectSavedAvailability())
    let latest = try #require(reader.reinspectSavedAvailability())
    try await peer.confirmRemoval(removal)
    await first.value
    await latest.value
    #expect(reader.savedUpdate == nil && reader.savedChange == nil && !reader.isOpening)
    #expect(reader.removedDestination == (action == .link))
    #expect(reader.problem == nil && reader.acceptSavedUpdate(current) == nil && reader.retry() == nil)
    #expect(reader.display.reading == nil && fixture.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [LinkRemoval.Action.download, .link])
@MainActor
func readerRemovalInvalidatesOnlyTheOldSavedUpdateAndItsRetainedButton(
    scope: Protection, action: LinkRemoval.Action
) async throws {
    let fixture = try await SavedReader(
        [.init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted))], scope: scope)
    defer { fixture.close() }
    let previous = try await fixture.save(check: true)
    let reader = try await fixture.cold()
    let manager = try await fixture.manager()
    defer {
        reader.close()
        manager.close()
    }
    let store = try #require(reader.library.store)
    await reader.loadRecentFiles()
    await reader.restoreWindow(fixture.window)?.value
    let stale = try #require(reader.savedUpdate)
    let entry = try #require(try await store.linkedItems(permit: manager.permit()).first)
    #expect(entry.id == previous.document)
    try await manager.confirmRemoval(manager.reviewRemoval(action, of: entry, in: store))
    #expect(reader.savedUpdate == nil && reader.savedChange == nil)
    #expect(reader.problem == nil && reader.reconnectHost == nil)
    #expect(reader.removedDestination == (action == .link))
    #expect(reader.library.linkedItems.isEmpty == (action == .link))
    let attempt = reader.acceptSavedUpdate(stale)
    #expect(attempt == nil)
    await attempt?.value
    #expect(fixture.server.requests.count == 2)
}

private enum CachedOpening: CaseIterable { case repeatedAddress, library, restoration }

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], CachedOpening.allCases)
@MainActor private func readerForgettingACachedLinkDuringOpeningWithdrawsTheRetry(
    scope: Protection, source: CachedOpening
) async throws {
    let fixture = try await SavedReader(
        [.init(200, body: ReferenceManual.pdf(.inserted))], scope: scope, policy: "public")
    defer { fixture.close() }
    let saved = try await fixture.save()
    let peer = try await fixture.manager()
    defer { peer.close() }
    let grant = try peer.permit()
    let eligibilityChecked = OSAllocatedUnfairLock(initialState: false)
    let store = LibraryStore(root: fixture.root, scope: scope) {
        eligibilityChecked.withLock { $0 = true }
        return Date()
    }
    let entry = try #require(try await store.linkedItems(permit: grant).first)
    let removal = try await peer.reviewRemoval(.link, of: entry, in: store)
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    let reader = ReaderWindow(session: try await fixture.manager(id: fixture.window), client: client)
    defer { reader.close() }

    // Let the store match the approved address and return its offline bytes.
    // Forget the link in another window before extraction can take a lease.
    let gate = ExtractionGate()
    defer { gate.release() }
    gate.close()
    eligibilityChecked.withLock { $0 = false }
    let opening: Task<Void, Never>
    switch source {
    case .repeatedAddress:
        let draft = try #require(reader.enterLink(fixture.address))
        opening = try #require(reader.submitLink(draft))
    case .library: opening = try #require(reader.reopenLinked(saved.document))
    case .restoration: opening = try #require(reader.restoreWindow(fixture.window))
    }
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while !eligibilityChecked.withLock({ $0 }) {
        guard .now < deadline else { throw TransportFailure.timedOut }
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(reader.isOpening && fixture.server.requests.count == 1)
    try await peer.confirmRemoval(removal)
    #expect(reader.openingHost == nil && !reader.isOpening)
    gate.release()
    await opening.value
    #expect(reader.removedDestination == (source == .restoration))
    #expect(reader.problem == nil && reader.reconnectHost == nil && !reader.canRetry)
    let retry = reader.retry()
    #expect(retry == nil)
    await retry?.value
    #expect(reader.display.reading == nil && fixture.server.requests.count == 1)
    #expect(try await store.linkedItems(permit: grant).isEmpty)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func readerProgressRetrySavesOnlyTheDisplayedFileAfterForgettingTheSubmittedURL(
    scope: Protection, sameStore: Bool
) async throws {
    try await retrySavedURLAfterFailedProgress(scope, forgetting: true, sameStore: sameStore)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func readerProgressRetryOpensTheSubmittedURLWhileItsSavedLinkSurvives(
    scope: Protection, needsValidation: Bool
) async throws {
    try await retrySavedURLAfterFailedProgress(scope, forgetting: false, needsValidation: needsValidation)
}

@MainActor private func retrySavedURLAfterFailedProgress(
    _ scope: Protection, forgetting: Bool, sameStore: Bool = true, needsValidation: Bool = false
) async throws {
    // A second successful response would let a stale approval register the forgotten link again.
    let response: LocalPublisher.Reply =
        needsValidation
        ? .init(304) : .init(200, headers: ["Cache-Control": "public"], body: ReferenceManual.pdf(.deleted))
    let fixture = try await SavedReader(
        [response], scope: scope, policy: needsValidation ? "no-cache" : "public")
    defer { fixture.close() }
    let saved = try await fixture.save()
    let files = FileManager.default
    let directory = files.temporaryDirectory.appending(component: UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    let file = directory.appending(component: "Gauge.pdf")
    try ReferenceManual.pdf(.inserted).write(to: file)
    let reader = try await fixture.cold(UUID())
    defer { reader.close() }
    let peer = try await fixture.manager()
    defer { peer.close() }
    let store = try #require(reader.library.store)
    let grant = try reader.session.permit()
    reader.checkFocus { true }
    await reader.openFile(file).value
    try await #require(reader.remember()).value
    let local = try #require(reader.rememberedDocument)
    try #require(local != saved.document && reader.display.reading?.anchor.page == 0)
    try #require(await reader.finishWrites())

    // Keep the PDF accessible. Fail only the page turn, then restore the
    // catalog before the reader approves the already registered address.
    let aside = directory.appending(component: "aside")
    try files.moveItem(at: fixture.root, to: aside)
    try Data([1]).write(to: fixture.root)
    try await reader.display.go(to: 2)
    try #require(await reader.display.progress.flush() == .failed)
    let position = try #require(reader.display.reading?.anchor)
    let focus = try #require(reader.display.focus?.id)
    try #require(position.page == 2 && reader.hasPendingWrites)
    try files.removeItem(at: fixture.root)
    try files.moveItem(at: aside, to: fixture.root)
    let prior = try #require(try await store.localItems(permit: grant).first)
    try #require(prior.id == local && prior.position?.page == 1)
    let source = try PublisherURL(fixture.address)
    try #require(try await store.linkedDocument(for: source, permit: grant) == saved.document)
    let access = try await store.item(saved.document, permit: grant)
    try #require(access.revision == saved.revision)
    try #require(access.reuse == (needsValidation ? .connectionRequired : .offline))

    let draft = try #require(reader.enterLink(fixture.address))
    try draft.choose(.manualOnly)
    try await #require(reader.submitLink(draft)).value
    try #require(reader.problem == .progress && reader.canRetry && reader.hasPendingWrites)
    try #require(reader.rememberedDocument == local && reader.display.focus?.id == focus)
    try #require(reader.submitLink(draft) == nil && reader.display.reading?.anchor == position)
    try #require(fixture.server.activity.routed == 1 && fixture.server.requests.count == 1)
    if forgetting {
        // A different store shares the catalog but has no window notifications.
        let writer = sameStore ? store : LibraryStore(root: fixture.root, scope: scope)
        let entry = try #require(try await writer.linkedItems(permit: peer.permit()).first)
        try #require(entry.id == saved.document)
        try await peer.confirmRemoval(peer.reviewRemoval(.link, of: entry, in: writer))
        try #require(try await store.linkedDocument(for: source, permit: grant) == nil)
        if !sameStore {
            // Failing to save again must preserve the edit without renewing
            // approval or treating unavailable storage as an unknown URL.
            try files.moveItem(at: fixture.root, to: aside)
            try Data([1]).write(to: fixture.root)
            try await #require(reader.retry()).value
            #expect(reader.problem == .progress && reader.hasPendingWrites)
            #expect(reader.display.reading?.anchor == position && fixture.server.activity.routed == 1)
            try files.removeItem(at: fixture.root)
            try files.moveItem(at: aside, to: fixture.root)
        }
    }

    #expect(reader.problem == .progress && reader.canRetry && reader.hasPendingWrites)
    try await #require(reader.retry()).value
    #expect(await reader.finishWrites())
    try reader.session.validate(grant)
    #expect(reader.problem == nil && !reader.canRetry && !reader.hasPendingWrites)
    #expect(fixture.server.activity.routed == (needsValidation ? 2 : 1))
    #expect(fixture.server.requests.count == (needsValidation ? 2 : 1))
    let shown = try #require(reader.display.reading)
    let registered = try await store.linkedDocument(for: source, permit: grant)
    if forgetting {
        #expect(reader.rememberedDocument == local && shown.anchor == position)
        #expect(reader.display.focus?.id == focus && reader.changes.isMonitoring)
        #expect(registered == nil)
    } else {
        #expect(shown.origin == .linked && shown.document == saved.document)
        #expect(shown.revision == saved.revision && shown.anchor == saved.anchor)
        #expect(registered == saved.document)
        if needsValidation { #expect(fixture.server.requests.last?.fields["if-none-match"] == "\"a\"") }
    }
    let reopened = try await peer.reopenLocal(local, from: store, using: LocalFiles())
    #expect(reopened.anchor == position)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func readerRemovalWithdrawsTheReconnectOfferForAForgottenURL(repeatedAddress: Bool) async throws {
    let fixture = try await SavedReader([.init(404)])
    defer { fixture.close() }
    let saved = try await fixture.save()
    let reader = try await fixture.cold()
    let manager = try await fixture.manager()
    defer {
        reader.close()
        manager.close()
    }
    let store = try #require(reader.library.store)
    if repeatedAddress {
        let input = try #require(reader.enterLink(fixture.address))
        await reader.submitLink(input)?.value
    } else {
        await reader.restoreWindow(fixture.window)?.value
    }
    #expect(reader.canRetry)
    #expect(reader.publisherRecoveryDocument == saved.document)
    let entry = try #require(try await store.linkedItems(permit: manager.permit()).first)
    try await manager.confirmRemoval(manager.reviewRemoval(.link, of: entry, in: store))
    #expect(reader.reconnectHost == nil && reader.problem == nil)
    #expect(!reader.canRetry)
    #expect(reader.removedDestination == !repeatedAddress)
    let retry = reader.retry()
    #expect(retry == nil)
    await retry?.value
    #expect(fixture.server.requests.count == (repeatedAddress ? 2 : 1))
}

@Test(.readerFixture)
func publisherOpeningReportsTheLibraryLimitSeparatelyFromDiskPressure() {
    #expect(PublisherProblem(StorageFailure.downloadLimit) == .downloadLimit)
    #expect(PublisherProblem(StorageFailure.downloadLimit) != .outOfSpace)
    #expect(PublisherProblem(StorageFailure.outOfSpace) == .outOfSpace)
    #expect(PublisherProblem(StorageFailure.unavailable) == .storage)
}

extension SavedReader {
    /// Accept B while it is fresh, then optionally receive online-only C.
    /// At the first recovery attempt, A is still eligible offline.
    func expireDefault(online: Bool) async throws -> ReadingSnapshot {
        clock.withLock { $0 = Date() }
        let first = try await save()
        let writer = try await cold()
        defer { writer.close() }
        await writer.restoreWindow(window)?.value
        await writer.link.inspect()?.value
        await writer.link.check()?.value
        let update = try #require(writer.versions.update)
        await writer.acceptUpdate(update)?.value
        try #require(writer.display.reading?.revision == update.id)
        try #require(await writer.finishWrites())
        if online {
            await writer.link.inspect()?.value
            await writer.link.check()?.value
            try #require(writer.link.onlineUpdate != nil)
        }
        clock.withLock { $0?.addTimeInterval(60) }
        return first
    }
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func readerReconnectOffersAnOfflineRollbackWithoutLosingAnOnlineUpdate(scope: Protection, online: Bool)
    async throws
{
    var replies: [LocalPublisher.Reply] = [
        .init(
            200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
            body: ReferenceManual.pdf(.inserted))
    ]
    if online {
        replies.append(
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.deleted)))
    }
    let fixture = try await SavedReader(replies, scope: scope, policy: "public")
    defer { fixture.close() }
    let original = try await fixture.expireDefault(online: online)
    let reader = try await fixture.cold()
    defer { reader.close() }
    await reader.restoreWindow(fixture.window)?.value
    let offer = try #require(reader.savedUpdate)
    #expect(offer.isPreviousVersion && offer.id == original.revision && reader.display.reading == nil)
    #expect((reader.savedOnline != nil) == online && reader.canRetry == !online)
    #expect(reader.postponeSavedUpdate(offer) == nil)
    if scope == .protected {
        reader.session.lock()
        #expect(reader.savedUpdate == nil && reader.savedOnline == nil && reader.reconnectHost == nil)
        try await reader.session.unlock()
        await reader.restoreWindow(fixture.window)?.value
        #expect(reader.acceptSavedUpdate(offer) == nil)
    }
    let current = try #require(reader.savedUpdate)
    await reader.acceptSavedUpdate(current)?.value
    guard case .choose = reader.savedChange else {
        Issue.record("Missing passage choice for an expired copy without quoted text")
        return
    }
    #expect(reader.display.reading == nil)
    await reader.acceptSavedUpdate(current, resolution: .beginning)?.value
    #expect(reader.display.reading?.revision == original.revision && reader.problem == nil)
    await reader.link.inspect()?.value
    #expect((reader.link.onlineUpdate != nil) == online)
    #expect(fixture.server.requests.count == (online ? 3 : 2))
    let fresh = try await fixture.cold(UUID())
    defer { fresh.close() }
    await fresh.reopenLinked(original.document)?.value
    #expect(fresh.display.reading?.revision == original.revision)
    #expect(fixture.server.requests.count == (online ? 3 : 2))
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func libraryRecoveryOffersLocalRetryAfterAPeerRollsBackDespiteAPendingUpdate(
    scope: Protection, online: Bool
) async throws {
    let fixture = try await SavedReader(
        [
            .init(
                200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted)),
            .init(
                200, headers: ["Cache-Control": online ? "no-store" : "no-cache", "ETag": "\"c\""],
                body: ReferenceManual.pdf(.deleted)),
        ],
        scope: scope, policy: "public")
    defer { fixture.close() }
    let first = try await fixture.expireDefault(online: false)
    let reader = try await fixture.cold(UUID())
    defer { reader.close() }
    let store = try #require(reader.library.store)
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    let peer = try await fixture.manager()
    defer { peer.close() }
    _ = try await client.check(first.document, permit: peer.permit())
    await reader.reopenLinked(first.document)?.value
    let original = try #require(reader.savedUpdate)
    try #require((original.previousVersion ?? original).id == first.revision)
    try #require((reader.savedOnline != nil) == online)
    let restored = try await fixture.cold()
    defer { restored.close() }
    await restored.restoreWindow(fixture.window)?.value
    try #require(restored.savedUpdate != nil)
    let review = try #require(
        try await peer.reviewSavedUpdate(first.document, in: store, includingPrevious: true))
    try await peer.acceptSavedUpdate(review.previousVersion ?? review, resolution: .beginning)
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while reader.isOpening || restored.isOpening {
        guard .now < deadline else { throw TransportFailure.timedOut }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(reader.acceptSavedUpdate(original) == nil)
    #expect(reader.savedUpdate == nil && reader.savedOnline == nil && reader.savedChange == nil)
    #expect(reader.problem == .savedAccessChanged && reader.canRetry && reader.display.reading == nil)
    // The restored window still targets B. Moving to the new Library
    // default in that window requires an explicit version choice.
    let pending = try #require(restored.savedUpdate)
    #expect((pending.previousVersion ?? pending).id == first.revision && restored.display.reading == nil)
    try #require(fixture.server.requests.count == 3)
    await reader.retry()?.value
    #expect(reader.display.reading?.revision == first.revision && reader.problem == nil)
    await reader.link.inspect()?.value
    #expect((reader.link.onlineUpdate != nil) == online)
    if !online { #expect(reader.versions.update?.id == original.id) }
    #expect(fixture.server.requests.count == 3)
}

@Test(.readerFixture, arguments: [true, false]) @MainActor
func readerReconnectAllowsAPublisherRequestOnlyFromTheCurrentOffer(online: Bool) async throws {
    var replies: [LocalPublisher.Reply] = [
        .init(
            200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
            body: ReferenceManual.pdf(.inserted))
    ]
    if online {
        let response = LocalPublisher.Reply(
            200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.deleted))
        replies += [response, response]
    } else {
        replies.append(.init(304))
    }
    let fixture = try await SavedReader(replies, policy: "public")
    defer { fixture.close() }
    let first = try await fixture.expireDefault(online: online)
    let reader = try await fixture.cold()
    defer { reader.close() }
    await reader.restoreWindow(fixture.window)?.value
    let cancelled = try #require(reader.savedUpdate)
    let oldOnline = reader.savedOnline
    reader.cancelSavedUpdate(cancelled)
    #expect(reader.savedUpdate == nil && reader.savedOnline == nil && reader.problem == nil)
    await reader.restoreWindow(fixture.window)?.value
    #expect(reader.reconnectInstead(of: cancelled) == nil)
    if let oldOnline { #expect(reader.acceptOnline(oldOnline) == nil) }
    #expect(fixture.server.requests.count == (online ? 3 : 2))
    if online {
        let offer = try #require(reader.savedOnline)
        await reader.acceptOnline(offer)?.value
    } else {
        let offer = try #require(reader.savedUpdate)
        await reader.reconnectInstead(of: offer)?.value
    }
    let opened = try #require(reader.display.reading)
    #expect(opened.revision != first.revision && opened.origin == (online ? .onlineOnly : .linked))
    #expect(fixture.server.requests.count == (online ? 4 : 3))
}

@MainActor private func finishReinspection(_ reader: ReaderWindow) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while reader.isOpening {
        guard .now < deadline else { throw TransportFailure.timedOut }
        try await Task.sleep(for: .milliseconds(5))
    }
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func readerReconnectKeepsTheOfflineChoiceAfterAFailedPublisherRequest(scope: Protection, online: Bool)
    async throws
{
    var replies: [LocalPublisher.Reply] = [
        .init(
            200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
            body: ReferenceManual.pdf(.inserted))
    ]
    if online {
        replies.append(
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.deleted)))
    }
    replies.append(.init(404))
    let fixture = try await SavedReader(replies, scope: scope, policy: "public")
    defer { fixture.close() }
    let first = try await fixture.expireDefault(online: online)
    let fresh = try await fixture.cold(UUID())
    defer { fresh.close() }
    await fresh.reopenLinked(first.document)?.value
    let before = try #require(fresh.savedUpdate)
    #expect(before.id == first.revision && fixture.server.requests.count == replies.count)
    if online {
        let request = try #require(fresh.savedOnline)
        await fresh.acceptOnline(request)?.value
    } else {
        await fresh.reconnectInstead(of: before)?.value
    }
    #expect(fresh.display.reading == nil && fresh.problem == .publisher(.missing))
    #expect(fresh.acceptSavedUpdate(before) == nil)
    let store = try #require(fresh.library.store)
    let peer = try await fixture.manager()
    defer { peer.close() }
    let routes = fixture.server.activity.routed
    for preference in [UpdatePreference.automatic, .manualOnly] {
        let prior = try #require(fresh.savedUpdate)
        let priorOnline = fresh.savedOnline
        try await store.setUpdates(preference, for: first.document, permit: peer.permit())
        try await finishReinspection(fresh)
        let current = try #require(fresh.savedUpdate)
        #expect(current.inspection != prior.inspection && fresh.acceptSavedUpdate(prior) == nil)
        if let priorOnline { #expect(fresh.acceptOnline(priorOnline) == nil) }
        #expect(current.id == first.revision && current.isPreviousVersion && fresh.savedChange == .available)
        #expect((fresh.savedOnline != nil) == online && fresh.canRetry == !online)
        #expect(fresh.problem == .publisher(.missing))
        #expect(fresh.reconnectHost == "manuals.example.com" && fixture.server.activity.routed == routes)
        #expect(fresh.display.reading == nil && fixture.server.requests.count == replies.count + 1)
    }
    let alternative = try #require(fresh.savedUpdate)
    #expect(alternative.id == first.revision && alternative.isPreviousVersion)
    await fresh.acceptSavedUpdate(alternative)?.value
    if case .choose = fresh.savedChange {
        await fresh.acceptSavedUpdate(alternative, resolution: .beginning)?.value
    }
    #expect(fresh.display.reading?.revision == first.revision)
    #expect(fixture.server.requests.count == replies.count + 1)
}

@Test(.readerFixture, arguments: [true, false]) @MainActor
func readerReconnectRetiresTheFailureAfterAPeerRestoresAccessOrReplacesTheOnlineOffer(online: Bool)
    async throws
{
    var replies: [LocalPublisher.Reply] = [
        .init(
            200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
            body: ReferenceManual.pdf(.inserted))
    ]
    if online { replies.append(.init(304, headers: ["Cache-Control": "no-store"])) }
    replies.append(.init(404))
    replies.append(
        online
            ? .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.duplicated))
            : .init(304, headers: ["Cache-Control": "public"]))
    let fixture = try await SavedReader(replies, policy: "public")
    defer { fixture.close() }
    let first = try await fixture.expireDefault(online: false)
    let reader = try await fixture.cold()
    defer { reader.close() }
    let store = try #require(reader.library.store)
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    let peer = try await fixture.manager()
    defer { peer.close() }
    if online { try #require(try await client.check(first.document, permit: peer.permit()) == .onlineOnly) }
    try await #require(reader.restoreWindow(fixture.window)).value
    if online {
        let offer = try #require(reader.savedOnline)
        try await #require(reader.acceptOnline(offer)).value
    } else {
        let offer = try #require(reader.savedUpdate)
        try await #require(reader.reconnectInstead(of: offer)).value
    }
    let previous = try #require(reader.savedUpdate)
    try #require(previous.id == first.revision && reader.problem == .publisher(.missing))
    try await store.setUpdates(.automatic, for: first.document, permit: peer.permit())
    try await finishReinspection(reader)
    let current = try #require(reader.savedUpdate)
    let oldOnline = reader.savedOnline
    #expect(current.id == first.revision && reader.problem == .publisher(.missing))
    #expect(current.inspection != previous.inspection && fixture.server.requests.count == replies.count)

    _ = try await client.check(first.document, permit: peer.permit())
    try await finishReinspection(reader)
    #expect(reader.acceptSavedUpdate(current) == nil && reader.display.reading == nil)
    if online {
        // The previous revision is unchanged, but the online decision is new.
        let old = try #require(oldOnline)
        #expect(reader.acceptOnline(old) == nil && reader.savedOnline != nil)
        #expect(reader.savedUpdate?.id == first.revision && reader.problem == .publisher(.restricted))
    } else {
        #expect(reader.savedUpdate == nil && reader.savedOnline == nil && reader.canRetry)
        #expect(reader.problem == .savedAccessChanged)
    }
    #expect(fixture.server.requests.count == replies.count + 1)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func standaloneReconnectFollowsRestoredAccessWithoutChoosingForTheReader(
    scope: Protection, restoring: Bool
) async throws {
    let fixture = try await SavedReader(
        [.init(304, headers: ["Cache-Control": "public"])], scope: scope)
    defer { fixture.close() }
    let saved = try await fixture.save()
    let reader = try await fixture.cold(restoring ? fixture.window : UUID())
    defer { reader.close() }
    if restoring {
        try await #require(reader.restoreWindow(fixture.window)).value
    } else {
        await reader.checkLibrary()
        let entry = try #require(reader.library.linkedItems.first)
        try await #require(reader.openEntry(entry)).value
    }
    try #require(reader.problem == .publisher(.restricted) && reader.canRetry)
    try #require(reader.savedUpdate == nil && reader.savedOnline == nil && fixture.server.requests.count == 1)
    let store = try #require(reader.library.store)
    let peer = try await fixture.manager()
    defer { peer.close() }
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    _ = try await client.check(saved.document, permit: peer.permit())
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while reader.isOpening {
        guard .now < deadline else { throw TransportFailure.timedOut }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(reader.problem == .savedAccessChanged && reader.canRetry)
    #expect(reader.publisherRecoveryDocument == nil && reader.display.reading == nil)
    #expect(reader.savedUpdate == nil && reader.savedOnline == nil)
    try #require(fixture.server.requests.count == 2)
    try await #require(reader.recoveryActions.retry()).value
    #expect(reader.display.reading?.revision == saved.revision)
    #expect(reader.display.reading?.anchor == saved.anchor)
    #expect(reader.problem == nil && reader.reconnectHost == nil && !reader.canRetry)
    #expect(fixture.server.requests.count == 2)
}

private enum RetryWindow: CaseIterable { case ordinary, protected, reauthorized }

@Test(.readerFixture, arguments: RetryWindow.allCases, [false, true]) @MainActor
private func retainedLocalRetryCannotAuthorizeReconnect(window: RetryWindow, restoring: Bool) async throws {
    let fixture = try await SavedReader(
        [
            .init(304, headers: ["Cache-Control": "public"]),
            .init(304, headers: ["Cache-Control": "no-cache"]),
            .init(304),
        ], scope: window == .ordinary ? .ordinary : .protected)
    defer { fixture.close() }
    let saved = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    let store = try #require(reader.library.store)
    let peer = try await fixture.manager()
    defer { peer.close() }
    let client = LinkedLibrary(store: store, route: fixture.server.route)

    func openSaved() async throws {
        if restoring {
            try await #require(reader.restoreWindow(fixture.window)).value
        } else {
            await reader.checkLibrary()
            let entry = try #require(reader.library.linkedItems.first)
            try await #require(reader.openEntry(entry)).value
        }
    }

    try await openSaved()
    try #require(reader.problem == .publisher(.restricted) && reader.canRetry)
    let originalReconnect = reader.recoveryActions.retry
    _ = try await client.check(saved.document, permit: peer.permit())
    try await finishReinspection(reader)
    try #require(reader.problem == .savedAccessChanged && reader.canRetry)
    #expect(reader.publisherRecoveryDocument == nil && reader.display.reading == nil)
    try #require(fixture.server.requests.count == 2)
    let localRetry = reader.recoveryActions.retry
    if window == .reauthorized {
        reader.session.lock()
        #expect(localRetry() == nil && !reader.canRetry)
        try await reader.session.unlock()
    }

    _ = try await client.check(saved.document, permit: peer.permit())
    try await finishReinspection(reader)
    if window == .reauthorized { try await openSaved() }
    try #require(reader.problem == .publisher(.restricted) && reader.canRetry)
    try #require(reader.publisherRecoveryDocument == saved.document && fixture.server.requests.count == 3)
    let routes = fixture.server.activity.routed
    for retained in [localRetry, originalReconnect] {
        let task = retained()
        #expect(task == nil && !reader.isOpening)
        await task?.value
        #expect(reader.display.reading == nil && reader.problem == .publisher(.restricted))
        #expect(fixture.server.activity.routed == routes && fixture.server.requests.count == 3)
    }
    let dismissed = reader.recoveryActions
    dismissed.current?.dismissProblem()
    #expect(reader.retry() == nil && fixture.server.requests.count == 3)
    try await openSaved()
    #expect(dismissed.retry() == nil && !reader.isOpening)
    try await #require(reader.recoveryActions.retry()).value
    #expect(reader.display.reading?.anchor == saved.anchor && reader.problem == nil)
    #expect(fixture.server.requests.count == 4)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerReconnectDoesNotReplayTryAgainAfterAnIdenticalFailure(scope: Protection) async throws {
    let fixture = try await SavedReader([.init(404), .init(404), .init(304)], scope: scope)
    defer { fixture.close() }
    let saved = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    try await #require(reader.restoreWindow(fixture.window)).value
    try await #require(reader.recoveryActions.retry()).value
    try #require(reader.problem == .publisher(.missing) && reader.canRetry)
    let retained = reader.recoveryActions.retry
    try await #require(retained()).value
    try #require(reader.problem == .publisher(.missing) && reader.canRetry)
    try #require(fixture.server.requests.count == 3)
    let routes = fixture.server.activity.routed
    let task = retained()
    #expect(task == nil && !reader.isOpening)
    await task?.value
    #expect(reader.display.reading == nil && reader.problem == .publisher(.missing))
    #expect(fixture.server.activity.routed == routes && fixture.server.requests.count == 3)
    try await #require(reader.recoveryActions.retry()).value
    #expect(reader.display.reading?.anchor == saved.anchor && reader.problem == nil)
    #expect(fixture.server.requests.count == 4)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func standaloneRecoveryRenewsConsentWithoutLosingAPublisherFailure(scope: Protection, online: Bool)
    async throws
{
    let response: LocalPublisher.Reply =
        online
        ? .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.original))
        : .init(304)
    let fixture = try await SavedReader(
        [.init(304, headers: ["Cache-Control": online ? "no-store" : "no-cache"]), .init(404), response],
        scope: scope)
    defer { fixture.close() }
    let saved = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    let store = try #require(reader.library.store)
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    let peer = try await fixture.manager()
    defer { peer.close() }
    try await #require(reader.restoreWindow(fixture.window)).value
    try #require(reader.problem == .publisher(.restricted) && reader.canRetry)
    let original = reader.recoveryActions
    _ = try await client.check(saved.document, permit: peer.permit())
    try await finishReinspection(reader)
    try #require(reader.problem == .publisher(.restricted) && (reader.savedOnline != nil) == online)
    #expect(original.retry() == nil && !reader.isOpening && fixture.server.requests.count == 2)
    let beforeMove = reader.recoveryActions
    try #require(beforeMove.current === reader)
    reader.readingOrderChanged(saved.document)
    #expect(beforeMove.current == nil && reader.publisherRecoveryDocument == saved.document)
    if online {
        let offer = try #require(reader.savedOnline)
        try await #require(reader.recoveryActions.current?.acceptOnline(offer)).value
    } else {
        try await #require(reader.recoveryActions.retry()).value
    }
    try #require(reader.problem == .publisher(.missing) && reader.canRetry)
    let routes = fixture.server.activity.routed
    for preference in [UpdatePreference.automatic, .manualOnly] {
        let retained = reader.recoveryActions
        try await store.setUpdates(preference, for: saved.document, permit: peer.permit())
        try await finishReinspection(reader)
        try #require(reader.problem == .publisher(.missing) && reader.canRetry)
        #expect(reader.publisherRecoveryDocument == saved.document && reader.savedOnline == nil)
        let stale = retained.retry()
        #expect(stale == nil && !reader.isOpening)
        await stale?.value
        #expect(fixture.server.activity.routed == routes && fixture.server.requests.count == 3)
    }
    try await #require(reader.recoveryActions.retry()).value
    #expect(reader.display.reading?.origin == (online ? .onlineOnly : .linked) && reader.problem == nil)
    #expect(fixture.server.requests.count == 4)
}

private enum RetryOpening: CaseIterable { case repeatedAddress, selected, library, restoration }

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], RetryOpening.allCases)
@MainActor private func readerRetryCannotRedownloadAfterRemovalInAnotherStore(
    scope: Protection, source: RetryOpening
) async throws {
    let response = LocalPublisher.Reply(
        200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original))
    let fixture = try await SavedReader([.init(404), response], scope: scope)
    defer { fixture.close() }
    let saved = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    switch source {
    case .repeatedAddress:
        let address = try #require(reader.enterLink(fixture.address))
        try await #require(reader.submitLink(address)).value
    case .selected:
        try await #require(reader.reopenLinked(saved.document)).value
    case .library:
        await reader.checkLibrary()
        let entry = try #require(reader.library.linkedItems.first)
        try await #require(reader.openEntry(entry)).value
        try await #require(reader.retry()).value
    case .restoration:
        try await #require(reader.restoreWindow(fixture.window)).value
        try await #require(reader.retry()).value
    }
    try #require(reader.canRetry && reader.problem == .publisher(.missing))
    try #require(reader.reconnectHost == "manuals.example.com" && fixture.server.requests.count == 2)

    // A separate store shares the catalog, without a shared UI notification.
    let peer = try await fixture.manager()
    defer { peer.close() }
    let store = LibraryStore(root: fixture.root, scope: scope)
    let grant = try peer.permit()
    let row = try #require(try await store.linkedItems(permit: grant).first)
    try await peer.confirmRemoval(peer.reviewRemoval(.download, of: row, in: store))
    try #require(try await store.item(saved.document, permit: grant).byteCount == 0)
    await reader.retry()?.value
    #expect(reader.display.reading == nil && !reader.canRetry)
    #expect(fixture.server.requests.count == 2)
    #expect(try await store.item(saved.document, permit: grant).byteCount == 0)

    // The new explicit decision must still be able to restore the download.
    try await #require(reader.reopenLinked(saved.document)).value
    #expect(reader.display.reading?.revision == saved.revision)
    #expect(fixture.server.requests.count == 3)
    #expect(try await store.item(saved.document, permit: grant).byteCount > 0)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func readerReconnectOfferCannotOpenAReplacementDownload(restored: Bool) async throws {
    let response = LocalPublisher.Reply(200, body: ReferenceManual.pdf(.original))
    let fixture = try await SavedReader([response])
    defer { fixture.close() }
    let saved = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    try await #require(reader.restoreWindow(fixture.window)).value
    try #require(reader.canRetry && reader.publisherRecoveryDocument == saved.document)
    let peer = try await fixture.manager()
    defer { peer.close() }
    let store = LibraryStore(root: fixture.root, scope: fixture.scope)
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    let row = try #require(try await store.linkedItems(permit: peer.permit()).first)
    try await peer.confirmRemoval(peer.reviewRemoval(.download, of: row, in: store))
    if restored {
        let opened = try await peer.openLinked(saved.document, using: client)
        try #require(opened.revision == saved.revision)
    }
    let count = restored ? 2 : 1
    try #require(fixture.server.requests.count == count)
    await reader.retry()?.value
    #expect(reader.display.reading == nil && !reader.canRetry)
    #expect(fixture.server.requests.count == count)
}

@Test(.readerFixture, arguments: [RetryOpening.selected, .library]) @MainActor
private func readerProgressRetryCannotReplaceARemovedDownload(source: RetryOpening) async throws {
    let fixture = try await SavedReader([.init(200, body: ReferenceManual.pdf(.original))])
    defer { fixture.close() }
    let saved = try await fixture.save()
    let files = FileManager.default
    let directory = files.temporaryDirectory.appending(component: UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    let local = directory.appending(component: "Gauge.pdf")
    try ReferenceManual.pdf(.inserted).write(to: local)
    let reader = try await fixture.cold(UUID())
    defer { reader.close() }
    reader.checkFocus { true }
    await reader.openFile(local).value
    try await #require(reader.remember()).value
    let origin = try #require(reader.rememberedDocument)
    try #require(await reader.finishWrites())
    await reader.checkLibrary()
    let entry = try #require(reader.library.linkedItems.first)

    // Fail only the page turn. The requested PDF has not started opening
    // when the reader sees the progress error and another store removes it.
    let aside = directory.appending(component: "aside")
    try files.moveItem(at: fixture.root, to: aside)
    try Data([1]).write(to: fixture.root)
    try await reader.display.go(to: 2)
    try #require(await reader.display.progress.flush() == .failed)
    let position = try #require(reader.display.reading?.anchor)
    try files.removeItem(at: fixture.root)
    try files.moveItem(at: aside, to: fixture.root)
    if source == .selected {
        try await #require(reader.openRecent(.link(entry))).value
    } else {
        reader.showLibrary()
        let token = try #require(reader.libraryID)
        try await #require(reader.openEntry(entry, from: token)).value
    }
    try #require(reader.problem == .progress && reader.canRetry && reader.hasPendingWrites)
    let peer = try await fixture.manager()
    defer { peer.close() }
    let store = LibraryStore(root: fixture.root, scope: fixture.scope)
    let row = try #require(try await store.linkedItems(permit: peer.permit()).first)
    try await peer.confirmRemoval(peer.reviewRemoval(.download, of: row, in: store))
    try await #require(reader.retry()).value
    #expect(await reader.finishWrites())
    #expect(reader.problem == nil && !reader.canRetry && reader.rememberedDocument == origin)
    #expect(reader.display.reading?.anchor == position && fixture.server.requests.count == 1)
    #expect(try await store.item(saved.document, permit: peer.permit()).byteCount == 0)
    let reopened = try await peer.reopenLocal(origin, from: store, using: LocalFiles())
    #expect(reopened.anchor == position)
}

@Test(
    .readerFixture, arguments: [Protection.ordinary, .protected],
    [StorageCheckpoint.willCommitActivation, .committedActivation])
@MainActor
func cancellingAnOfflineRollbackRespectsTheCommit(scope: Protection, stop: StorageCheckpoint) async throws {
    let fixture = try await SavedReader(
        [
            .init(
                200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted))
        ], scope: scope, policy: "public")
    defer { fixture.close() }
    let previous = try await fixture.expireDefault(online: false)
    let paused = OSAllocatedUnfairLock(initialState: false)
    let release = DispatchSemaphore(value: 0)
    let store = LibraryStore(
        root: fixture.root, scope: scope,
        now: { [clock = fixture.clock] in clock.withLock { $0 ?? Date() } },
        checkpoint: { step in
            guard step == stop else { return }
            paused.withLock { $0 = true }
            #expect(release.wait(timeout: .now() + 6) == .success)
        })
    let session = try await fixture.manager(id: fixture.window)
    let reader = ReaderWindow(
        session: session, client: LinkedLibrary(store: store, route: fixture.server.route))
    defer { reader.close() }
    let expired = try await store.item(previous.document, permit: session.permit())
    try await #require(reader.restoreWindow(fixture.window)).value
    let choice = try #require(reader.savedUpdate)
    try #require(choice.isPreviousVersion && choice.id == previous.revision && choice.hasPreviousPosition)
    let work = try #require(reader.acceptSavedUpdate(choice, resolution: .previousPosition))
    defer { release.signal() }
    let deadline = ContinuousClock.now.advanced(by: .seconds(4))
    while !paused.withLock({ $0 }) {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(reader.isOpening && reader.display.reading == nil)
    reader.cancelOpen()
    release.signal()
    await work.value
    #expect(!reader.isOpening && reader.problem == nil)
    let committed = stop == .committedActivation
    let current = try await store.item(previous.document, permit: session.permit())
    #expect(current.revision == (committed ? previous.revision : expired.revision))
    #expect(reader.display.reading?.revision == (committed ? previous.revision : nil))
    let next = try await fixture.cold()
    defer { next.close() }
    try await #require(next.restoreWindow(fixture.window)).value
    #expect(next.display.reading?.revision == (committed ? previous.revision : nil))
    #expect(next.savedUpdate?.id == (committed ? nil : previous.revision))
    #expect(fixture.server.requests.count == 2)
}
