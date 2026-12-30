import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering
import os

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
        await fixture.reader.addBookmark()?.value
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
        #expect(scene.documentValue("manage.hint")?.contains("Link Details") == true)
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
        #expect(detail.contains("Keep the link and your place") && detail.contains("connection"))
        let confirmation = try scene.snapshot("link-remove-download")
        try scene.checkInk(
            in: #require(explanation.accessibilityFrame?()), against: confirmation, excludingLeading: 0,
            trailing: 0)
        try await scene.chooseManagement("remove.cancel")
        #expect(try await fixture.reader.session.bookmarks(in: fixture.store).count == 1)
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
        let warning: String? = scene.element("remove.explanation")?.accessibilityValue?()
        #expect(warning?.contains("saved reading positions") == true)
        #expect(warning?.contains("bookmarks") == false && warning?.contains("delete") == true)
        try scene.snapshot("link-forget")
        try await scene.chooseManagement("remove.confirm")
        try await scene.settle { scene.element("library.empty") != nil }
        #expect(fixture.server.requests.count == 1)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLibraryAndReaderRecognizeAnotherWindowsLivePublisherCheck() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
                .init(304, headers: ["Cache-Control": "max-age=300"]),
            ])
        defer { fixture.close() }
        try await fixture.open()
        fixture.reader.checkFocus { true }
        try await fixture.reader.display.go(to: 1)
        #expect(await fixture.reader.finishWrites())
        let reading = try #require(fixture.reader.display.reading)
        let verified = fixture.now.formatted(date: .numeric, time: .shortened)
        fixture.clock.withLock { $0.addTimeInterval(3600) }
        let permit = try fixture.reader.session.permit()
        let connecting = OSAllocatedUnfairLock(initialState: false)
        let gate = AsyncStream<Void>.makeStream()
        let check = Task {
            try await fixture.client.check(reading.document, permit: permit) { progress in
                guard progress == .connecting else { return }
                connecting.withLock { $0 = true }
                for await _ in gate.stream { break }
            }
        }
        defer {
            gate.continuation.finish()
            check.cancel()
        }
        try await fixture.scene.settle { connecting.withLock { $0 } }
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, client: fixture.client)
        defer { scene.close() }
        try await scene.settle { scene.documentValue("resume.link.0")?.contains("Page 2 of 4") == true }
        let resume = try #require(scene.documentValue("resume.link.0"))
        #expect(resume.contains("Offline copy") && resume.contains(verified))
        #expect(resume.contains("Checking for changes") && !resume.contains("failed"))
        try scene.snapshot("continue-live-check")
        scene.reader.showLibrary()
        try await scene.settle { scene.libraryValue("library.link.0")?.contains("Page 2 of 4") == true }
        let row = try #require(scene.libraryValue("library.link.0"))
        #expect(row.contains("Checking for changes") && !row.contains("failed"))
        #expect(row.contains("Offline copy") && row.contains(verified))
        try scene.snapshot("library-live-check")
        try await scene.chooseManagement("library.link.0.manage")
        try await scene.settle { scene.documentValue("manage.offline")?.contains(verified) == true }
        #expect(scene.documentValue("manage.checking") == "Checking for changes")
        #expect(scene.element("manage.lastFailure") == nil)
        try scene.checkVisibleButtons(["manage.back", "manage.forget", "manage.download"])
        try scene.snapshot("manage-live-check")
        try await scene.chooseManagement("manage.back")
        try await scene.chooseManagement("library.link.0")
        try await scene.settle {
            scene.reader.link.item?.isCheckingPublisher == true && scene.element("link.checking") != nil
        }
        #expect(scene.reader.display.reading?.anchor == reading.anchor && !scene.reader.canCheckForChanges)
        #expect(scene.element("link.checking")?.accessibilityRole?() == .staticText)
        #expect(scene.documentValue("link.checking") == "Checking for changes")
        #expect(scene.element("link.cancelCheck") == nil && scene.element("link.check") == nil)
        #expect(scene.element("link.failure") == nil && scene.element("link.tryAgain") == nil)
        #expect(fixture.server.requests.count == 1)
        try scene.snapshot("reader-live-check")
        gate.continuation.finish()
        #expect(try await check.value == .unchanged)
        try await scene.settle { scene.element("link.check") != nil }
        #expect(scene.element("link.checking") == nil && scene.reader.link.failure == nil)
        #expect(scene.reader.link.item?.publisherVerifiedAt == fixture.now)
        #expect(
            scene.reader.display.reading?.revision == reading.revision && fixture.server.requests.count == 2)
        #expect(await scene.reader.finishWrites())
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLibraryExplainsAFailedCheckAndStillResumesTheVerifiedCopy() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(
                    200, headers: ["Cache-Control": "max-age=60", "ETag": "\"a\""],
                    body: ReferenceManual.pdf(.original)),
                .init(404),
            ])
        defer { fixture.close() }
        try await fixture.open()
        fixture.reader.checkFocus { true }
        try await fixture.reader.display.go(to: 1)
        #expect(await fixture.reader.finishWrites())
        let reading = try #require(fixture.reader.display.reading)
        let verified = fixture.now.formatted(date: .numeric, time: .shortened)
        fixture.clock.withLock { $0.addTimeInterval(3600) }
        let attempted = fixture.now.formatted(date: .abbreviated, time: .shortened)
        try await #require(fixture.reader.link.check()).value
        try await fixture.scene.settle { fixture.reader.link.item?.lastFailure == .notFound }
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, client: fixture.client)
        defer { scene.close() }
        try await scene.settle {
            scene.documentValue("resume.link.0")?.contains("Page 2 of 4") == true
        }
        let resume = try #require(scene.documentValue("resume.link.0"))
        #expect(resume.contains("Offline copy") && resume.contains(verified))
        #expect(resume.contains("Last check failed") && resume.contains("Publisher couldn’t find PDF"))
        try scene.snapshot("continue-failed-check-480")
        scene.reader.showLibrary()
        try await scene.settle { scene.libraryValue("library.link.0")?.contains("Page 2 of 4") == true }
        let checked = try #require(scene.libraryValue("library.link.0"))
        #expect(checked.contains("Last check failed") && checked.contains(verified))
        #expect(!checked.contains("Connection required"))
        try scene.snapshot("library-failed-check-480")
        try await scene.chooseManagement("library.link.0.manage")
        try await scene.settle { scene.documentValue("manage.offline")?.contains(verified) == true }
        let problem = try #require(scene.documentValue("manage.lastFailure"))
        #expect(problem.contains("Publisher couldn’t find PDF") && problem.contains(attempted))
        try scene.checkVisibleButtons(["manage.back", "manage.forget", "manage.download"])
        try scene.snapshot("manage-failed-check-480")
        try await scene.chooseManagement("manage.back")
        try await scene.chooseManagement("library.link.0")
        try await scene.settle { scene.reader.display.reading?.document == reading.document }
        #expect(scene.reader.display.reading?.revision == reading.revision)
        #expect(scene.reader.display.reading?.anchor == reading.anchor && fixture.server.requests.count == 2)
        #expect(await scene.reader.finishWrites())
    }
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinarySceneLibraryNamesAStaleOrFailedOfflinePin(failed: Bool) async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(
                    200, headers: ["Cache-Control": "max-age=90", "ETag": "\"a\""],
                    body: ReferenceManual.pdf(.original)),
                .init(404),
            ])
        defer { fixture.close() }
        try await fixture.open()
        let document = try #require(fixture.reader.display.reading?.document)
        let permit = try fixture.reader.session.permit()
        let date = fixture.now.formatted(date: .numeric, time: .shortened)
        _ = try await fixture.store.pin(document, enabled: true, permit: permit)
        try await fixture.scene.settle { fixture.reader.link.item?.isPinned == true }
        fixture.clock.withLock { $0.addTimeInterval(120) }
        if failed {
            try await #require(fixture.reader.link.check()).value
            try await fixture.scene.settle { fixture.reader.link.item?.lastFailure == .notFound }
        }
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, client: fixture.client)
        defer { scene.close() }
        try await scene.settle { scene.documentValue("resume.link.0")?.contains("Verified") == true }
        let resume = try #require(scene.documentValue("resume.link.0"))
        #expect(resume.contains("Pinned offline") && resume.contains(date))
        #expect(resume.contains("Last check failed") == failed)
        if failed { try scene.snapshot("continue-pinned-check-480") }
        scene.reader.showLibrary()
        try await scene.settle { scene.libraryValue("library.pinned.0")?.contains("Verified") == true }
        let row = try #require(scene.libraryValue("library.pinned.0"))
        #expect(row.contains("Pinned offline") && row.contains(date))
        #expect(row.contains("Last check failed") == failed)
        if failed { try scene.snapshot("library-pinned-check-480") }
        _ = try await fixture.store.pin(document, enabled: false, permit: permit)
        try await scene.settle { scene.libraryValue("library.link.0")?.contains("Verified") == true }
        let unpinned = try #require(scene.libraryValue("library.link.0"))
        #expect(!unpinned.contains("Pinned") && unpinned.contains("Offline copy") && unpinned.contains(date))
        #expect(fixture.server.requests.count == (failed ? 2 : 1))
    }
}
