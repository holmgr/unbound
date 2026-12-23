import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

extension OrdinaryScene {
    fileprivate func chooseStorage(_ id: String, at location: SourceLocation = #_sourceLocation) async throws
    {
        try await settle(at: location) { self.element(id) != nil }
        let button = try #require(element(id), sourceLocation: location)
        #expect(button.accessibilityRole?() == .button, sourceLocation: location)
        let bounds = window.convertToScreen(view.convert(view.bounds, to: nil))
        let frame = try #require(button.accessibilityFrame?(), sourceLocation: location)
        #expect(frame.height >= 22 && bounds.contains(frame), sourceLocation: location)
        try #require(button.accessibilityPerformPress?() == true, sourceLocation: location)
    }

    fileprivate func storageValue(_ id: String) -> String? {
        let value: Any? = element(id)?.accessibilityValue?()
        return value as? String
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLibraryStorageAdaptsToTheLimitAndKeepsDestructiveChangesExplicit() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: ["Cache-Control": "public"], body: ReferenceManual.pdf(.original))
            ])
        defer { fixture.close() }
        try await fixture.open()
        let scene = fixture.scene
        let reader = fixture.reader
        await reader.loadRecentFiles()
        reader.showLibrary()
        try await scene.chooseStorage("library.storage")
        try await scene.settle { scene.element("storage.limit") != nil }
        #expect(scene.element("library.done") == nil && scene.element("link.status") == nil)
        let model = reader.storage
        let ticket = try #require(model.id)
        let bytes = try #require(model.usage?.bytes)
        let amount = Int64(bytes).formatted(.byteCount(style: .file, spellsOutZero: false))
        #expect(scene.storageValue("storage.total")?.contains(amount) == true)
        #expect(scene.storageValue("storage.total")?.contains("2 GB") == true)
        #expect(scene.element("storage.limit")?.accessibilityRole?() == .popUpButton)
        let frame = try #require(scene.element("storage.total")?.accessibilityFrame?())
        let pixels = try scene.snapshot("storage")
        try scene.checkInk(in: frame, against: pixels, excludingLeading: 0, trailing: 0)
        let tiny = try #require(DownloadLimit(bytes: 1))
        try #require(model.review(tiny, from: ticket) != nil)
        try await scene.settle { scene.element("storage.confirm") != nil }
        #expect(scene.element("storage.back") == nil)
        #expect(scene.storageValue("storage.consequence")?.contains("older") == true)
        try await scene.chooseStorage("storage.cancel")
        try await scene.settle { scene.element("storage.limit") != nil }
        try #require(model.review(tiny, from: ticket) != nil)
        try await scene.chooseStorage("storage.confirm")
        try await scene.settle { scene.element("storage.problem") != nil }
        #expect(model.usage?.limit == .standard)
        try scene.snapshot("storage-pressure")
        let small = try #require(DownloadLimit.presets.first)
        try #require(model.review(small, from: ticket) != nil)
        try await scene.settle { scene.element("storage.confirm") != nil }
        try scene.snapshot("storage-confirm")
        try await scene.chooseStorage("storage.confirm")
        try await scene.settle { scene.storageValue("storage.total")?.contains("250 MB") == true }
        #expect(scene.element("storage.problem") == nil)
        try await scene.chooseStorage("storage.back")
        try await scene.settle { scene.libraryRow("library.link.0.manage") != nil }
        try #require(scene.libraryRow("library.link.0.manage")?.accessibilityPerformPress?() == true)
        try await scene.settle { scene.storageValue("manage.size") == amount }
        try await scene.chooseStorage("manage.back")
        try await scene.chooseStorage("library.done")
        #expect(reader.libraryID == nil && model.usage == nil)
        #expect(fixture.server.requests.count == 1)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneDownloadPressureOffersStorageAndRetriesOnlyOnRequest() async throws {
    for dark in [false, true] {
        let a = LocalPublisher.Reply(
            200, headers: ["Cache-Control": "public"], body: ReferenceManual.pdf(.original))
        let b = LocalPublisher.Reply(
            200, headers: ["Cache-Control": "public"], body: ReferenceManual.pdf(.inserted))
        let fixture = try await PublisherScene(dark: dark, replies: [a, a, b, b])
        defer { fixture.close() }
        let reader = fixture.reader
        let scene = fixture.scene
        let model = reader.storage
        let grant = try reader.session.permit()
        let tiny = try #require(DownloadLimit(bytes: 1))
        try await reader.session.setDownloadLimit(tiny, reviewing: fixture.store.downloadUsage(permit: grant))
        let draft = try #require(reader.enterLink("https://manuals.example.com/book?private=yes"))
        try draft.choose(.manualOnly)
        let opening = try #require(reader.submitLink(draft))
        await opening.value
        try await scene.settle { scene.element("open.problem") != nil }
        #expect(reader.problem == .publisher(.downloadLimit))
        #expect(reader.display.reading == nil && reader.canRetry)
        try scene.snapshot("open-limit")
        try #require(scene.element("open.storage") != nil)
        try await scene.chooseStorage("open.storage")
        try await scene.settle { scene.element("storage.limit") != nil }
        #expect(scene.element("open.retry") == nil && model.usage?.bytes == 0)
        let token = try #require(model.id)
        try #require(model.review(.standard, from: token) != nil)
        try await scene.chooseStorage("storage.confirm")
        try await scene.settle { model.usage?.limit == .standard && !model.isSaving }
        try await scene.chooseStorage("storage.back")
        try await scene.chooseStorage("library.done")
        #expect(fixture.server.requests.count == 1)
        try await scene.chooseStorage("open.retry")
        try await scene.settle { reader.link.status == .ready && !reader.isOpening }
        #expect(reader.problem == nil && scene.element("open.storage") == nil)
        try await reader.display.go(to: 1)
        try await scene.settle { scene.child(NativeReader.self)?.selectionStart?.page == 1 }
        let focus = try #require(reader.display.focus)
        let revision = try #require(reader.display.reading?.revision)
        let usage = try await fixture.store.downloadUsage(permit: grant)
        let bytes = try #require(usage.bytes)
        let exact = try #require(DownloadLimit(bytes: bytes))
        try await reader.session.setDownloadLimit(exact, reviewing: usage)
        let task = try #require(reader.link.check())
        await task.value
        try await scene.settle { scene.element("link.failure") != nil }
        #expect(reader.link.failure == .downloadLimit)
        #expect(fixture.value("link.failure") == "Download limit reached")
        let stale = try #require(reader.checkStorageAction)
        let frame = try #require(scene.element("link.failure")?.accessibilityFrame?())
        let pixels = try scene.snapshot("check-limit")
        try scene.checkInk(in: frame, against: pixels, excludingLeading: 0, trailing: 0)
        try await scene.chooseStorage("link.storage")
        try await scene.settle { scene.element("storage.limit") != nil }
        #expect(scene.element("link.tryAgain") == nil && model.usage?.bytes == bytes)
        let second = try #require(model.id)
        try #require(model.review(.standard, from: second) != nil)
        try await scene.chooseStorage("storage.confirm")
        try await scene.settle { model.usage?.limit == .standard && !model.isSaving }
        try await scene.chooseStorage("storage.back")
        try await scene.chooseStorage("library.done")
        #expect(fixture.server.requests.count == 3)
        try await scene.chooseStorage("link.tryAgain")
        try await scene.settle { reader.versions.update != nil && !reader.link.isChecking }
        #expect(reader.link.failure == nil && scene.element("link.storage") == nil)
        stale()
        #expect(reader.libraryID == nil)
        #expect(reader.display.focus?.id == focus.id && reader.display.reading?.revision == revision)
        #expect(fixture.server.requests.count == 4)
    }
}
