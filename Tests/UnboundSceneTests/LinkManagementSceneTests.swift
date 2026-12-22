import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

extension OrdinaryScene {
    fileprivate func chooseManagement(_ id: String, at location: SourceLocation = #_sourceLocation)
        async throws
    {
        try await settle(at: location) { self.element(id) != nil || self.libraryRow(id) != nil }
        let button = try #require(element(id) ?? libraryRow(id), sourceLocation: location)
        #expect(button.accessibilityRole?() == .button, sourceLocation: location)
        let bounds = window.convertToScreen(view.convert(view.bounds, to: nil))
        let frame = try #require(button.accessibilityFrame?(), sourceLocation: location)
        #expect(frame.height >= 22 && bounds.contains(frame), sourceLocation: location)
        try #require(button.accessibilityPerformPress?() == true, sourceLocation: location)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLinkManagementSeparatesRemovalFromForgettingAndKeepsActionsAccessible() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: ["Cache-Control": "public"], body: ReferenceManual.pdf(.original))
            ])
        defer { fixture.close() }
        try await fixture.open(updates: .automatic)
        let id = try #require(fixture.reader.display.reading?.document)
        _ = try await fixture.store.pin(id, enabled: true, permit: fixture.reader.session.permit())
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, client: fixture.client)
        defer { scene.close() }
        try await scene.settle { scene.reader.library.pinnedLinks.count == 1 }
        scene.reader.showLibrary()
        try await scene.chooseManagement("library.pinned.0.manage")
        try await scene.settle { scene.element("manage.download") != nil }
        #expect(scene.element("library.done") == nil && scene.element("library.pinned.0") == nil)
        #expect(scene.element("manage.download")?.accessibilityLabel?() == "Remove Download…")
        #expect(scene.element("manage.forget")?.accessibilityLabel?() == "Forget Link…")
        let name = try #require(scene.element("manage.name"))
        let title: Any? = name.accessibilityValue?()
        #expect(title as? String == "A Field Guide to Tides")
        try await scene.settle {
            let value: Any? = scene.element("manage.offline")?.accessibilityValue?()
            return (value as? String)?.contains("Offline copy") == true
        }
        #expect(scene.element("manage.offline")?.accessibilityLabel?() == "Offline access")
        #expect(scene.element("manage.offline")?.accessibilityRole?() == .staticText)
        let pixels = try scene.snapshot("link-management")
        try scene.checkInk(
            in: #require(name.accessibilityFrame?()), against: pixels, excludingLeading: 0, trailing: 0)
        try await scene.chooseManagement("manage.download")
        try await scene.settle { scene.element("remove.confirm") != nil }
        #expect(scene.element("manage.forget") == nil && scene.element("manage.back") == nil)
        #expect(scene.element("remove.confirm")?.accessibilityLabel?() == "Remove Download")
        let explanation = try #require(scene.element("remove.explanation"))
        let text: Any? = explanation.accessibilityValue?()
        let detail = try #require(text as? String)
        #expect(detail.contains("manually") && detail.contains("place") && !detail.contains("private="))
        let confirmation = try scene.snapshot("link-remove-download")
        try scene.checkInk(
            in: #require(explanation.accessibilityFrame?()), against: confirmation, excludingLeading: 0,
            trailing: 0)
        try await scene.chooseManagement("remove.cancel")
        try await scene.chooseManagement("manage.download")
        try await scene.chooseManagement("remove.confirm")
        try await scene.settle { scene.element("manage.error") != nil }
        #expect(try await fixture.store.item(id, permit: fixture.reader.session.permit()).isPinned)
        try scene.snapshot("link-removal-open")
        fixture.reader.close()
        try await scene.chooseManagement("manage.download")
        try await scene.chooseManagement("remove.confirm")
        try await scene.settle {
            scene.libraryValue("library.link.0")?.contains("Connection required") == true
        }
        #expect(scene.libraryValue("library.link.0")?.contains("Manual") == true)
        try await scene.chooseManagement("library.link.0.manage")
        try await scene.settle { scene.element("manage.forget") != nil }
        #expect(scene.element("manage.download") == nil)
        try await scene.chooseManagement("manage.forget")
        try await scene.settle { scene.element("remove.confirm") != nil }
        #expect(scene.element("remove.confirm")?.accessibilityLabel?() == "Forget Link")
        try scene.snapshot("link-forget")
        try await scene.chooseManagement("remove.confirm")
        try await scene.settle { scene.element("library.empty") != nil }
        #expect(fixture.server.requests.count == 1)
    }
}
