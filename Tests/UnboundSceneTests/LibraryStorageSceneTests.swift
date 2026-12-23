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
