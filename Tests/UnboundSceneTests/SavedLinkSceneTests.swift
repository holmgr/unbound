import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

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
        try choose("saved.later", in: scene)
        try await scene.settle { scene.reader.savedChange == nil && scene.element("welcome.link") != nil }
        #expect(scene.reader.display.reading == nil && !scene.reader.hasPendingWrites)
        scene.reader.close()
        let restored = fixture.restoredScene()
        defer { restored.close() }
        try await restored.settle { restored.element("saved.viewUpdate") != nil }
        #expect(restored.reader.savedUpdate?.isDeferred == true && restored.element("saved.later") == nil)
        #expect(restored.element("saved.deferred") != nil)
        #expect(fixture.server.requests.count == 2)
        try restored.snapshot("saved-link-deferred")
        try choose("saved.cancel", in: restored)
        try await restored.settle {
            restored.reader.savedUpdate == nil && restored.element("welcome.link") != nil
        }
        #expect(fixture.server.requests.count == 2)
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
        try scene.snapshot("saved-reconnect")
        try choose("open.retry", in: scene)
        try await scene.settle { scene.reader.problem == .publisher(.missing) && !scene.reader.isOpening }
        #expect(scene.reader.display.reading == nil && fixture.server.requests.count == 2)
        let failed = try #require(scene.element("open.retry"))
        #expect(failed.accessibilityLabel?() == "Try Again" && scene.element("open.publisher") != nil)
        try scene.snapshot("saved-reconnect-failed")
        try choose("open.retry", in: scene)
        try await scene.settle {
            scene.reader.link.status == .ready && scene.reader.display.reading?.page.index == 2
        }
        #expect(scene.element("open.publisher") == nil && fixture.server.requests.count == 3)
    }
}
