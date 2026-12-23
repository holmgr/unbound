import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

@Test(.hostedScene) @MainActor
func ordinarySceneTransferReportsThePublisherAndCanCancelOrRetryAtMinimumWidth() async throws {
    for dark in [false, true] {
        let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root, scope: .ordinary)
        let server = try await LocalPublisher.start([
            .init(200, body: Data([1]), hold: true), .init(404),
            .init(200, body: ReferenceManual.pdf(.original)),
        ])
        defer { server.stop() }
        let scene = OrdinaryScene(
            dark: dark, width: 480, height: 420,
            client: LinkedLibrary(store: store, route: server.route))
        defer { scene.close() }
        let reader = scene.reader
        let draft = try #require(reader.enterLink("https://manuals.example.com/book?private=query"))
        let task = try #require(reader.submitLink(draft))
        defer { reader.cancelOpen() }
        try await server.waitForRequest(1)
        try await scene.settle { reader.transfer == .receiving(bytes: 1, total: 2) }
        let publisher = try #require(scene.element("open.host"))
        let host: Any? = publisher.accessibilityValue?()
        #expect(publisher.accessibilityLabel?() == "Publisher")
        #expect(host as? String == "manuals.example.com")
        let activity = try #require(scene.element("open.progress"))
        #expect(activity.accessibilityRole?() == .progressIndicator)
        #expect(activity.accessibilityLabel?() == "Downloading PDF")
        let progress: Any? = activity.accessibilityValue?()
        #expect((progress as? NSNumber)?.doubleValue == 0.5)
        let amount = try #require(scene.element("open.received"))
        #expect(amount.accessibilityLabel?() == "Downloaded")
        let detail: Any? = amount.accessibilityValue?()
        #expect((detail as? String)?.contains(0.5.formatted(.percent)) == true)
        let cancel = try #require(scene.element("open.cancel"))
        let bounds = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
        for item in [publisher, activity, amount, cancel] {
            let frame = try #require(item.accessibilityFrame?())
            #expect(!frame.isEmpty && bounds.contains(frame))
        }
        let frame = try #require(activity.accessibilityFrame?())
        let bar = scene.view.convert(scene.window.convertFromScreen(frame), from: nil)
        let picture = try scene.snapshot("link-transfer")
        let scale = CGFloat(picture.pixelsWide) / scene.view.bounds.width
        let y = Int((scene.view.isFlipped ? bar.midY : scene.view.bounds.height - bar.midY) * scale)
        func luminance(at fraction: CGFloat) throws -> CGFloat {
            let x = Int((bar.minX + fraction * bar.width) * scale)
            let color = try #require(picture.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            func linear(_ value: CGFloat) -> CGFloat {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent)
                + 0.0722 * linear(color.blueComponent)
        }
        let first = try luminance(at: 0.25)
        let track = try luminance(at: 0.75)
        #expect((max(first, track) + 0.05) / (min(first, track) + 0.05) >= 3)
        #expect(try abs(luminance(at: 0.45) - first) < 0.05)
        #expect(try abs(luminance(at: 0.55) - track) < 0.05)
        try #require(cancel.accessibilityPerformPress?() == true)
        await task.value
        try await scene.settle { scene.element("open.progress") == nil && !reader.isOpening }
        #expect(reader.problem == nil && reader.display.reading == nil)
        let second = try #require(reader.enterLink("https://manuals.example.com/book"))
        try second.choose(.manualOnly)
        let broken = try #require(reader.submitLink(second))
        await broken.value
        try await scene.settle { scene.element("open.retry") != nil }
        #expect(reader.problem == .publisher(.missing))
        #expect(scene.element("open.host") == nil && scene.element("open.progress") == nil)
        try scene.snapshot("link-retry")
        let retry = try #require(scene.element("open.retry"))
        try #require(retry.accessibilityPerformPress?() == true)
        try await scene.settle { reader.display.reading?.origin == .linked && !reader.isOpening }
        #expect(reader.problem == nil && server.requests.count == 3)
        #expect(await reader.finishWrites())
    }
}

@Test
func transferSummaryNeverTreatsUnknownLengthOrPartialBytesAsComplete() throws {
    let connecting = TransferSummary(.connecting)
    #expect(connecting.title == "Connecting" && connecting.amount == nil && connecting.fraction == nil)
    for total in [nil, 0] as [Int?] {
        let applying = TransferSummary(.receiving(bytes: 2048, total: total))
        #expect(applying.fraction == nil)
        #expect(applying.amount == Int64(2048).formatted(.byteCount(style: .file, spellsOutZero: false)))
    }
    let partial = TransferSummary(.receiving(bytes: 9999, total: 10000))
    #expect(partial.fraction == 0.9999)
    #expect(partial.amount?.contains(0.99.formatted(.percent.precision(.fractionLength(0)))) == true)
    let exact = TransferSummary(.receiving(bytes: 29, total: 100))
    #expect(exact.amount?.contains(0.29.formatted(.percent.precision(.fractionLength(0)))) == true)
    let complete = TransferSummary(.receiving(bytes: 10000, total: 10000))
    #expect(complete.fraction == 1)
    let checking = TransferSummary(.verifying)
    #expect(checking.title == "Checking PDF" && checking.fraction == nil && checking.amount == nil)
}

@Test(.hostedScene) @MainActor
func transferSummaryKeepsLongHostsReadableInRightToLeftAndUnknownSizeStates() async throws {
    let source = String(repeating: "long-label.", count: 16) + "example.com"
    for phase in [TransferProgress.connecting, .receiving(bytes: 262144, total: nil), .verifying] {
        var cancelled = false
        let host = ShieldedHost(dark: true) {
            OpeningStatus(host: source, transfer: phase) { cancelled = true }
                .environment(\.layoutDirection, .rightToLeft)
        }
        defer { host.window.close() }
        try await host.settle { host.element("open.progress") != nil }
        let title = try #require(host.element("open.host"))
        let value: Any? = title.accessibilityValue?()
        #expect(value as? String == source)
        let bar = try #require(host.element("open.progress"))
        // ProgressView exposes indeterminate work as AXBusyIndicator.
        // The known-length case above must instead expose a numeric value.
        #expect(bar.accessibilityRole?() == .busyIndicator)
        #expect(bar.accessibilityLabel?() == TransferSummary(phase).title)
        let cancel = try #require(host.element("open.cancel"))
        for item in [title, bar, cancel] {
            let frame = try #require(item.accessibilityFrame?())
            #expect(!frame.isEmpty && host.available.contains(frame))
        }
        if case .receiving = phase {
            let amount = try #require(host.element("open.received"))
            let bytes: Any? = amount.accessibilityValue?()
            #expect(bytes as? String == TransferSummary(phase).amount)
        } else {
            #expect(host.element("open.received") == nil)
        }
        try #require(host.press("open.cancel"))
        #expect(cancelled)
    }
}
