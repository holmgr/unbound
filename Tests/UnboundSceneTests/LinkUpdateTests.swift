import AppKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

@MainActor private func pressUpdate(_ id: String, in scene: OrdinaryScene) throws {
    let element = try #require(scene.element(id))
    #expect(element.accessibilityRole?() == .button)
    let frame = try #require(element.accessibilityFrame?())
    let window = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
    #expect(!frame.isEmpty && window.contains(frame))
    #expect(element.accessibilityPerformPress?() == true)
}

@Test(.hostedScene) @MainActor
func ordinarySceneLinkUpdateKeepsTheViewportAndOffersTheDeferredChoiceWithoutConnecting() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
                .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.duplicated)),
            ])
        defer { fixture.close() }
        let scene = fixture.scene
        let reader = fixture.reader
        try await fixture.open()
        try await reader.display.go(to: 1)
        try await scene.settle { scene.child(NativeReader.self)?.selectionStart?.page == 1 }
        let view = try #require(scene.child(NativeReader.self))
        let visible = try #require(view.visiblePosition)
        let top = view.convert(view.bounds, to: nil).maxY
        let focus = try #require(reader.display.focus)
        let a = try #require(reader.display.reading?.revision)
        try pressUpdate("link.check", in: scene)
        try await scene.settle { reader.versions.update != nil && !reader.link.isChecking }
        let b = try #require(reader.versions.update?.id)
        try scene.snapshot("link-update")
        #expect(scene.element("link.update.notice") != nil && scene.element("link.update.view") != nil)
        #expect(reader.display.focus?.id == focus.id && reader.display.reading?.revision == a)
        #expect(view.visiblePosition == visible && view.convert(view.bounds, to: nil).maxY == top)
        try pressUpdate("link.update.later", in: scene)
        try await scene.settle { reader.versions.update?.isDeferred == true && !reader.versions.isDeferring }
        #expect(scene.element("link.update.later") == nil && scene.element("link.update.notice") == nil)
        #expect(reader.display.focus?.id == focus.id && view.visiblePosition == visible)
        try scene.snapshot("link-deferred")
        try pressUpdate("link.update.view", in: scene)
        try await scene.settle { scene.element("change.match.1") != nil }
        #expect(reader.display.reading?.revision == a)
        try scene.snapshot("link-choose")
        try pressUpdate("link.update.keep", in: scene)
        try await scene.settle { scene.element("change.match.1") == nil }
        #expect(reader.display.reading?.revision == a && reader.versions.update?.isDeferred == true)
        try pressUpdate("link.update.view", in: scene)
        try await scene.settle { scene.element("change.match.1") != nil }
        try pressUpdate("change.match.1", in: scene)
        try await scene.settle { reader.link.status == .ready && reader.display.reading?.revision == b }
        #expect(reader.display.reading?.anchor.page == 2 && scene.element("link.update.view") == nil)
        #expect(fixture.server.requests.count == 2)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLinkUpdateRequiresNewConsentAndTellsTheReaderWhenReconnecting() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
                .init(
                    200, headers: ["ETag": "\"b\"", "Cache-Control": "no-cache"],
                    body: ReferenceManual.pdf(.inserted)),
                .init(
                    200, headers: ["ETag": "\"c\"", "Cache-Control": "no-cache"],
                    body: ReferenceManual.pdf(.deleted)),
            ])
        defer { fixture.close() }
        let scene = fixture.scene
        let reader = fixture.reader
        try await fixture.open()
        let a = try #require(reader.display.reading?.revision)
        reader.checkForChanges()
        try await scene.settle { reader.versions.update != nil && !reader.link.isChecking }
        let button = try #require(scene.element("link.update.view"))
        #expect(button.accessibilityLabel?() == "Verify and View Update")
        try scene.snapshot("link-verify")
        try pressUpdate("link.update.view", in: scene)
        try await scene.settle { scene.element("link.update.superseded") != nil }
        #expect(reader.display.reading?.revision == a && fixture.server.requests.count == 3)
        try scene.snapshot("link-changed")
        try pressUpdate("link.update.later", in: scene)
        try await scene.settle { reader.versions.update?.isDeferred == true && !reader.versions.isDeferring }
        #expect(scene.element("link.update.superseded") == nil)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLinkUpdateKeepsDeferredOfflineActionsAvailableAfterAFailedCheck() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
                .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted)),
                .init(404),
            ])
        defer { fixture.close() }
        let reader = fixture.reader
        let scene = fixture.scene
        try await fixture.open()
        #expect(!reader.canViewUpdate)
        try await reader.display.go(to: 1)
        let check = try #require(reader.link.check())
        await check.value
        let b = try #require(reader.versions.update)
        let later = try #require(reader.versions.later(b))
        await later.value
        let offline = try #require(reader.link.check())
        await offline.value
        try await scene.settle { scene.element("link.tryAgain") != nil }
        #expect(reader.canViewUpdate)
        try scene.snapshot("link-deferred-offline")
        let bounds = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
        for id in ["link.update.view", "link.failure", "link.tryAgain", "link.status"] {
            let frame = try #require(scene.element(id)?.accessibilityFrame?())
            #expect(!frame.isEmpty && bounds.contains(frame))
        }
        reader.viewUpdate()
        try await scene.settle { reader.display.reading?.revision == b.id && !reader.isOpening }
        #expect(reader.display.reading?.anchor.page == 2 && !reader.canViewUpdate)
        #expect(fixture.server.requests.count == 3)
    }
}
