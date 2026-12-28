import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

@Test(.hostedScene) @MainActor
func ordinaryScenePublisherCheckAllowsCancelAndRetryAtTheMinimumWidth() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
                .init(200, body: Data([1]), hold: true), .init(404),
                .init(304, headers: ["Cache-Control": "max-age=300"]),
                .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.original)),
            ])
        defer { fixture.close() }
        let reader = fixture.reader
        let scene = fixture.scene
        try await fixture.open()
        let before = try #require(reader.display.reading)
        let focus = try #require(reader.display.focus)
        let bounds = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
        func button(_ identifier: String) throws -> AnyObject {
            let item = try #require(scene.element(identifier))
            #expect(item.accessibilityRole?() == .button)
            let frame = try #require(item.accessibilityFrame?())
            #expect(!frame.isEmpty && bounds.contains(frame))
            return item
        }
        let check = try button("link.check")
        #expect(check.accessibilityLabel?() == "Check for Changes")
        #expect(reader.canCheckForChanges)
        let status = try button("link.status")
        let firstFrame = try #require(status.accessibilityFrame?())
        try #require(check.accessibilityPerformPress?() == true)
        try await fixture.server.waitForRequest(2)
        try await scene.settle { scene.element("link.cancelCheck") != nil }
        #expect(scene.element("link.check") == nil && reader.link.isChecking)
        #expect(!reader.canCheckForChanges)
        #expect(scene.element("link.checking") != nil)
        let cancel = try button("link.cancelCheck")
        try scene.snapshot("link-checking")
        try #require(cancel.accessibilityPerformPress?() == true)
        try await scene.settle { !reader.link.isChecking && scene.element("link.tryAgain") != nil }
        #expect(reader.link.failure == .interrupted && reader.problem == nil)
        fixture.clock.withLock { $0.addTimeInterval(3600) }
        let retry = try button("link.tryAgain")
        try #require(retry.accessibilityPerformPress?() == true)
        try await scene.settle { !reader.link.isChecking && reader.link.failure == .notFound }
        #expect(fixture.value("link.failure") == "Publisher couldn’t find PDF")
        let reason = try #require(scene.element("link.failure")?.accessibilityFrame?())
        #expect(bounds.contains(reason) && reason.height > 0)
        let time = fixture.now.formatted(date: .abbreviated, time: .shortened)
        let details = ShieldedHost(dark: dark) { LinkDetails(link: reader.link) }
        defer { details.window.close() }
        try await details.settle { details.element("link.attempt") != nil }
        let attempt = try #require(details.element("link.attempt"))
        let value: Any? = attempt.accessibilityValue?()
        #expect(value as? String == time)
        #expect(reader.link.item?.lastAttempt == fixture.now)
        #expect(details.fits("link.failureReason"))
        let failed = try button("link.status")
        let failedFrame = try #require(failed.accessibilityFrame?())
        #expect(abs(failedFrame.height - firstFrame.height) < 1)
        #expect(attempt.accessibilityLabel?() == "Last attempt")
        try scene.snapshot("link-check-failed")
        let again = try button("link.tryAgain")
        try #require(again.accessibilityPerformPress?() == true)
        try await scene.settle { !reader.link.isChecking && fixture.value("link.status") == "Offline ready" }
        #expect(scene.element("link.failure") == nil && scene.element("link.tryAgain") == nil)
        #expect(reader.link.failure == nil && reader.link.item?.publisherVerifiedAt == fixture.now)
        #expect(
            reader.display.reading?.revision == before.revision
                && reader.display.reading?.anchor == before.anchor)
        #expect(reader.display.focus?.id == focus.id)
        #expect(fixture.server.requests.count == 4)
        #expect(fixture.server.requests.dropFirst().allSatisfy { $0.fields["if-none-match"] == "\"a\"" })
        try await fixture.open(1)
        #expect(reader.link.status == .temporary && scene.element("link.check") == nil)
        #expect(!reader.canCheckForChanges)
        reader.checkForChanges()
        #expect(fixture.server.requests.count == 5 && !reader.link.isChecking)
    }
}

@Test(.hostedScene) @MainActor
func ordinaryScenePublisherCheckStaysLocalAfterSwitchingToAFile() async throws {
    let fixture = try await PublisherScene(
        dark: false,
        replies: [
            .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original))
        ])
    defer { fixture.close() }
    let reader = fixture.reader
    try await fixture.open()
    let file = fixture.root.appending(component: "Gauge.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    await reader.openFile(file).value
    try await fixture.scene.settle { reader.canCheckForChanges }
    #expect(reader.display.reading?.origin == .local && reader.link.status == .inactive)
    #expect(fixture.scene.element("link.status") == nil && fixture.scene.element("link.check") == nil)
    try ReferenceManual.pdf(.inserted).write(to: file, options: .atomic)
    reader.checkForChanges()
    try await fixture.scene.settle { reader.changes.hasOffer }
    #expect(!reader.link.isChecking && fixture.server.requests.count == 1)
}

@Test
func publisherCheckReasonsGiveSeparateRemediesWithoutSourceData() {
    let failures: [CheckFailure] = [
        .invalidPDF, .notFound, .interrupted, .timedOut, .offline, .storage, .policy, .unavailable,
    ]
    #expect(Set(failures.map(\.explanation)).count == failures.count)
    #expect(Set(failures.map(\.summary)).count == failures.count)
    #expect(failures.allSatisfy { !$0.summary.isEmpty && !$0.explanation.isEmpty })
}
