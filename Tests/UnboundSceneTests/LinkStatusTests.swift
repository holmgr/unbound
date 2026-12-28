import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering
import os

@testable import UnboundViews

@MainActor final class PublisherScene {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let server: LocalPublisher
    let store: LibraryStore
    let scene: OrdinaryScene
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_744_170_000))
    var now: Date { clock.withLock { $0 } }
    var reader: ReaderWindow { scene.reader }
    let client: LinkedLibrary

    init(dark: Bool, replies: [LocalPublisher.Reply], width: CGFloat = 480) async throws {
        server = try await LocalPublisher.start(replies)
        store = LibraryStore(root: root, scope: .ordinary, now: { [clock] in clock.withLock { $0 } })
        client = LinkedLibrary(store: store, route: server.route)
        scene = OrdinaryScene(dark: dark, width: width, height: 420, client: client)
    }

    func close() {
        scene.close()
        server.stop()
        try? FileManager.default.removeItem(at: root)
    }

    func open(
        _ index: Int = 0, host: String = "manuals.example.com", updates: UpdatePreference = .manualOnly
    ) async throws {
        let address = "https://\(host)/book?private=\(index)"
        let draft = try #require(reader.enterLink(address))
        try draft.choose(updates)
        let task = try #require(reader.submitLink(draft))
        await task.value
        try await scene.settle {
            self.reader.link.status == .ready || self.reader.link.status == .temporary
        }
        #expect(await reader.finishWrites())
    }

    func value(_ identifier: String) -> String? {
        guard let element = scene.element(identifier) else { return nil }
        let value: Any? = element.accessibilityValue?()
        return value as? String
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneOfflineStatusFollowsThePolicyAndExpiresAtWakeWithoutReopening() async throws {
    let policies = ["max-age=90", "public", "no-cache", "no-store", "max-age=120, must-revalidate"]
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: policies.map {
                .init(200, headers: ["Cache-Control": $0], body: ReferenceManual.pdf(.original))
            })
        defer { fixture.close() }
        let scene = fixture.scene
        let date = fixture.now.formatted(date: .abbreviated, time: .shortened)
        let deadline = fixture.now.addingTimeInterval(120).formatted(date: .abbreviated, time: .standard)
        let labels = [
            "Offline ready", "Offline copy · Verified \(date)", "Connection required", "Online only",
            "Offline until \(deadline)",
        ]
        for (index, label) in labels.enumerated() {
            try await fixture.open(index)
            let badge = try #require(scene.element("link.status"))
            try await scene.settle { fixture.value("link.status") == label }
            #expect(badge.accessibilityLabel?() == "Link details")
            #expect(badge.accessibilityRole?() == .button)
            let bounds = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
            let frame = try #require(badge.accessibilityFrame?())
            #expect(!frame.isEmpty && bounds.contains(frame))
            #expect(fixture.server.requests.count == index + 1)
            let pixels = try scene.snapshot("link-status-\(index)")
            try scene.checkInk(in: frame, against: pixels, excludingLeading: 28, trailing: 21)
        }
        let reading = try #require(fixture.reader.display.reading)
        fixture.clock.withLock { $0.addTimeInterval(120) }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        try await scene.settle { fixture.value("link.status") == "Connection required" }
        #expect(fixture.reader.display.reading?.revision == reading.revision)
        #expect(fixture.reader.display.reading?.anchor == reading.anchor)
        #expect(fixture.server.requests.count == policies.count)
        try scene.snapshot("link-expired")
    }
}

extension OrdinaryScene {
    /// Measure the text strokes inside an accessibility frame, excluding
    /// adjacent symbols. Compare against the empty margin in the same row.
    func checkInk(
        in frame: NSRect, against bitmap: NSBitmapImageRep, excludingLeading: CGFloat, trailing: CGFloat,
        minimum: CGFloat = 4.5
    ) throws {
        let local = view.convert(window.convertFromScreen(frame), from: nil)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let minX = Int((local.minX + excludingLeading) * scale)
        let maxX = Int((local.maxX - trailing) * scale)
        let y = Int((view.isFlipped ? local.midY : view.bounds.height - local.midY) * scale)
        let radius = Int(min(9, local.height / 2) * scale)
        try #require(minX > 0 && maxX < bitmap.pixelsWide && maxX > minX)
        try #require(y - radius >= 0 && y + radius < bitmap.pixelsHigh)
        func luminance(_ x: Int, _ y: Int) throws -> CGFloat {
            let color = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            func linear(_ value: CGFloat) -> CGFloat {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent)
                + 0.0722 * linear(color.blueComponent)
        }
        let background = try luminance(4, y)
        var strokes = 0
        for row in (y - radius)...(y + radius) {
            for x in minX..<maxX {
                let ink = try luminance(x, row)
                if (max(ink, background) + 0.05) / (min(ink, background) + 0.05) >= minimum {
                    strokes += 1
                }
            }
        }
        #expect(strokes >= 5)
    }
}

@Test(.hostedScene) @MainActor
func linkDetailsNameThePublisherAndExplainOfflineRestrictionsInBothDirections() async throws {
    for dark in [false, true] {
        let owned = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: ["Cache-Control": "no-cache"], body: ReferenceManual.pdf(.original)),
                .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.original)),
            ])
        defer { owned.close() }
        for index in 0...1 {
            try await owned.open(index)
            let details = ShieldedHost(dark: dark) {
                LinkDetails(link: owned.reader.link)
                    .environment(\.layoutDirection, dark ? .rightToLeft : .leftToRight)
            }
            defer { details.window.close() }
            try await details.settle { details.element("link.reason") != nil }
            let publisher = try #require(details.element("link.publisher"))
            let value: Any? = publisher.accessibilityValue?()
            #expect(value as? String == "manuals.example.com")
            #expect(details.fits("link.publisher") && details.fits("link.reason"))
            let reason = try #require(details.element("link.reason"))
            let name: Any? = reason.accessibilityValue?()
            #expect((name as? String)?.contains(index == 0 ? "successful check" : "won’t be saved") == true)
            if index == 0 {
                #expect(details.fits("link.verified") && details.fits("link.sourceVerified"))
            } else {
                #expect(
                    details.element("link.verified") == nil && details.element("link.sourceVerified") == nil)
            }
        }
    }
}
