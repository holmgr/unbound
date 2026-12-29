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
        #expect(scene.documentValue("change.explanation")?.contains("possible matches") == true)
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

@Test(.hostedScene) @MainActor
func ordinaryScenePreviousVersionsShowsTheDecisionAndRestoresTheSavedPassage() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
                .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted)),
                .init(200, headers: ["ETag": "\"c\""], body: ReferenceManual.pdf(.deleted)),
            ])
        defer { fixture.close() }
        let reader = fixture.reader
        let scene = fixture.scene
        try await fixture.open()
        let original = try #require(reader.display.reading?.revision)
        #expect(scene.element("link.previous") == nil)
        for page in [1, 0] {
            try await reader.display.go(to: page)
            try await scene.settle { scene.child(NativeReader.self)?.selectionStart?.page == page }
            fixture.clock.withLock { $0.addTimeInterval(86_400) }
            try pressUpdate("link.check", in: scene)
            try await scene.settle { reader.canViewUpdate && scene.element("link.update.view") != nil }
            let candidate = try #require(reader.versions.update)
            try pressUpdate("link.update.view", in: scene)
            try await scene.settle {
                reader.link.status == .ready && reader.display.reading?.revision == candidate.id
            }
        }
        let current = try #require(reader.display.reading)
        let before = try #require(reader.display.focus)
        #expect(reader.versions.previous.count == 2)
        try pressUpdate("link.previous", in: scene)
        try await scene.settle { scene.element("previous.title") != nil }
        #expect(scene.element("link.status") == nil && scene.element("link.check") == nil)
        #expect(scene.element("previous.explanation") != nil)
        let image = try scene.snapshot("previous-versions")
        for id in ["previous.title", "previous.verified.0", "previous.verified.1"] {
            let item = try #require(scene.element(id))
            let frame = try #require(item.accessibilityFrame?())
            try scene.checkInk(in: frame, against: image, excludingLeading: 0, trailing: 0)
        }
        try pressUpdate("previous.cancel", in: scene)
        try await scene.settle { scene.element("link.previous") != nil && reader.versions.previousID == nil }
        #expect(reader.display.focus?.id == before.id && reader.display.reading?.revision == current.revision)
        try pressUpdate("link.previous", in: scene)
        try await scene.settle { scene.element("previous.resume.1") != nil }
        try pressUpdate("previous.resume.1", in: scene)
        try await scene.settle {
            reader.display.reading?.revision == original && reader.link.status == .ready
        }
        #expect(reader.display.reading?.anchor.page == 1 && reader.versions.previousID == nil)
        #expect(reader.versions.update?.id == current.revision)
        #expect(fixture.server.requests.count == 3)
    }
}

@Test(.hostedScene) @MainActor
func ordinaryScenePreviousVersionsExplainAnExpiredCopyWithoutContactingThePublisher() async throws {
    let fixture = try await PublisherScene(
        dark: true,
        replies: [
            .init(
                200, headers: ["Cache-Control": "max-age=90, must-revalidate"],
                body: ReferenceManual.pdf(.original)),
            .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted)),
        ])
    defer { fixture.close() }
    let scene = fixture.scene
    let reader = fixture.reader
    try await fixture.open()
    try pressUpdate("link.check", in: scene)
    try await scene.settle { reader.canViewUpdate && scene.element("link.update.view") != nil }
    try pressUpdate("link.update.view", in: scene)
    try await scene.settle { reader.canShowPreviousVersions && scene.element("link.previous") != nil }
    let focus = try #require(reader.display.focus)
    try pressUpdate("link.previous", in: scene)
    try await scene.settle { scene.element("previous.resume.0") != nil }
    fixture.clock.withLock { $0.addTimeInterval(120) }
    await reader.link.inspect()?.value
    try await scene.settle { scene.element("previous.unavailable.0") != nil }
    #expect(scene.element("previous.resume.0") == nil && scene.element("previous.match.0") == nil)
    try scene.snapshot("previous-expired")
    try pressUpdate("previous.cancel", in: scene)
    #expect(reader.display.focus?.id == focus.id && fixture.server.requests.count == 2)
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinaryScenePreviousVersionsAskBeforeMovingFromAnInsertedChapter(dark: Bool) async throws {
    let fixture = try await PublisherScene(
        dark: dark,
        replies: [
            .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
            .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted)),
        ])
    defer { fixture.close() }
    let scene = fixture.scene
    let reader = fixture.reader
    try await fixture.open()
    let a = try #require(reader.display.reading)
    try pressUpdate("link.check", in: scene)
    try await scene.settle { reader.canViewUpdate && scene.element("link.update.view") != nil }
    try pressUpdate("link.update.view", in: scene)
    try await scene.settle { reader.canShowPreviousVersions && scene.element("link.previous") != nil }
    try await reader.display.go(to: 1)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart?.page == 1 }
    let start = try #require(reader.display.focus)
    try await reader.display.follow(SourcePosition(page: 1, offset: 75), from: start)
    let page = try #require(reader.display.reading)
    try pressUpdate("link.previous", in: scene)
    try await scene.settle { scene.element("previous.match.0") != nil }
    try pressUpdate("previous.match.0", in: scene)
    try await scene.settle { scene.element("previous.question") != nil }
    let message = try #require(scene.documentValue("previous.question"))
    #expect(message.contains("couldn’t match") && message.contains("cancel to keep reading"))
    #expect(
        reader.display.reading?.revision == page.revision && reader.display.reading?.anchor == page.anchor)
    #expect(scene.element("previous.match.0") == nil)
    try scene.snapshot("previous-missing")
    try pressUpdate("change.beginning", in: scene)
    try await scene.settle { reader.display.reading?.revision == a.revision && reader.link.status == .ready }
    #expect(reader.display.reading?.anchor.page == 0 && reader.versions.previousID == nil)
    #expect(fixture.server.requests.count == 2)
}
