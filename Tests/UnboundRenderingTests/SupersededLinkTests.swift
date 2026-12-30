import Foundation
import Testing
import UnboundCore
import os

@testable import UnboundFixtures
@testable import UnboundRendering

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func supersededOnlineOpeningRetriesTheNewlyReadableCopyLocally(scope: Protection, restoring: Bool)
    async throws
{
    let fixture = try await SavedReader(
        [
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.inserted)),
            .init(200, headers: ["Cache-Control": "public"], body: ReferenceManual.pdf(.original)),
        ], scope: scope)
    defer { fixture.close() }
    let first = try await fixture.save(check: true)
    let reader = try await fixture.cold(restoring ? fixture.window : UUID())
    defer { reader.close() }
    if restoring {
        await reader.restoreWindow(fixture.window)?.value
    } else {
        await reader.reopenLinked(first.document)?.value
    }
    let online = try #require(reader.savedOnline)
    try #require(reader.display.reading == nil && fixture.server.requests.count == 2)
    try await #require(reader.acceptOnline(online)).value
    #expect(reader.savedOnline == nil && reader.savedUpdate == nil && reader.acceptOnline(online) == nil)
    #expect(reader.display.reading == nil && reader.problem == .savedAccessChanged && reader.canRetry)
    try #require(fixture.server.requests.count == 3)
    try await #require(reader.retry()).value
    #expect(reader.display.reading?.revision == first.revision && reader.problem == nil)
    #expect(reader.display.reading?.anchor == first.anchor && !reader.canRetry)
    #expect(fixture.server.requests.count == 3)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func supersededOnlineOpeningAsksToReconnectIfTheSavedCopyNeedsValidation(scope: Protection, restoring: Bool)
    async throws
{
    let fixture = try await SavedReader(
        [
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.inserted)),
            .init(
                200, headers: ["Cache-Control": "no-cache", "ETag": "\"renewed\""],
                body: ReferenceManual.pdf(.original)),
            .init(304),
        ], scope: scope)
    defer { fixture.close() }
    let first = try await fixture.save(check: true)
    let reader = try await fixture.cold(restoring ? fixture.window : UUID())
    defer { reader.close() }
    if restoring {
        await reader.restoreWindow(fixture.window)?.value
    } else {
        await reader.reopenLinked(first.document)?.value
    }
    let online = try #require(reader.savedOnline)
    try await #require(reader.acceptOnline(online)).value
    #expect(reader.savedOnline == nil && reader.savedUpdate == nil && reader.acceptOnline(online) == nil)
    #expect(reader.display.reading == nil && reader.canRetry && reader.problem == .publisher(.restricted))
    #expect(reader.reconnectHost == "manuals.example.com")
    try #require(fixture.server.requests.count == 3)
    try await #require(reader.retry()).value
    #expect(
        reader.display.reading?.revision == first.revision && reader.display.reading?.anchor == first.anchor)
    #expect(reader.problem == nil && !reader.canRetry)
    #expect(
        fixture.server.requests.count == 4
            && fixture.server.requests.last?.fields["if-none-match"] == "\"renewed\"")
}

private enum SavedOpen: Sendable {
    case direct, library, restored, restoredAfterClockCorrection
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func savedVerificationThatLosesItsDefaultOffersTheCorrectLocalRetry(
    scope: Protection, restoring: Bool
) async throws {
    try await checkSavedVerificationDuringPeerRollback(
        scope: scope, source: restoring ? .restored : .direct, withdrawsUpdate: false)
}

@Test(
    .readerFixture, arguments: [Protection.ordinary, .protected],
    [SavedOpen.library, .restored, .restoredAfterClockCorrection])
@MainActor private func withdrawnSavedUpdateDuringPeerRollbackKeepsTheOfflineChoice(
    scope: Protection, source: SavedOpen
) async throws {
    try await checkSavedVerificationDuringPeerRollback(
        scope: scope, source: source, withdrawsUpdate: true)
}

@MainActor private func checkSavedVerificationDuringPeerRollback(
    scope: Protection, source: SavedOpen, withdrawsUpdate: Bool
) async throws {
    let fixture = try await SavedReader(
        [
            .init(
                200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted)),
            .init(
                200, headers: ["Cache-Control": "no-cache", "ETag": "\"c\""],
                body: ReferenceManual.pdf(.deleted)),
            .init(304, headers: withdrawsUpdate ? ["Cache-Control": "no-store"] : [:]),
        ], scope: scope, policy: "public")
    defer { fixture.close() }
    let first = try await fixture.expireDefault(online: false)
    let store = LibraryStore(
        root: fixture.root, scope: scope, now: { [clock = fixture.clock] in clock.withLock { $0 ?? Date() } })
    let peer = try await fixture.manager()
    defer { peer.close() }
    let expired = try await store.item(first.document, permit: peer.permit())
    try #require(expired.revision != first.revision && expired.reuse == .connectionRequired)
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    _ = try await client.check(first.document, permit: peer.permit())
    let review = try #require(
        try await peer.reviewSavedUpdate(first.document, in: store, includingPrevious: true))
    let previous = try #require(review.previousVersion)
    try #require(previous.id == first.revision)
    let restoring = source == .restored || source == .restoredAfterClockCorrection
    let session = try await fixture.manager(id: restoring ? fixture.window : UUID())
    let route = InterleavedValidation(base: fixture.server.route)
    let reader = ReaderWindow(session: session, client: LinkedLibrary(store: store, route: route))
    defer {
        route.gate.continuation.finish()
        reader.close()
    }
    switch source {
    case .restored, .restoredAfterClockCorrection:
        try await #require(reader.restoreWindow(fixture.window)).value
    case .library:
        await reader.checkLibrary()
        reader.showLibrary()
        let token = try #require(reader.libraryID)
        let entry = try #require(reader.library.linkedItems.first)
        try await #require(reader.openEntry(entry, from: token)).value
    case .direct:
        try await #require(reader.reopenLinked(first.document)).value
    }
    let update = try #require(reader.savedUpdate)
    let alternative = try #require(update.previousVersion)
    try #require(update.reuse == .connectionRequired && alternative.id == first.revision)
    try await #require(reader.acceptSavedUpdate(update)).value
    try #require(reader.savedChange == .choose(.missing(section: nil)))
    let checking = try #require(reader.acceptSavedUpdate(update, resolution: .beginning))
    try await route.waitForReservation()
    // Validation has reserved C. Another window chooses A before the 304.
    try await peer.acceptSavedUpdate(previous, resolution: .beginning)
    if source == .restoredAfterClockCorrection {
        // B is back within its own 30-second lifetime. A remains the Library default.
        fixture.clock.withLock { $0 = expired.verifiedAt.addingTimeInterval(15) }
    }
    try #require(reader.isOpening && fixture.server.requests.count == 3)
    route.gate.continuation.finish()
    await checking.value
    try #require(
        fixture.server.requests.count == 4 && fixture.server.requests.last?.fields["if-none-match"] == "\"c\""
    )
    #expect(reader.display.reading == nil && reader.acceptSavedUpdate(update) == nil)
    #expect(reader.acceptSavedUpdate(alternative) == nil)
    #expect(throws: ReadingError.empty) { _ = try session.perform(.inspect) }
    if source == .restored {
        // This restored window still targets B, so the change requires a choice.
        let fresh = try #require(reader.savedUpdate)
        if withdrawsUpdate {
            #expect(fresh.id == first.revision && fresh.isPreviousVersion && fresh.reuse == .offline)
            #expect(reader.savedChange == .available && !reader.canRetry)
            #expect(reader.savedOnline?.document == first.document)
            try await #require(reader.acceptSavedUpdate(fresh, resolution: .previousPosition)).value
            #expect(reader.display.reading?.revision == first.revision)
            #expect(reader.display.reading?.anchor == first.anchor)
        } else {
            #expect(fresh.id == update.id && fresh.previousVersion?.id == first.revision)
        }
    } else {
        #expect(reader.savedOnline == nil)
        #expect(reader.savedChange == nil && reader.savedUpdate == nil)
        #expect(reader.problem == .savedAccessChanged && reader.canRetry)
        try await #require(reader.retry()).value
        let expected = restoring ? expired.revision : first.revision
        #expect(reader.display.reading?.revision == expected && reader.problem == nil)
        await reader.link.inspect()?.value
        if withdrawsUpdate {
            #expect(reader.versions.update == nil && reader.link.onlineUpdate?.document == first.document)
        } else {
            #expect(reader.versions.update?.id == update.id)
        }
    }
    let current = try await store.item(first.document, permit: peer.permit())
    #expect(current.revision == first.revision && current.publisher == update.id)
    #expect(current.hasOnlineUpdate == withdrawsUpdate)
    #expect(fixture.server.requests.count == 4 && fixture.server.activity.routed == 4)
}

private enum RollbackReply: CaseIterable, Sendable {
    case validatesB, returnsA, withdrawsB

    var response: LocalPublisher.Reply {
        switch self {
        case .validatesB: .init(304, headers: ["Cache-Control": "no-cache"])
        case .returnsA: .init(200, headers: ["Cache-Control": "public"], body: ReferenceManual.pdf(.original))
        case .withdrawsB: .init(304, headers: ["Cache-Control": "no-store"])
        }
    }
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], RollbackReply.allCases) @MainActor
private func reconnectDuringPeerRollbackFollowsTheLibraryOrRestoredTarget(
    scope: Protection, reply: RollbackReply
) async throws {
    for restoring in [true, false] {
        try await checkReconnectDuringPeerRollback(scope: scope, restoring: restoring, reply: reply)
    }
}

@MainActor private func checkReconnectDuringPeerRollback(
    scope: Protection, restoring: Bool, reply: RollbackReply
) async throws {
    let fixture = try await SavedReader(
        [
            .init(
                200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted)),
            reply.response,
        ], scope: scope, policy: "public")
    defer { fixture.close() }
    let first = try await fixture.expireDefault(online: false)
    let store = LibraryStore(
        root: fixture.root, scope: scope, now: { [clock = fixture.clock] in clock.withLock { $0 ?? Date() } })
    let peer = try await fixture.manager()
    defer { peer.close() }
    let expired = try await store.item(first.document, permit: peer.permit())
    try #require(expired.revision != first.revision && expired.reuse == .connectionRequired)
    let rollback = try #require(
        try await peer.reviewSavedUpdate(first.document, in: store, includingPrevious: true))
    try #require(rollback.isPreviousVersion && rollback.id == first.revision)
    let route = InterleavedValidation(base: fixture.server.route)
    let session = try await fixture.manager(id: restoring ? fixture.window : UUID())
    let reader = ReaderWindow(session: session, client: LinkedLibrary(store: store, route: route))
    defer {
        route.gate.continuation.finish()
        reader.close()
    }
    if restoring {
        try await #require(reader.restoreWindow(fixture.window)).value
    } else {
        await reader.checkLibrary()
        reader.showLibrary()
        let token = try #require(reader.libraryID)
        let entry = try #require(reader.library.linkedItems.first)
        try await #require(reader.openEntry(entry, from: token)).value
    }
    let previous = try #require(reader.savedUpdate)
    try #require(previous.isPreviousVersion && previous.id == first.revision)
    let checking = try #require(reader.reconnectInstead(of: previous))
    try await route.waitForReservation()
    try await peer.acceptSavedUpdate(rollback, resolution: .beginning)
    try #require(reader.isOpening && reader.display.reading == nil && fixture.server.requests.count == 2)
    route.gate.continuation.finish()
    await checking.value
    try #require(
        fixture.server.requests.count == 3 && fixture.server.requests.last?.fields["if-none-match"] == "\"b\""
    )
    #expect(reader.reconnectInstead(of: previous) == nil)
    #expect(reader.acceptSavedUpdate(previous) == nil)
    #expect((reader.savedOnline != nil) == (restoring && reply == .withdrawsB))
    if reply == .withdrawsB {
        let target = try await store.item(first.document, permit: peer.permit(), restoring: fixture.window)
        #expect(target.revision == expired.revision && target.defaultRevision == first.revision)
        #expect(target.reuse == .onlineOnly && target.byteCount == 0 && target.hasOnlineUpdate)
    }
    if restoring {
        // Only B was approved in this window, even if the publisher now serves A.
        #expect(!reader.canRetry)
        switch reply {
        case .validatesB:
            #expect(reader.savedUpdate == nil && reader.savedChange == nil)
            #expect(reader.display.reading?.revision == expired.revision && reader.problem == nil)
        case .returnsA:
            #expect(reader.display.reading == nil && reader.savedChange == .available)
            let offer = try #require(reader.savedUpdate)
            #expect(offer.id == first.revision && !offer.isPreviousVersion && offer.reuse == .offline)
        case .withdrawsB:
            #expect(reader.display.reading == nil && reader.savedChange == .available)
            let offer = try #require(reader.savedUpdate)
            #expect(offer.id == first.revision && offer.isPreviousVersion && offer.reuse == .offline)
            try await #require(reader.acceptSavedUpdate(offer)).value
            try await #require(reader.acceptSavedUpdate(offer, resolution: .beginning)).value
            #expect(reader.display.reading?.revision == first.revision && reader.problem == nil)
            await reader.link.inspect()?.value
            #expect(reader.link.onlineUpdate?.document == first.document)
        }
    } else {
        #expect(reader.savedUpdate == nil && reader.savedChange == nil)
        #expect(throws: ReadingError.empty) { _ = try session.perform(.inspect) }
        #expect(reader.display.reading == nil && reader.problem == .savedAccessChanged && reader.canRetry)
        try await #require(reader.retry()).value
        #expect(reader.display.reading?.revision == first.revision && reader.problem == nil)
        await reader.link.inspect()?.value
        switch reply {
        case .validatesB:
            #expect(reader.versions.update?.id == expired.revision)
            #expect(reader.versions.update?.reuse == .connectionRequired)
        case .returnsA:
            #expect(reader.versions.update == nil && reader.link.onlineUpdate == nil)
        case .withdrawsB:
            #expect(reader.versions.update == nil && reader.link.onlineUpdate?.document == first.document)
        }
    }
    let current = try await store.item(first.document, permit: peer.permit())
    #expect(current.revision == first.revision && current.reuse == .offline)
    #expect(current.publisher == (reply == .returnsA ? first.revision : expired.revision))
    #expect(current.hasOnlineUpdate == (reply == .withdrawsB))
    #expect(fixture.server.requests.count == 3 && fixture.server.activity.routed == 3)
}

extension SavedReader {
    fileprivate convenience init(duplicatedUpdateIn scope: Protection, validation: String) async throws {
        try await self.init(
            [
                .init(
                    200, headers: ["Cache-Control": "no-cache", "ETag": "\"b\""],
                    body: ReferenceManual.pdf(.duplicated)),
                .init(304, headers: ["Cache-Control": validation]),
                .init(304),
            ], scope: scope, policy: "public")
    }

    // Remove only the original download, leaving its saved passage available for mapping.
    fileprivate func replaceDownload(_ document: UUID, in store: LibraryStore, using peer: WindowSession)
        async throws
    {
        let permit = try peer.permit()
        let entry = try #require(try await store.linkedItems(permit: permit).first)
        try #require(entry.id == document)
        try await peer.confirmRemoval(peer.reviewRemoval(.download, of: entry, in: store))
        let client = LinkedLibrary(store: store, route: server.route)
        _ = try await client.check(document, permit: permit)
    }
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func savedPassageChoiceUsesThePolicyReturnedByValidation(scope: Protection, reusable: Bool) async throws {
    let fixture = try await SavedReader(
        duplicatedUpdateIn: scope, validation: reusable ? "public" : "no-cache")
    defer { fixture.close() }
    let first = try await fixture.save()
    let peer = try await fixture.manager()
    defer { peer.close() }
    let reader = try await fixture.cold()
    defer { reader.close() }
    let store = try #require(reader.library.store)
    let permit = try peer.permit()
    try await fixture.replaceDownload(first.document, in: store, using: peer)
    try await #require(reader.restoreWindow(fixture.window)).value
    let offer = try #require(reader.savedUpdate)
    try #require(offer.hasTextContext && offer.reuse == .connectionRequired)
    try #require(fixture.server.requests.count == 2)
    try await #require(reader.acceptSavedUpdate(offer)).value
    let second = SourcePosition(page: 2, offset: 334)
    try #require(reader.savedChange == .choose(.ambiguous([first.anchor, second])))
    try #require(reader.display.reading == nil && fixture.server.requests.count == 3)
    #expect(fixture.server.requests.last?.fields["if-none-match"] == "\"b\"")
    #expect(try await store.item(first.document, permit: permit).revision == first.revision)
    let choice = try #require(reader.savedUpdate)
    #expect(choice.id == offer.id && choice.reuse == (reusable ? .offline : .connectionRequired))
    if reusable {
        fixture.server.stop()
        try #require(reader.acceptSavedUpdate(offer, resolution: .match(second)) == nil)
    }
    // Unchanged no-cache consent is still actionable, and must validate the chosen match.
    let action = reusable ? choice : offer
    try await #require(reader.acceptSavedUpdate(action, resolution: .match(second))).value
    #expect(reader.display.reading?.revision == offer.id && reader.display.reading?.anchor == second)
    #expect(reader.problem == nil && reader.savedUpdate == nil && reader.savedChange == nil)
    #expect(try await store.item(first.document, permit: permit).revision == offer.id)
    #expect(fixture.server.activity.routed == (reusable ? 3 : 4))
    #expect(fixture.server.requests.count == (reusable ? 3 : 4))
    #expect(fixture.server.requests.last?.fields["if-none-match"] == "\"b\"")
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func validatedPassageChoiceRejectsANewerPositionOnTheSamePage(scope: Protection) async throws {
    let fixture = try await SavedReader(duplicatedUpdateIn: scope, validation: "public")
    defer { fixture.close() }
    let first = try await fixture.save()
    let peer = try await fixture.manager()
    defer { peer.close() }
    let reader = try await fixture.cold(UUID())
    defer { reader.close() }
    let store = try #require(reader.library.store)
    let permit = try peer.permit()
    // Capture a later move before releasing the download, but hold its save until the choice is visible.
    try await peer.openSaved(first.document, from: store)
    try await peer.showPage(1, at: SourcePosition(page: 1, offset: 335))
    let moved = try peer.captureProgress(.focusedNavigation)
    _ = try await peer.open(OpenPDF(data: ReferenceManual.pdf(.deleted)))
    try await fixture.replaceDownload(first.document, in: store, using: peer)
    try await #require(reader.reopenLinked(first.document)).value
    let original = try #require(reader.savedUpdate)
    try await #require(reader.acceptSavedUpdate(original)).value
    let second = SourcePosition(page: 2, offset: 334)
    try #require(reader.savedChange == .choose(.ambiguous([first.anchor, second])))
    let choice = try #require(reader.savedUpdate)
    try await store.save(moved)
    // Neither renewing a late result nor using the previously published choice can adopt the new move.
    await #expect(throws: ReadingError.stale) { try await reader.session.savedPassageOffer(original) }
    try await #require(reader.acceptSavedUpdate(choice, resolution: .match(second))).value
    #expect(reader.display.reading == nil && reader.savedChange == .superseded)
    #expect(reader.savedUpdate?.id == original.id && reader.savedUpdate?.reuse == .offline)
    #expect(reader.acceptSavedUpdate(choice, resolution: .match(second)) == nil)
    #expect(try await store.item(first.document, permit: permit).revision == first.revision)
    #expect(fixture.server.requests.count == 3)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func validatedPassageChoiceExpiresAtTheRenewedDeadline(scope: Protection) async throws {
    let fixture = try await SavedReader(duplicatedUpdateIn: scope, validation: "max-age=30, must-revalidate")
    defer { fixture.close() }
    fixture.clock.withLock { $0 = Date() }
    let first = try await fixture.save()
    let peer = try await fixture.manager()
    defer { peer.close() }
    let reader = try await fixture.cold()
    defer { reader.close() }
    let store = try #require(reader.library.store)
    try await fixture.replaceDownload(first.document, in: store, using: peer)
    try await #require(reader.restoreWindow(fixture.window)).value
    let original = try #require(reader.savedUpdate)
    try await #require(reader.acceptSavedUpdate(original)).value
    let second = SourcePosition(page: 2, offset: 334)
    try #require(reader.savedChange == .choose(.ambiguous([first.anchor, second])))
    let choice = try #require(reader.savedUpdate)
    try #require(choice.reuse == .offlineUntil(choice.verifiedAt.addingTimeInterval(30)))
    await reader.monitorSavedAvailability { [clock = fixture.clock] remaining in
        try #require(remaining == 30)
        clock.withLock { $0?.addTimeInterval(remaining) }
    }
    let expired = try #require(reader.savedUpdate)
    #expect(expired.id == original.id && expired.reuse == .connectionRequired)
    #expect(reader.savedChange == .available && reader.display.reading == nil)
    #expect(reader.acceptSavedUpdate(choice, resolution: .match(second)) == nil)
    #expect(reader.acceptSavedUpdate(expired, resolution: .match(second)) == nil)
    #expect(fixture.server.activity.routed == 3 && fixture.server.requests.count == 3)
}

@Test(.readerFixture) @MainActor
func missingSavedPageUsesTheRenewedPolicyBeforeOfferingTheBeginning() async throws {
    var page = ProofPage()
    page.line("One remaining page.", y: 680)
    let fixture = try await SavedReader([
        .init(
            200, headers: ["Cache-Control": "no-cache", "ETag": "\"b\""],
            body: SyntheticPDF.render([page])),
        .init(304, headers: ["Cache-Control": "public"]),
    ])
    defer { fixture.close() }
    _ = try await fixture.save(check: true)
    let reader = try await fixture.cold()
    defer { reader.close() }
    try await #require(reader.restoreWindow(fixture.window)).value
    let offer = try #require(reader.savedUpdate)
    try #require(!offer.hasTextContext && offer.savedPage == 1 && offer.reuse == .connectionRequired)
    try await #require(reader.acceptSavedUpdate(offer)).value
    try #require(reader.savedChange == .choose(.missing(section: nil)) && fixture.server.requests.count == 2)
    try await #require(reader.acceptSavedUpdate(offer, resolution: .samePage)).value
    try #require(reader.savedPageUnavailable && reader.display.reading == nil)
    let choice = try #require(reader.savedUpdate)
    #expect(choice.id == offer.id && choice.reuse == .offline)
    #expect(reader.acceptSavedUpdate(choice, resolution: .samePage) == nil)
    fixture.server.stop()
    try await #require(reader.acceptSavedUpdate(choice, resolution: .beginning)).value
    #expect(reader.display.reading?.revision == offer.id && reader.display.reading?.page.index == 0)
    #expect(fixture.server.activity.routed == 3 && fixture.server.requests.count == 3)
}

private struct InterleavedValidation: PublisherRoute {
    let base: FixtureRoute
    private let waiting = OSAllocatedUnfairLock(initialState: false)
    let gate = AsyncStream<Void>.makeStream()

    func waitForReservation() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !waiting.withLock({ $0 }) {
            guard .now < deadline else { throw TransportFailure.timedOut }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func socket(for source: PublisherURL, automatic: Bool, permit: SessionPermit) async throws
        -> PublisherSocket
    {
        let socket = try await base.socket(for: source, automatic: automatic, permit: permit)
        waiting.withLock { $0 = true }
        for await _ in gate.stream { break }
        try Task.checkCancellation()
        try permit.check()
        return socket
    }

    func checkPeer(_ address: String?) throws { try base.checkPeer(address) }
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func readerReconnectBeforeRollbackAsksBeforeOpeningAnotherRevision(scope: Protection, restoring: Bool)
    async throws
{
    let fixture = try await SavedReader(
        [
            .init(
                200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted)),
            .init(304, headers: ["Cache-Control": "public"]),
        ], scope: scope, policy: "public")
    defer { fixture.close() }
    let first = try await fixture.expireDefault(online: false)
    let waiting = OSAllocatedUnfairLock(initialState: false)
    let resume = DispatchSemaphore(value: 0)
    let store = LibraryStore(
        root: fixture.root, scope: scope,
        now: { [clock = fixture.clock] in clock.withLock { $0 ?? Date() } },
        checkpoint: { point in
            guard point == .willCommitActivation else { return }
            waiting.withLock { $0 = true }
            #expect(resume.wait(timeout: .now() + 6) == .success)
        })
    let peer = try await fixture.manager()
    defer { peer.close() }
    let expired = try await store.item(first.document, permit: peer.permit())
    let rollback = try #require(
        try await peer.reviewSavedUpdate(first.document, in: store, includingPrevious: true))
    let reader = ReaderWindow(
        session: try await fixture.manager(id: restoring ? fixture.window : UUID()),
        client: LinkedLibrary(store: store, route: fixture.server.route))
    defer { reader.close() }
    if restoring {
        try await #require(reader.restoreWindow(fixture.window)).value
    } else {
        await reader.checkLibrary()
        let entry = try #require(reader.library.linkedItems.first)
        try await #require(reader.openEntry(entry)).value
    }
    let previous = try #require(reader.savedUpdate)
    try #require(previous.id == first.revision && previous.isPreviousVersion)
    try #require(expired.revision != first.revision && fixture.server.requests.count == 2)

    // B is still the target when the reader chooses Reconnect. A peer's
    // pending rollback to A commits before the store handles that action.
    let work = Task { try await peer.acceptSavedUpdate(rollback, resolution: .beginning) }
    let reconnect: Task<Void, Never>
    do {
        defer { resume.signal() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !waiting.withLock({ $0 }) {
            guard .now < deadline else { throw TransportFailure.timedOut }
            try await Task.sleep(for: .milliseconds(5))
        }
        reconnect = try #require(reader.reconnectInstead(of: previous))
    }
    _ = try await work.value
    await reconnect.value
    if restoring {
        #expect(reader.display.reading?.revision == expired.revision && reader.problem == nil)
        #expect(fixture.server.requests.count == 3)
    } else {
        #expect(reader.display.reading == nil && reader.problem == .savedAccessChanged && reader.canRetry)
        #expect(fixture.server.requests.count == 2)
        try await #require(reader.retry()).value
        #expect(reader.display.reading?.revision == first.revision && reader.problem == nil)
        #expect(fixture.server.requests.count == 2)
    }
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func retryOfAnExistingAddressRequiresConsentForAPeersNewDefault(scope: Protection, repeatedURL: Bool)
    async throws
{
    let fixture = try await SavedReader(
        [
            .init(404),
            .init(
                200, headers: ["Cache-Control": "public", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted)),
        ], scope: scope)
    defer { fixture.close() }
    let first = try await fixture.save()
    let reader = try await fixture.cold(UUID())
    defer { reader.close() }
    if repeatedURL {
        let draft = try #require(reader.enterLink(fixture.address))
        try draft.choose(.manualOnly)
        try await #require(reader.submitLink(draft)).value
    } else {
        try await #require(reader.reopenLinked(first.document)).value
    }
    try #require(reader.problem == .publisher(.missing) && reader.canRetry && reader.display.reading == nil)
    try #require(fixture.server.requests.count == 2)

    let peer = try await fixture.manager()
    defer { peer.close() }
    let store = LibraryStore(root: fixture.root, scope: scope)
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    _ = try await client.check(first.document, permit: peer.permit())
    let choice = try #require(try await peer.reviewSavedUpdate(first.document, in: store))
    try await peer.acceptSavedUpdate(choice, resolution: .beginning)
    try #require(try peer.perform(.inspect).revision == choice.id && choice.id != first.revision)

    // Retry was offered for the failed validation of A. The peer has
    // since made B readable locally without registering a new download.
    try await #require(reader.retry()).value
    #expect(reader.display.reading == nil && reader.problem == .savedAccessChanged && reader.canRetry)
    try #require(fixture.server.requests.count == 3)
    try await #require(reader.retry()).value
    #expect(reader.display.reading?.revision == choice.id && reader.problem == nil)
    #expect(fixture.server.requests.count == 3)
}
