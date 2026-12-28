import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

@Test(.hostedScene) @MainActor
func ordinarySceneLibraryKeepsTheDeferredPassageUntilTheReaderChoosesViewUpdate() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(
                    200, headers: ["ETag": "\"a\"", "Cache-Control": "max-age=3600"],
                    body: ReferenceManual.pdf(.original)),
                .init(
                    200, headers: ["ETag": "\"b\"", "Cache-Control": "max-age=3600"],
                    body: ReferenceManual.pdf(.inserted)),
            ])
        defer { fixture.close() }
        let other = fixture.reader
        try await fixture.open()
        other.checkFocus { true }
        let hit = try #require(try await other.session.find("The painted numbers"))
        try #require(hit.position.page == 1)
        try await other.display.visit(hit)
        try #require(await other.finishWrites())
        let old = try #require(other.display.reading)
        let pin = try await fixture.store.pin(old.document, enabled: true, permit: other.session.permit())
        try #require(pin.isPinned)
        try await fixture.scene.settle { other.link.item?.isPinned == true && other.link.canCheck }
        try await #require(other.link.check()).value
        try await fixture.scene.settle { other.versions.update != nil }
        let update = try #require(other.versions.update)
        let scene = OrdinaryScene(dark: dark, width: 880, height: 720, client: fixture.client)
        defer { scene.close() }
        let reader = scene.reader
        try await scene.settle {
            scene.documentValue("resume.link.0")?.contains("Page 2 of 4") == true
        }
        let detail = try #require(scene.documentValue("resume.link.0"))
        #expect(detail.contains("Pinned offline") && detail.contains("Update available"))
        #expect(detail.contains("Resume saved copy"))
        try scene.snapshot("continue-update-880")
        scene.window.setContentSize(NSSize(width: 480, height: 420))
        try await scene.settle { scene.view.bounds.size == NSSize(width: 480, height: 420) }
        try scene.checkVisibleButtons(["resume.link.0", "resume.all", "welcome.open", "welcome.link"])
        try scene.snapshot("continue-update-480")
        reader.showLibrary()
        try await scene.settle { scene.libraryValue("library.pinned.0")?.contains("Page 2 of 4") == true }
        try #require(scene.element("library.filter.pinned")?.accessibilityPerformPress?() == true)
        let listing = try #require(scene.libraryValue("library.pinned.0"))
        #expect(listing.contains("Pinned offline") && listing.contains("Update available"))
        #expect(listing.contains("Opens saved copy"))
        try await scene.waitForLibraryRowHeight(60)
        try scene.snapshot("library-update-480")
        scene.window.setContentSize(NSSize(width: 880, height: 720))
        try await scene.settle { scene.view.bounds.size == NSSize(width: 880, height: 720) }
        try await scene.waitForLibraryRowHeight(72)
        try scene.snapshot("library-update-880")
        try #require(scene.element("library.done")?.accessibilityPerformPress?() == true)
        try await scene.settle { scene.documentValue("resume.link.0")?.contains("Page 2 of 4") == true }
        try #require(scene.element("resume.link.0")?.accessibilityPerformPress?() == true)
        try await scene.settle { scene.element("link.update.later") != nil && !reader.isOpening }
        #expect(
            reader.display.reading?.revision == old.revision && reader.display.reading?.anchor == hit.position
        )
        #expect(reader.versions.update?.id == update.id && fixture.server.requests.count == 2)
        try #require(scene.element("link.update.later")?.accessibilityPerformPress?() == true)
        try await scene.settle { reader.versions.update?.isDeferred == true && !reader.versions.isDeferring }
        try #require(await reader.finishWrites())
        let id = reader.session.id.uuidString
        reader.close()
        let store = LibraryStore(
            root: fixture.root, scope: .ordinary, now: { [clock = fixture.clock] in clock.withLock { $0 } })
        let cold = OrdinaryScene(
            dark: dark, width: 480, height: 420, restoration: .constant(id),
            client: LinkedLibrary(store: store, route: fixture.server.route))
        defer { cold.close() }
        try await cold.settle { cold.reader.versions.update?.isDeferred == true }
        let reopened = try #require(cold.reader.display.reading)
        #expect(reopened.revision == old.revision && reopened.anchor == hit.position)
        #expect(other.versions.update?.isDeferred == false)
        try #require(cold.element("link.update.view")?.accessibilityPerformPress?() == true)
        try await cold.settle { cold.reader.display.reading?.revision == update.id && !cold.reader.isOpening }
        let mapped = try #require(cold.reader.display.reading)
        #expect(mapped.anchor.page == 2 && mapped.anchor.offset == hit.position.offset)
        #expect(
            other.display.reading?.revision == old.revision && other.display.reading?.anchor == hit.position)
        try #require(await cold.reader.finishWrites())
        cold.reader.showLibrary()
        try await cold.settle { cold.libraryValue("library.pinned.0")?.contains("Page 3 of 5") == true }
        #expect(cold.libraryValue("library.pinned.0")?.contains("Update available") == false)
        #expect(fixture.server.requests.count == 2)
    }
}
