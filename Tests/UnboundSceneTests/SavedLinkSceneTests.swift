import AppKit
import SwiftUI
import Testing
import UnboundFixtures
import UnboundRendering
import os

@testable import UnboundCore
@testable import UnboundViews

extension PublisherScene {
    /// Mount the real scene with only its opaque restoration ID. The new
    /// session must recover all other information from durable storage.
    func restoredScene() -> OrdinaryScene {
        let id = reader.session.id.uuidString
        reader.close()
        let store = LibraryStore(root: root, scope: .ordinary, now: { [clock] in clock.withLock { $0 } })
        let client = LinkedLibrary(store: store, route: server.route)
        return OrdinaryScene(
            dark: scene.dark, width: 480, height: 420, restoration: .constant(id), client: client)
    }
}

@MainActor private func choose(_ id: String, in scene: OrdinaryScene) throws {
    let element = try #require(scene.element(id))
    #expect(element.accessibilityRole?() == .button)
    let frame = try #require(element.accessibilityFrame?())
    let bounds = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
    #expect(!frame.isEmpty && bounds.contains(frame))
    #expect(element.accessibilityPerformPress?() == true)
}

@Test(.hostedScene) @MainActor
func ordinarySceneSavedLinkReviewsTheHostAndAsksWhereToStartWithoutAStoredQuote() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(
                    200, headers: ["Cache-Control": "no-cache", "ETag": "\"a\""],
                    body: ReferenceManual.pdf(.original)),
                .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted)),
            ])
        defer { fixture.close() }
        try await fixture.open()
        try await fixture.reader.display.go(to: 1)
        #expect(await fixture.reader.finishWrites())
        let check = try #require(fixture.reader.link.check())
        await check.value
        let b = try #require(fixture.reader.versions.update)
        let scene = fixture.restoredScene()
        defer { scene.close() }
        try await scene.settle { scene.reader.savedUpdate != nil }
        #expect(scene.reader.display.reading == nil && scene.element("saved.locate") == nil)
        #expect(scene.element("open.problem") == nil && scene.element("welcome.link") == nil)
        let publisher = try #require(scene.element("saved.publisher"))
        let host: Any? = publisher.accessibilityValue?()
        #expect(host as? String == "manuals.example.com")
        try scene.snapshot("saved-link")
        try choose("saved.viewUpdate", in: scene)
        try await scene.settle { scene.element("saved.samePage") != nil }
        #expect(scene.element("change.beginning") != nil && scene.reader.display.reading == nil)
        try scene.snapshot("saved-link-page")
        try choose("saved.samePage", in: scene)
        try await scene.settle {
            scene.reader.display.reading?.revision == b.id && scene.reader.link.status == .ready
        }
        #expect(scene.reader.display.reading?.page.index == 1 && fixture.server.requests.count == 2)
        #expect(scene.reader.savedUpdate == nil && scene.element("saved.publisher") == nil)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneSavedLinkDoesNotOfferAMissingPageTwiceOrSilentlyStartElsewhere() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(
                    200, headers: ["Cache-Control": "no-cache", "ETag": "\"a\""],
                    body: ReferenceManual.pdf(.original)),
                .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.deleted)),
            ])
        defer { fixture.close() }
        try await fixture.open()
        try await fixture.reader.display.go(to: 3)
        #expect(await fixture.reader.finishWrites())
        let check = try #require(fixture.reader.link.check())
        await check.value
        let b = try #require(fixture.reader.versions.update)
        let scene = fixture.restoredScene()
        defer { scene.close() }
        try await scene.settle { scene.element("saved.viewUpdate") != nil }
        try choose("saved.viewUpdate", in: scene)
        try await scene.settle { scene.element("saved.samePage") != nil }
        try choose("saved.samePage", in: scene)
        try await scene.settle { scene.reader.savedChange != nil && !scene.reader.isOpening }
        #expect(scene.reader.display.reading == nil && scene.element("saved.samePage") == nil)
        #expect(scene.element("saved.missingPage") != nil && scene.element("saved.viewUpdate") == nil)
        let choice = try #require(scene.reader.savedUpdate)
        #expect(scene.reader.acceptSavedUpdate(choice, resolution: .samePage) == nil)
        try scene.snapshot("saved-link-missing")
        try choose("change.beginning", in: scene)
        try await scene.settle {
            scene.reader.display.reading?.revision == b.id && scene.reader.link.status == .ready
        }
        #expect(scene.reader.display.reading?.page.index == 0 && fixture.server.requests.count == 2)
    }
}

@Test(.hostedScene, arguments: [false, true], [false, true]) @MainActor
func ordinarySceneSavedLinkCannotPromiseToKeepReadingAnUnavailableCopy(dark: Bool, online: Bool)
    async throws
{
    let fixture = try await PublisherScene(
        dark: dark,
        replies: [
            .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
            .init(
                200, headers: ["ETag": "\"b\"", "Cache-Control": online ? "no-cache" : "public"],
                body: ReferenceManual.pdf(.deleted)),
            .init(304),
        ])
    defer { fixture.close() }
    try await fixture.open()
    try await fixture.reader.display.go(to: 1)
    try #require(await fixture.reader.finishWrites())
    fixture.reader.close()

    // Keep the saved quote, but leave no copy open or available for reading.
    let peer = WindowSession(scope: .ordinary)
    defer { peer.close() }
    let permit = try peer.permit()
    let entry = try #require(try await fixture.store.linkedItems(permit: permit).first)
    try await peer.confirmRemoval(peer.reviewRemoval(.download, of: entry, in: fixture.store))
    _ = try await fixture.client.check(entry.id, permit: permit)
    let scene = fixture.restoredScene()
    defer { scene.close() }
    try await scene.settle { scene.element("saved.viewUpdate") != nil }
    try #require(scene.reader.savedUpdate?.hasTextContext == true)
    try choose("saved.viewUpdate", in: scene)
    try await scene.settle { scene.element("change.beginning") != nil }
    let message = try #require(scene.documentValue("saved.explanation"))
    #expect(message.contains("couldn’t match") && message.contains("cancel to keep your place"))
    #expect(message.contains("Reconnect") == online)
    #expect(scene.reader.display.reading == nil && scene.element("saved.samePage") == nil)
    try scene.snapshot(online ? "saved-link-unmatched-online" : "saved-link-unmatched")
    try choose("saved.cancel", in: scene)
    try await scene.settle { scene.element("welcome.open") != nil }
    #expect(scene.reader.display.reading == nil && fixture.server.requests.count == (online ? 3 : 2))
}

@Test(.hostedScene) @MainActor
func ordinarySceneSavedLinkDefersARestrictedUpdateWithoutRevalidatingIt() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(
                    200, headers: ["Cache-Control": "no-cache", "ETag": "\"a\""],
                    body: ReferenceManual.pdf(.original)),
                .init(
                    200, headers: ["Cache-Control": "no-cache", "ETag": "\"b\""],
                    body: ReferenceManual.pdf(.inserted)),
            ])
        defer { fixture.close() }
        try await fixture.open()
        let check = try #require(fixture.reader.link.check())
        await check.value
        let scene = fixture.restoredScene()
        defer { scene.close() }
        try await scene.settle { scene.element("saved.viewUpdate") != nil }
        try scene.snapshot("saved-link-online")
        let hint = try #require(scene.documentValue("saved.laterHint"))
        #expect(hint.contains("this window") && hint.contains("Cancel"))
        try choose("saved.later", in: scene)
        try await scene.settle { scene.reader.savedChange == nil && scene.element("welcome.link") != nil }
        #expect(scene.reader.display.reading == nil && !scene.reader.hasPendingWrites)
        scene.reader.close()
        let restored = fixture.restoredScene()
        defer { restored.close() }
        try await restored.settle { restored.element("saved.viewUpdate") != nil }
        #expect(restored.reader.savedUpdate?.isDeferred == true && restored.element("saved.later") == nil)
        #expect(restored.element("saved.deferred") != nil && restored.element("saved.laterHint") == nil)
        #expect(fixture.server.requests.count == 2)
        try restored.snapshot("saved-link-deferred")
        try choose("saved.cancel", in: restored)
        try await restored.settle {
            restored.reader.savedUpdate == nil && restored.element("welcome.link") != nil
        }
        #expect(fixture.server.requests.count == 2)
    }
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinarySceneSavedLinkWithholdsOfflineChoicesWhileSavingLater(previous: Bool) async throws {
    for dark in [false, true] {
        let limited = "max-age=120, must-revalidate"
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(
                    200, headers: ["Cache-Control": limited, "ETag": "\"a\""],
                    body: ReferenceManual.pdf(.original)),
                .init(
                    200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                    body: ReferenceManual.pdf(.inserted)),
                .init(
                    200, headers: ["Cache-Control": previous ? "no-cache" : limited, "ETag": "\"c\""],
                    body: ReferenceManual.pdf(.deleted)),
            ])
        defer { fixture.close() }
        try await fixture.open()
        let writer = fixture.reader
        let id = writer.session.id.uuidString
        await writer.link.check()?.value
        let second = try #require(writer.versions.update)
        await writer.acceptUpdate(second)?.value
        try #require(writer.display.reading?.revision == second.id)
        try #require(await writer.finishWrites())
        await writer.link.inspect()?.value
        await writer.link.check()?.value
        writer.close()
        fixture.clock.withLock { $0.addTimeInterval(60) }

        // Hold the store on a peer's setting so Later queues behind it.
        let held = OSAllocatedUnfairLock(initialState: false)
        let release = DispatchSemaphore(value: 0)
        let store = LibraryStore(
            root: fixture.root, scope: .ordinary, now: { [clock = fixture.clock] in clock.withLock { $0 } },
            checkpoint: { step in
                guard step == .willCommitLinkSetting else { return }
                held.withLock { $0 = true }
                #expect(release.wait(timeout: .now() + 6) == .success)
            })
        let scene = OrdinaryScene(
            dark: dark, width: 480, height: 420, restoration: .constant(id),
            client: LinkedLibrary(store: store, route: fixture.server.route))
        defer { scene.close() }
        let reader = scene.reader
        try await scene.settle { scene.element("saved.verified") != nil && !reader.isOpening }
        let offer = try #require(reader.savedUpdate)
        let copy = try #require(previous ? offer.previousVersion : offer)
        try #require(copy.reuse == .offlineUntil(fixture.now.addingTimeInterval(60)))
        let explanation = try #require(scene.documentValue("saved.explanation"))
        try #require(explanation.contains(previous ? "previous version offline" : "saved on this Mac"))
        let peer = WindowSession(scope: .ordinary)
        defer { peer.close() }
        let setting = Task {
            try await store.setUpdates(.manualOnly, for: offer.document, permit: peer.permit())
        }
        defer {
            setting.cancel()
            release.signal()
        }
        try await scene.settle { held.withLock { $0 } }
        // Keep the task on one path so we can interrupt the queued write and retry it.
        let interrupted: Task<Void, Never>?
        if previous {
            interrupted = reader.postponeSavedUpdate(offer)
            try #require(interrupted != nil)
        } else {
            interrupted = nil
            try choose("saved.later", in: scene)
        }
        func checkSaving() {
            #expect(reader.isPostponing && reader.savedUpdate?.inspection == offer.inspection)
            for id in [
                "saved.title", "saved.explanation", "saved.verified", "saved.laterHint", "saved.viewUpdate",
                "saved.previous", "saved.resume", "saved.later", "saved.cancel", "welcome.open",
            ] {
                #expect(scene.element(id) == nil)
            }
            let progress = scene.element("saved.savingLater")
            #expect(progress?.accessibilityRole?() == .busyIndicator)
            #expect(progress?.accessibilityLabel?() == "Saving your choice for this window…")
        }
        try await scene.settle { reader.isPostponing && scene.element("saved.verified") == nil }
        checkSaving()
        fixture.clock.withLock { $0.addTimeInterval(60) }
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        try await scene.settle { offer.offlineLifetime == 0 }
        checkSaving()
        try scene.snapshot(previous ? "saved-link-saving-later-previous" : "saved-link-saving-later")
        interrupted?.cancel()
        release.signal()
        try await setting.value
        if let interrupted {
            await interrupted.value
            try await scene.settle { reader.savedLaterFailed && scene.element("saved.retryReason") != nil }
            #expect(scene.element("saved.savingLater") == nil && scene.element("saved.previous") == nil)
            #expect(scene.element("saved.title")?.accessibilityLabel?() == "Couldn’t save Later")
            #expect(scene.element("saved.verified") == nil && scene.element("saved.explanation") == nil)
            try scene.checkVisibleButtons(["saved.cancel", "saved.later"])
            #expect(scene.element("saved.later")?.accessibilityLabel?() == "Try Again")
            try scene.snapshot("saved-link-later-retry")
            try choose("saved.later", in: scene)
        }
        try await scene.settle { !reader.hasPendingWrites && scene.element("welcome.link") != nil }
        #expect(scene.element("saved.savingLater") == nil && reader.savedUpdate == nil)
        #expect(reader.display.reading == nil && reader.problem == nil)
        scene.reader.close()
        let restored = fixture.restoredScene()
        defer { restored.close() }
        try await restored.settle { restored.element("saved.deferred") != nil }
        #expect(restored.reader.savedUpdate?.id == offer.id && restored.element("saved.verified") == nil)
        #expect(fixture.server.requests.count == 3)
    }
}

/// Hold delivery on the store executor. The main actor can run Later and
/// redraw its prompt, but the write cannot overtake the matching 304.
private struct LaterCheck: Sendable {
    enum Phase { case requesting, received, restricted }
    private let state = OSAllocatedUnfairLock(initialState: Phase.requesting)
    var phase: Phase { state.withLock { $0 } }
    let apply = DispatchSemaphore(value: 0)
    let commit = DispatchSemaphore(value: 0)

    func checkpoint(_ step: StorageCheckpoint) {
        guard step == .authorizedRestriction else { return }
        state.withLock { $0 = .restricted }
        #expect(commit.wait(timeout: .now() + 6) == .success)
    }

    @MainActor func run(_ offer: SavedUpdate, using client: LinkedLibrary, permit: SessionPermit)
        async throws -> RefreshResult
    {
        let store = client.store
        let result: RefreshResult
        do {
            let attempt = try await store.prepareRefresh(offer.document, permit: permit)
            defer { attempt.activity.finish() }
            let authorization = RequestAuthorization.refresh(store, attempt, automatic: false)
            let reply = try await client.http.transfer(
                from: attempt.source, validating: attempt, permit: permit, authorization: authorization,
                now: store.now, receive: { _ in try await authorization.check() })
            try #require(reply.head.status == 304 && attempt.publisher == offer.id)
            result = try await deliver(reply, for: attempt, to: store)
            try permit.check()
        }
        store.changes.changedLink(offer.document, in: store)
        return result
    }

    private func deliver(_ reply: ReceivedHead, for attempt: RefreshAttempt, to store: isolated LibraryStore)
        throws -> RefreshResult
    {
        state.withLock { $0 = .received }
        try #require(apply.wait(timeout: .now() + 6) == .success)
        return try store.notModified(
            attempt, at: reply.destination, sent: reply.sent, headers: reply.head.fields,
            requested: reply.requested, received: reply.received)
    }
}

@Test(.hostedScene, arguments: ["no-store", "no-cache"]) @MainActor
func ordinarySceneSavedLinkKeepsLaterPendingWhenThePublisherWithdrawsOfflineAccess(policy: String)
    async throws
{
    for dark in [false, true] {
        let onlineOnly = policy == "no-store"
        let server = try await LocalPublisher.start([
            .init(
                200, headers: ["Cache-Control": "no-cache", "ETag": "\"a\""],
                body: ReferenceManual.pdf(.original)),
            .init(
                200, headers: ["Cache-Control": "max-age=600, must-revalidate", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted)),
            .init(304, headers: ["Cache-Control": policy]),
        ])
        defer { server.stop() }
        let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let gates = LaterCheck()
        let now = Date(timeIntervalSince1970: 1_744_170_000)
        let store = LibraryStore(root: root, scope: .ordinary, now: { now }, checkpoint: gates.checkpoint)
        let client = LinkedLibrary(store: store, route: server.route)
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, client: client)
        defer { scene.close() }
        let reader = scene.reader
        let draft = try #require(reader.enterLink("https://manuals.example.com/current"))
        try draft.choose(.manualOnly)
        try await #require(reader.submitLink(draft)).value
        reader.checkFocus { true }
        try await reader.display.go(to: 1)
        let passage = SourcePosition(page: 1, offset: 334)
        try await reader.display.follow(passage, from: #require(reader.display.focus))
        try #require(await reader.finishWrites())
        let current = try #require(reader.display.reading)
        let focus = try #require(reader.display.focus)
        try #require(current.anchor == passage)
        try await #require(reader.link.inspect()).value
        try await #require(reader.link.check()).value
        let candidate = try #require(reader.versions.update)
        // Review B from the Library while the validated view of A stays open.
        try await scene.settle { reader.library.linkedItems.first?.hasUpdate == true }
        reader.showLibrary()
        let token = try #require(reader.libraryID)
        let row = try #require(reader.library.linkedItems.first)
        try await #require(reader.openEntry(row, from: token)).value
        try await scene.settle { scene.element("saved.verified") != nil && !reader.isOpening }
        let offer = try #require(reader.savedUpdate)
        try #require(offer.id == candidate.id && offer.isCurrent && !offer.isDeferred)
        try #require(offer.reuse == .offlineUntil(now.addingTimeInterval(600)))
        try #require(scene.element("saved.later") != nil && server.requests.count == 2)

        let peer = WindowSession(scope: .ordinary)
        defer { peer.close() }
        try #require(try await store.downloadUsage(permit: peer.permit()).count == 2)
        let check = Task { try await gates.run(offer, using: client, permit: peer.permit()) }
        defer {
            check.cancel()
            gates.apply.signal()
            gates.commit.signal()
        }
        try await scene.settle { gates.phase == .received }
        try #require(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"b\""])
        try choose("saved.later", in: scene)
        try await scene.settle { scene.element("saved.savingLater") != nil }
        try #require(reader.isPostponing && offer.isCurrent)
        gates.apply.signal()
        try await scene.settle { gates.phase == .restricted }
        try #require(!offer.isCurrent && reader.isPostponing && reader.hasPendingWrites)
        #expect(scene.element("saved.savingLater")?.accessibilityRole?() == .busyIndicator)
        #expect(reader.savedUpdate?.inspection == offer.inspection)
        #expect(reader.versions.update == nil && reader.acceptUpdate(candidate) == nil)
        #expect(reader.acceptSavedUpdate(offer) == nil && reader.postponeSavedUpdate(offer) == nil)
        #expect(reader.reinspectSavedAvailability() == nil)
        for id in [
            "saved.title", "saved.deferred", "saved.verified", "saved.explanation", "saved.laterHint",
            "saved.later", "saved.viewUpdate", "saved.cancel", "saved.retryReason", "open.retry",
            "open.online",
        ] {
            #expect(scene.element(id) == nil)
        }
        #expect(reader.display.reading?.revision == current.revision)
        #expect(reader.display.reading?.anchor == passage && reader.display.focus?.id == focus.id)
        gates.commit.signal()
        let result = try await check.value
        #expect(await reader.finishWrites())
        #expect(result == (onlineOnly ? .onlineOnly : .unchanged))
        #expect(!reader.hasPendingWrites && !reader.savedLaterFailed)
        #expect(reader.savedUpdate == nil && reader.acceptSavedUpdate(offer) == nil)
        #expect(reader.postponeSavedUpdate(offer) == nil)
        try await scene.settle { scene.element("saved.savingLater") == nil && reader.link.status == .ready }
        if onlineOnly {
            try #require(reader.problem == .publisher(.changed) && reader.canRetry)
            #expect(reader.versions.update == nil && reader.link.onlineUpdate?.isDeferred == false)
            try choose("open.retry", in: scene)
            try await scene.settle { scene.element("open.online") != nil && !reader.isOpening }
            #expect(reader.savedOnline?.document == current.document && reader.savedUpdate == nil)
            #expect(scene.element("saved.deferred") == nil && scene.element("saved.viewUpdate") == nil)
        } else {
            let available = try #require(reader.versions.update)
            #expect(available.id == candidate.id && available.reuse == .connectionRequired)
            #expect(available.isDeferred && scene.element("link.update.later") == nil)
            #expect(reader.problem == nil && reader.link.onlineUpdate == nil)
            let other = try await peer.reviewSavedUpdate(current.document, in: store)
            #expect(other?.id == candidate.id && other?.isDeferred == false)
        }
        #expect(reader.display.reading?.revision == current.revision)
        #expect(reader.display.reading?.anchor == passage && reader.display.focus?.id == focus.id)
        // A fresh store must recover the policy and the choice without a transfer.
        let id = reader.session.id.uuidString
        reader.close()
        let fresh = LibraryStore(root: root, scope: .ordinary, now: { now })
        let restored = OrdinaryScene(
            dark: dark, width: 480, height: 420, restoration: .constant(id),
            client: LinkedLibrary(store: fresh, route: server.route))
        defer { restored.close() }
        try await restored.settle { restored.element(onlineOnly ? "open.online" : "saved.deferred") != nil }
        #expect(restored.reader.display.reading == nil && restored.element("saved.verified") == nil)
        #expect(restored.element("saved.later") == nil)
        if onlineOnly {
            #expect(restored.reader.savedOnline?.document == current.document)
            #expect(restored.reader.savedOnline?.isDeferred == false)
            #expect(restored.reader.savedUpdate == nil && restored.element("saved.viewUpdate") == nil)
        } else {
            let deferred = try #require(restored.reader.savedUpdate)
            #expect(deferred.id == candidate.id && deferred.isDeferred)
            #expect(deferred.reuse == .connectionRequired)
            #expect(deferred.savedPage == current.anchor.page)
            #expect(restored.element("saved.viewUpdate")?.accessibilityLabel?() == "Verify and View Update")
        }
        let grant = try restored.reader.session.permit()
        let item = try await fresh.item(current.document, permit: grant)
        #expect(item.defaultRevision == current.revision && item.publisher == candidate.id)
        #expect(item.hasOnlineUpdate == onlineOnly && item.lastFailure == nil)
        #expect(try await fresh.downloadUsage(permit: grant).count == (onlineOnly ? 1 : 2))
        #expect(server.activity.routed == 3)
        #expect(server.requests.count == 3 && Set(server.requests.map(\.path)).count == 1)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneSavedLinkNamesTheHostBeforeReconnectingAndOffersRetry() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(
                    200, headers: ["Cache-Control": "no-cache", "ETag": "\"a\""],
                    body: ReferenceManual.pdf(.original)),
                .init(404), .init(304),
            ])
        defer { fixture.close() }
        try await fixture.open()
        try await fixture.reader.display.go(to: 2)
        #expect(await fixture.reader.finishWrites())
        let scene = fixture.restoredScene()
        defer { scene.close() }
        try await scene.settle { scene.element("open.problem") != nil }
        #expect(scene.reader.display.reading == nil && fixture.server.requests.count == 1)
        let host = try #require(scene.element("open.publisher"))
        let name: Any? = host.accessibilityValue?()
        #expect(name as? String == "manuals.example.com")
        let retry = try #require(scene.element("open.retry"))
        #expect(retry.accessibilityLabel?() == "Reconnect")
        try await scene.settle {
            scene.documentValue("resume.link.0")?.contains("Connection required") == true
        }
        #expect(scene.documentValue("resume.link.0")?.hasPrefix("Manage") == true)
        try scene.snapshot("saved-reconnect")
        try choose("resume.link.0", in: scene)
        try await scene.settle { scene.element("manage.back") != nil }
        #expect(scene.element("open.retry") == nil && fixture.server.requests.count == 1)
        try choose("manage.back", in: scene)
        try await scene.settle { scene.element("library.done") != nil }
        try choose("library.done", in: scene)
        try await scene.settle { scene.element("open.retry") != nil }
        #expect(fixture.server.requests.count == 1)
        try choose("open.retry", in: scene)
        try await scene.settle { scene.reader.problem == .publisher(.missing) && !scene.reader.isOpening }
        #expect(scene.reader.display.reading == nil && fixture.server.requests.count == 2)
        let failed = try #require(scene.element("open.retry"))
        #expect(failed.accessibilityLabel?() == "Try Again" && scene.element("open.publisher") != nil)
        try await scene.settle {
            scene.documentValue("resume.link.0")?.contains("Connection required") == true
        }
        #expect(scene.documentValue("resume.link.0")?.hasPrefix("Manage") == true)
        try scene.snapshot("saved-reconnect-failed")
        try choose("open.retry", in: scene)
        try await scene.settle {
            scene.reader.link.status == .ready && scene.reader.display.reading?.page.index == 2
        }
        #expect(scene.element("open.publisher") == nil && fixture.server.requests.count == 3)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneOnlineUpdateTakesNoActionUntilExplicitlyOpenedAndShowsWhatCanReopen() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
                .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.inserted)),
                .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.deleted)),
            ])
        defer { fixture.close() }
        try await fixture.open()
        let scene = fixture.scene
        let reader = fixture.reader
        try await reader.display.go(to: 1)
        try await scene.settle { scene.child(NativeReader.self)?.selectionStart?.page == 1 }
        let view = try #require(scene.child(NativeReader.self))
        let visible = try #require(view.visiblePosition)
        let focus = try #require(reader.display.focus)
        let top = view.convert(view.bounds, to: nil).maxY
        let check = try #require(reader.link.check())
        await check.value
        try await scene.settle { reader.link.onlineUpdate != nil }
        #expect(reader.canViewUpdate && !reader.canCheckForChanges)
        #expect(reader.display.focus?.id == focus.id && view.visiblePosition == visible)
        #expect(view.convert(view.bounds, to: nil).maxY == top && fixture.server.requests.count == 2)
        #expect(scene.element("link.online.notice") != nil && scene.element("link.update.view") == nil)
        do {
            let welcome = OrdinaryScene(dark: dark, width: 480, height: 420, client: fixture.client)
            defer { welcome.close() }
            try await welcome.settle {
                welcome.documentValue("resume.link.0")?.contains("Resume saved copy") == true
            }
            #expect(welcome.documentValue("resume.link.0")?.contains("Online-only update") == true)
            try welcome.snapshot("continue-online-update-480")
            welcome.reader.showLibrary()
            try await welcome.settle {
                welcome.libraryValue("library.link.0")?.contains("Opens saved copy") == true
            }
            #expect(welcome.libraryValue("library.link.0")?.contains("Online-only update") == true)
            try welcome.snapshot("library-online-update-480")
            #expect(fixture.server.requests.count == 2)
        }
        try scene.snapshot("online-change")
        try choose("link.online.later", in: scene)
        try await scene.settle {
            reader.link.onlineUpdate?.isDeferred == true && !reader.link.isSavingSetting
        }
        #expect(fixture.server.requests.count == 2 && scene.element("link.online.notice") == nil)
        try scene.snapshot("online-later")
        try choose("link.online.open", in: scene)
        try await scene.settle {
            reader.link.status == .temporary && fixture.value("link.status") == "Online only"
        }
        #expect(
            reader.display.reading?.summary.pageCount == 3 && reader.display.reading?.origin == .onlineOnly)
        #expect(!reader.canViewUpdate && scene.element("link.online.open") == nil)
        #expect(fixture.server.requests.count == 3)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneOnlineWithdrawalExplainsTheLossOfOfflineStorageBeforeANewRequest() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
                .init(304, headers: ["Cache-Control": "no-store"]),
                .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.original)),
            ])
        defer { fixture.close() }
        try await fixture.open()
        let check = try #require(fixture.reader.link.check())
        await check.value
        let scene = fixture.restoredScene()
        defer { scene.close() }
        try await scene.settle { scene.reader.savedOnline != nil }
        #expect(scene.reader.display.reading == nil && fixture.server.requests.count == 2)
        #expect(scene.element("open.onlineOnly") != nil && scene.element("open.retry") == nil)
        #expect(scene.element("open.publisher") != nil)
        try await scene.settle { scene.documentValue("resume.link.0")?.contains("Online only") == true }
        #expect(scene.documentValue("resume.link.0")?.hasPrefix("Manage") == true)
        #expect(scene.documentValue("resume.link.0")?.contains("Online-only update") == false)
        try scene.snapshot("online-withdrawal")
        try choose("open.online", in: scene)
        try await scene.settle { scene.reader.link.status == .temporary }
        #expect(scene.reader.display.reading?.origin == .onlineOnly && fixture.server.requests.count == 3)
        #expect(scene.reader.display.progress.status == .inactive)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneOfflineRecoveryOffersPreviousVersionBesidePublisherAction() async throws {
    for dark in [false, true] {
        for online in [false, true] {
            let fixture = try await PublisherScene(
                dark: dark,
                replies: [
                    .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
                    .init(
                        200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                        body: ReferenceManual.pdf(.inserted)),
                    .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.deleted)),
                ])
            defer { fixture.close() }
            try await fixture.open()
            let writer = fixture.reader
            let first = try #require(writer.display.reading?.revision)
            try await writer.display.go(to: 1)
            try #require(await writer.finishWrites())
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
            fixture.clock.withLock { $0.addTimeInterval(60) }
            if !online {
                let peer = OrdinaryScene(dark: dark, width: 480, height: 420, client: fixture.client)
                defer { peer.close() }
                let document = try #require(writer.display.reading?.document)
                await peer.reader.reopenLinked(document)?.value
                try await peer.settle { peer.element("saved.previous") != nil }
                #expect(peer.element("saved.resume") == nil)
            }
            let scene = fixture.restoredScene()
            defer { scene.close() }
            try await scene.settle { scene.reader.problem != nil && !scene.reader.isOpening }
            let alternative = online ? "open.online" : "open.retry"
            try #require(scene.element("saved.previous") != nil)
            #expect(scene.element("saved.resume") != nil)
            #expect(scene.element(alternative) != nil && scene.element("saved.later") == nil)
            #expect(scene.element("saved.viewUpdate") == nil && scene.element("welcome.link") == nil)
            try scene.snapshot(online ? "previous-online" : "previous-reconnect")
            try choose("saved.previous", in: scene)
            try await scene.settle { scene.element("change.beginning") != nil }
            #expect(scene.reader.display.reading == nil && scene.element(alternative) == nil)
            #expect(scene.element("saved.resume") != nil)
            try choose("change.beginning", in: scene)
            try await scene.settle { scene.reader.display.reading?.revision == first }
            #expect(fixture.server.requests.count == (online ? 3 : 2))
        }
    }
}

enum UpdateVerification: String, CaseIterable {
    case verified, missing, malformed, overLimit

    var reply: LocalPublisher.Reply {
        switch self {
        case .verified: .init(304)
        case .missing: .init(404)
        case .malformed: .init(200, body: Data("%PDF-1.7\nbroken".utf8))
        case .overLimit: .init(200, body: ScaleManual.text())
        }
    }

    var problem: PublisherProblem? {
        switch self {
        case .verified: nil
        case .missing: .missing
        case .malformed: .unreadable
        case .overLimit: .downloadLimit
        }
    }
}

enum ExpiringPreviousVersion: String, CaseIterable {
    case reconnect, online, publisher, choosing
}

@Test(.hostedScene) @MainActor
func ordinarySceneOfflineRecoveryWaitsForConsentWhenAnotherWindowRenewsTheSavedCopy() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
                .init(
                    200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                    body: ReferenceManual.pdf(.inserted)),
                .init(304, headers: ["Cache-Control": "public, max-age=600"]),
            ])
        defer { fixture.close() }
        try await fixture.open()
        let writer = fixture.reader
        let id = writer.session.id.uuidString
        await writer.link.check()?.value
        let second = try #require(writer.versions.update)
        await writer.acceptUpdate(second)?.value
        try #require(writer.display.reading?.revision == second.id)
        try #require(await writer.finishWrites())
        writer.close()
        fixture.clock.withLock { $0.addTimeInterval(60) }
        let scene = OrdinaryScene(
            dark: dark, width: 480, height: 420, restoration: .constant(id), client: fixture.client)
        defer { scene.close() }
        let reader = scene.reader
        try await scene.settle { scene.element("saved.previous") != nil && !reader.isOpening }
        let offer = try #require(reader.savedUpdate)
        let peer = WindowSession(scope: .ordinary)
        defer { peer.close() }
        try #require(try await fixture.client.check(offer.document, permit: peer.permit()) == .unchanged)
        try await scene.settle { scene.element("open.retry") != nil && !reader.isOpening }
        #expect(reader.savedUpdate == nil && reader.acceptSavedUpdate(offer) == nil)
        #expect(reader.display.reading == nil && fixture.server.requests.count == 3)
        let message: Any? = scene.element("open.problem")?.accessibilityValue?()
        #expect(message as? String == "Access to the saved copy changed. Try opening it again.")
        try scene.snapshot("saved-copy-renewed")
        try choose("open.retry", in: scene)
        try await scene.settle { reader.display.reading?.revision == second.id && !reader.isOpening }
        #expect(reader.problem == nil && fixture.server.requests.count == 3)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneOfflineRecoveryRechecksTheUpdatesOwnDeadline() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
                .init(
                    200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                    body: ReferenceManual.pdf(.inserted)),
                .init(
                    200, headers: ["Cache-Control": "max-age=120, must-revalidate", "ETag": "\"c\""],
                    body: ReferenceManual.pdf(.deleted)),
            ])
        defer { fixture.close() }
        try await fixture.open()
        let writer = fixture.reader
        let deadline = fixture.now.addingTimeInterval(120).formatted(date: .abbreviated, time: .standard)
        await writer.link.check()?.value
        let second = try #require(writer.versions.update)
        await writer.acceptUpdate(second)?.value
        try #require(writer.display.reading?.revision == second.id)
        try #require(await writer.finishWrites())
        await writer.link.inspect()?.value
        await writer.link.check()?.value
        fixture.clock.withLock { $0.addTimeInterval(60) }
        let scene = fixture.restoredScene()
        defer { scene.close() }
        let reader = scene.reader
        try await scene.settle { scene.element("saved.viewUpdate") != nil && !reader.isOpening }
        let offer = try #require(reader.savedUpdate)
        #expect(scene.element("saved.viewUpdate")?.accessibilityLabel?() == "View Update")
        #expect(scene.element("saved.previous") == nil)
        let value: Any? = scene.element("saved.verified")?.accessibilityValue?()
        #expect(value as? String == "Offline until \(deadline)")
        try scene.snapshot("update-deadline")
        fixture.clock.withLock { $0.addTimeInterval(60) }
        #expect(reader.savedChange == nil && reader.savedUpdate == nil)
        #expect(reader.postponeSavedUpdate(offer) == nil)
        // Force a redraw before the notification. The panel can disappear
        // without cancelling the inspection that will replace its controls.
        reader.showsDropTarget = true
        try await scene.settle { scene.element("saved.verified") == nil }
        reader.showsDropTarget = false
        if dark {
            NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        } else {
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        }
        try await scene.settle { scene.element("saved.previous") != nil && !reader.isOpening }
        #expect(scene.element("saved.viewUpdate")?.accessibilityLabel?() == "Verify and View Update")
        #expect(reader.savedUpdate?.id == offer.id && reader.acceptSavedUpdate(offer) == nil)
        #expect(reader.display.reading == nil && fixture.server.requests.count == 3)
        try scene.snapshot("update-expired")
    }
}

@Test(.hostedScene, arguments: ExpiringPreviousVersion.allCases) @MainActor
func ordinarySceneOfflineRecoveryWithdrawsOnlyTheExpiredChoice(
    alternative: ExpiringPreviousVersion
) async throws {
    for dark in [false, true] {
        let online = alternative == .online
        let hasUpdate = alternative != .reconnect
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(
                    200, headers: ["Cache-Control": "max-age=120, must-revalidate", "ETag": "\"a\""],
                    body: ReferenceManual.pdf(.original)),
                .init(
                    200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                    body: ReferenceManual.pdf(.inserted)),
                .init(
                    200, headers: ["Cache-Control": online ? "no-store" : "no-cache", "ETag": "\"c\""],
                    body: ReferenceManual.pdf(.deleted)),
            ])
        defer { fixture.close() }
        try await fixture.open()
        let writer = fixture.reader
        let deadline = fixture.now.addingTimeInterval(120).formatted(date: .abbreviated, time: .standard)
        await writer.link.check()?.value
        let second = try #require(writer.versions.update)
        await writer.acceptUpdate(second)?.value
        try #require(writer.display.reading?.revision == second.id)
        try #require(await writer.finishWrites())
        if hasUpdate {
            await writer.link.inspect()?.value
            await writer.link.check()?.value
        }
        fixture.clock.withLock { $0.addTimeInterval(60) }
        let scene = fixture.restoredScene()
        defer { scene.close() }
        let reader = scene.reader
        try await scene.settle { scene.element("saved.previous") != nil && !reader.isOpening }
        let offer = try #require(reader.savedUpdate)
        let previous = try #require(offer.isPreviousVersion ? offer : offer.previousVersion)
        let summary = try #require(scene.element("saved.verified"))
        let value: Any? = summary.accessibilityValue?()
        #expect(value as? String == "Offline until \(deadline)")
        #expect(scene.element("saved.resume") != nil)
        if alternative == .choosing {
            try choose("saved.previous", in: scene)
            try await scene.settle { scene.element("change.beginning") != nil }
        }
        if alternative == .publisher { try scene.snapshot("previous-deadline") }
        fixture.clock.withLock { $0.addTimeInterval(60) }
        #expect(reader.savedChange == nil && reader.savedUpdate == nil && reader.savedOnline == nil)
        #expect(reader.reconnectInstead(of: previous) == nil)
        if dark {
            NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        } else {
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        }
        try await scene.settle { scene.element("saved.verified") == nil && !reader.isOpening }
        #expect(scene.element("saved.previous") == nil && scene.element("saved.resume") == nil)
        #expect(scene.element("change.beginning") == nil)
        #expect(reader.acceptSavedUpdate(previous) == nil)
        #expect(reader.acceptSavedUpdate(previous, resolution: .previousPosition) == nil)
        if online || !hasUpdate {
            #expect(reader.savedUpdate == nil && reader.savedChange == nil)
            #expect(scene.element(online ? "open.online" : "open.retry") != nil)
        } else {
            #expect(reader.savedUpdate?.id == offer.id && reader.savedUpdate?.previousVersion == nil)
            #expect(scene.element("saved.viewUpdate") != nil && scene.element("saved.later") != nil)
            if alternative == .publisher { try scene.snapshot("previous-expired") }
            try choose("saved.later", in: scene)
            try await scene.settle { reader.savedUpdate == nil && !reader.isPostponing }
        }
        #expect(reader.display.reading == nil && fixture.server.requests.count == (hasUpdate ? 3 : 2))
    }
}

@Test(.hostedScene, arguments: UpdateVerification.allCases) @MainActor
func ordinarySceneOfflineRecoveryKeepsAPreviousVersionBesideAnUnverifiedUpdate(
    verification: UpdateVerification
) async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
                .init(
                    200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                    body: ReferenceManual.pdf(.inserted)),
                .init(
                    200, headers: ["Cache-Control": "no-cache", "ETag": "\"c\""],
                    body: ReferenceManual.pdf(.deleted)),
                verification.reply,
            ])
        defer { fixture.close() }
        try await fixture.open()
        let writer = fixture.reader
        let first = try #require(writer.display.reading)
        try await writer.display.go(to: 1)
        let departure = SourcePosition(page: 1, offset: 334)
        try await writer.display.follow(departure, from: #require(writer.display.focus))
        try #require(await writer.finishWrites())
        await writer.link.check()?.value
        let second = try #require(writer.versions.update)
        await writer.acceptUpdate(second)?.value
        try #require(writer.display.reading?.revision == second.id)
        try #require(await writer.finishWrites())
        await writer.link.inspect()?.value
        await writer.link.check()?.value
        let publisher = try #require(writer.versions.update)
        if verification == .overLimit {
            let usage = try await fixture.store.downloadUsage(permit: writer.session.permit())
            let bytes = try #require(usage.bytes)
            let exact = try #require(DownloadLimit(bytes: bytes))
            try await writer.session.setDownloadLimit(exact, reviewing: usage)
        }
        fixture.clock.withLock { $0.addTimeInterval(60) }
        let scene = fixture.restoredScene()
        defer { scene.close() }
        let reader = scene.reader
        try await scene.settle { reader.savedUpdate != nil && !reader.isOpening }
        let offer = try #require(reader.savedUpdate)
        let fallback = try #require(offer.previousVersion)
        #expect(fallback.hasPreviousPosition && scene.element("saved.resume") != nil)
        #expect(reader.acceptSavedUpdate(offer, resolution: .previousPosition) == nil)
        #expect(offer.id == publisher.id && offer.reuse == .connectionRequired)
        #expect(reader.display.reading == nil && fixture.server.requests.count == 3)
        try #require(scene.element("saved.previous") != nil)
        #expect(scene.element("saved.later") != nil && scene.element("saved.verified") != nil)
        if verification == .verified { try scene.snapshot("previous-update") }
        try choose("saved.viewUpdate", in: scene)
        try await scene.settle { scene.element("change.beginning") != nil }
        #expect(fixture.server.requests.count == 3)
        #expect(reader.acceptSavedUpdate(fallback) == nil)
        #expect(reader.acceptSavedUpdate(fallback, resolution: .previousPosition) == nil)
        #expect(scene.element("saved.resume") == nil)
        try choose("change.beginning", in: scene)
        guard let problem = verification.problem else {
            try await scene.settle { reader.display.reading?.revision == publisher.id }
            #expect(fixture.server.requests.count == 4 && reader.savedUpdate == nil)
            #expect(reader.acceptSavedUpdate(fallback) == nil)
            continue
        }
        try await scene.settle { reader.problem != nil && !reader.isOpening }
        #expect(reader.problem == .publisher(problem))
        #expect(reader.display.reading == nil && fixture.server.requests.count == 4)
        #expect(reader.acceptSavedUpdate(offer) == nil && reader.acceptSavedUpdate(fallback) == nil)
        #expect(scene.element("saved.publisherFailure") != nil && scene.element("saved.viewUpdate") != nil)
        try scene.snapshot("previous-update-\(verification.rawValue)")
        if verification == .malformed {
            try choose("saved.resume", in: scene)
        } else {
            try choose("saved.previous", in: scene)
            try await scene.settle { scene.element("change.beginning") != nil }
            try choose("change.beginning", in: scene)
        }
        try await scene.settle { reader.display.reading?.revision == first.revision }
        if verification == .malformed { #expect(reader.display.reading?.anchor == departure) }
        let status = try await fixture.store.item(first.document, permit: reader.session.permit())
        #expect(status.revision == first.revision && status.publisher == publisher.id)
        #expect(fixture.server.requests.count == 4)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLibraryKeepsTheSavedCopyAndOnlineUpdateLegibleDuringRecovery() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
                .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.inserted)),
            ])
        defer { fixture.close() }
        let reader = fixture.reader
        reader.checkFocus { true }
        for book in [LibrarySample.pier, .east, .survey] {
            let url = fixture.root.appending(component: book.rawValue + ".pdf")
            try book.data.write(to: url)
            await reader.openFile(url).value
            try await reader.display.go(to: 1, mode: .original)
            try await #require(reader.remember()).value
            try #require(await reader.finishWrites())
            fixture.clock.withLock { $0.addTimeInterval(60) }
        }
        try await fixture.open()
        try await reader.display.go(to: 1)
        try #require(await reader.finishWrites())
        let reading = try #require(reader.display.reading)
        try await #require(reader.link.check()).value
        try await fixture.scene.settle { reader.link.onlineUpdate != nil }
        try FileManager.default.removeItem(at: fixture.root.appending(component: "Headland Survey.pdf"))
        let welcome = OrdinaryScene(dark: dark, width: 480, height: 420, client: fixture.client)
        defer { welcome.close() }
        let action = "resume.link.0"
        try await welcome.settle { welcome.documentValue(action)?.contains("Page 2 of 4") == true }
        try choose("resume.file.1", in: welcome)
        try await welcome.settle { welcome.element("open.relink") != nil }
        let value = try #require(welcome.documentValue(action))
        #expect(value.contains("Resume saved copy") && value.contains("Online-only update"))
        #expect(value.contains("Verified") && value.contains("manuals.example.com"))
        try welcome.checkVisibleButtons([
            "welcome.open", "welcome.link", action, "resume.file.1", "resume.file.2", "resume.file.3",
            "resume.all", "open.relink", "open.retry", "open.dismiss",
        ])
        let pixels = try welcome.snapshot("continue-recover-update-480")
        // Give the candidate its own line below the saved-copy action. Sharing
        // one line with the verification date truncates both at minimum width.
        let button = try #require(welcome.element(action)?.accessibilityFrame?())
        let candidate = NSRect(x: button.minX, y: button.minY - 23, width: button.width, height: 18)
        try welcome.checkInk(in: candidate, against: pixels, excludingLeading: 18, trailing: 18)
        try choose(action, in: welcome)
        try await welcome.settle { welcome.reader.display.reading?.document == reading.document }
        #expect(welcome.reader.display.reading?.revision == reading.revision)
        #expect(welcome.reader.display.reading?.anchor.page == 1 && fixture.server.requests.count == 2)
    }
}
