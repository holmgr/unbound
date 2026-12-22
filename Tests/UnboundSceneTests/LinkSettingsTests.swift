import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

@Test(.hostedScene) @MainActor
func ordinarySceneLinkSettingsPinUntilExpiryAndChangeTheSavedSchedule() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(
                    200, headers: ["Cache-Control": "must-revalidate, max-age=120"],
                    body: ReferenceManual.pdf(.original)),
                .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.original)),
            ])
        defer { fixture.close() }
        try await fixture.open()
        let scene = fixture.scene
        let reader = fixture.reader
        let sheet = NSHostingView(
            rootView: LinkDetails(link: reader.link)
                .environment(\.accessibilityEnabled, true)
                .frame(width: 480, height: 420)
                .background(.background))
        sheet.frame = scene.view.bounds
        scene.view.addSubview(sheet)
        defer { sheet.removeFromSuperview() }
        func element(_ id: String) -> AnyObject? {
            sheet.accessibilityChildrenInNavigationOrder()?.first { $0.accessibilityIdentifier?() == id }
        }
        let bounds = scene.window.convertToScreen(sheet.convert(sheet.bounds, to: nil))
        func control(_ id: String, role: NSAccessibility.Role) throws -> AnyObject {
            let item = try #require(element(id))
            #expect(item.accessibilityRole?() == role)
            let frame = try #require(item.accessibilityFrame?())
            #expect(!frame.isEmpty && bounds.contains(frame))
            return item
        }
        try await scene.settle { element("link.reason") != nil }
        let pin = try control("link.pin", role: .button)
        #expect(pin.accessibilityLabel?() == "Pin for Offline Reading")
        let deadline = fixture.now.addingTimeInterval(120).formatted(date: .abbreviated, time: .standard)
        #expect(fixture.value("link.status")?.contains(deadline) == true)
        let size = try control("link.size", role: .staticText)
        let bytes: Any? = size.accessibilityValue?()
        let count = ReferenceManual.pdf(.original).count
        #expect(reader.link.item?.byteCount == count)
        let expected = Int64(count).formatted(.byteCount(style: .file, spellsOutZero: false))
        #expect(bytes as? String == expected && size.accessibilityLabel?() == "Download size")
        let schedule = try control("link.scheduleChoice", role: .checkBox)
        #expect(schedule.accessibilityLabel?() == "Check automatically")
        let initial: Any? = schedule.accessibilityValue?()
        #expect((initial as? NSNumber)?.boolValue == false)
        try scene.snapshot("link-settings", of: sheet)
        try #require(pin.accessibilityPerformPress?() == true)
        try await scene.settle { reader.link.item?.isPinned == true && !reader.link.isSavingSetting }
        let unpin = try control("link.pin", role: .button)
        #expect(unpin.accessibilityLabel?() == "Remove Pin")
        let automatic = try control("link.scheduleChoice", role: .checkBox)
        try #require(automatic.accessibilityPerformPress?() == true)
        try await scene.settle { reader.link.item?.updates == .automatic && !reader.link.isSavingSetting }
        let active = try control("link.scheduleChoice", role: .checkBox)
        let selected: Any? = active.accessibilityValue?()
        #expect((selected as? NSNumber)?.boolValue == true)
        #expect(fixture.value("link.status")?.contains(deadline) == true)
        try scene.snapshot("link-pinned", of: sheet)
        fixture.clock.withLock { $0.addTimeInterval(120) }
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        try await scene.settle { reader.link.item?.reuse == .connectionRequired }
        #expect(reader.link.item?.isPinned == false && reader.link.item?.pinRequested == true)
        let paused = try control("link.pin", role: .button)
        #expect(element("link.pinPaused") != nil)
        try scene.snapshot("link-pin-expired", of: sheet)
        try #require(paused.accessibilityPerformPress?() == true)
        try await scene.settle { reader.link.item?.pinRequested == false && !reader.link.isSavingSetting }
        #expect(element("link.pin") == nil && element("link.pinPaused") == nil)
        #expect(fixture.server.requests.count == 1)
        try await fixture.open(1)
        try await scene.settle { element("link.reason") != nil && element("link.scheduleChoice") == nil }
        #expect(element("link.size") == nil && element("link.pin") == nil)
        #expect(fixture.server.requests.count == 2)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLinkSettingsRetryTheFailedWriteWithoutReplacingTheOpenPDF() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, body: ReferenceManual.pdf(.original))
            ])
        defer { fixture.close() }
        try await fixture.open()
        let scene = fixture.scene
        let reader = fixture.reader
        let item = try #require(reader.link.item)
        let focus = try #require(reader.display.focus)
        let files = FileManager.default
        let destination = files.temporaryDirectory.appending(component: UUID().uuidString)
        try files.moveItem(at: fixture.root, to: destination)
        defer { try? files.removeItem(at: destination) }
        try Data([1]).write(to: fixture.root)
        let failure = try #require(reader.link.change(.pin(true), for: item))
        await failure.value
        #expect(reader.hasPendingWrites && reader.link.status == .unavailable)
        #expect(!reader.canCheckForChanges && reader.needsLinkRetry)
        try files.removeItem(at: fixture.root)
        try files.moveItem(at: destination, to: fixture.root)
        try await scene.settle { scene.element("link.status") != nil }
        let retry = try #require(scene.element("link.retrySetting"))
        #expect(retry.accessibilityLabel?() == "Retry Saving Link Change")
        #expect(scene.element("link.retryStatus") == nil)
        let frame = try #require(retry.accessibilityFrame?())
        let bounds = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
        #expect(!frame.isEmpty && bounds.contains(frame))
        try #require(retry.accessibilityPerformPress?() == true)
        try await scene.settle { reader.link.item?.isPinned == true && !reader.hasPendingWrites }
        #expect(reader.link.settingFailure == nil && reader.display.focus?.id == focus.id)
        #expect(
            reader.display.reading?.revision == item.revision && scene.element("link.retrySetting") == nil)
        #expect(fixture.server.requests.count == 1)
    }
}
