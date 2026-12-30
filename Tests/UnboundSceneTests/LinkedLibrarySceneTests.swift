import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

extension OrdinaryScene {
    func libraryRow(_ identifier: String) -> AnyObject? {
        listRow(identifier, whenOpen: "library.done")
    }

    /// An offscreen List can mount each row in a separate hosting view.
    /// Use the normal navigation tree for all modal visibility checks.
    func listRow(_ identifier: String, whenOpen control: String) -> AnyObject? {
        guard element(control) != nil else { return nil }
        if let item = element(identifier) { return item }
        // When opened above a mounted PDF, the first scroll view may
        // belong to the reading surface. Select the list's own table.
        guard let list = child(NSTableView.self)?.enclosingScrollView, !list.isHiddenOrHasHiddenAncestor
        else { return nil }
        var queue: [AnyObject] = [list]
        var seen = Set<ObjectIdentifier>()
        while let node = queue.popLast(), seen.count < 1024 {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == identifier { return node }
            if let view = node as? NSView, !view.isHiddenOrHasHiddenAncestor {
                queue.append(contentsOf: view.subviews)
            }
            if let children = node.accessibilityChildrenInNavigationOrder?() as NSArray? {
                for child in children { queue.append(child as AnyObject) }
            }
        }
        return nil
    }

    func libraryValue(_ id: String, whenOpen control: String = "library.done") -> String? {
        guard let item = listRow(id, whenOpen: control) else { return nil }
        let value: Any? = item.accessibilityValue?()
        return value as? String
    }
}

@Test(.hostedScene) @MainActor
func privateSavedRowWithholdsItsAccessibilityDetailsAtExpiry() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let server = try await LocalPublisher.start([.init(200, body: ReferenceManual.pdf(.original))])
    defer { server.stop() }
    let store = LibraryStore(root: root, scope: .protected)
    let session = WindowSession(scope: .protected, authenticator: SceneOwner())
    defer { session.close() }
    let clock = FixtureWindowClock()
    let controller = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
    let protection = try #require(controller)
    await protection.unlock()?.value
    let client = LinkedLibrary(store: store, route: server.route)
    _ = try await session.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
    let row = try #require(try await store.linkedItems(permit: session.permit()).first)
    let pdf = SavedPDF(
        document: .link(row), download: LibraryDownload(), needsLocation: false, publisherRecovery: false)
    clock.advance(.seconds(299), deliver: false)
    let described = pdf.date != nil && pdf.details.contains("Checked ")
    try #require(described)
    clock.advance(.seconds(1), deliver: false)
    let hidden = pdf.details.isEmpty && pdf.date == nil
    #expect(hidden && protection.state == .unlocked)
    protection.lock()
    await protection.unlock()?.value
    let stillHidden = pdf.details.isEmpty && pdf.date == nil
    #expect(stillHidden && server.requests.count == 1)
}

@Test(.hostedScene) @MainActor
func ordinarySceneLinkedLibraryShowsPinsAndSavedStatusAndReopensWithoutARequest() async throws {
    for dark in [false, true] {
        let pdf = ReferenceManual.pdf(.original)
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, headers: ["Cache-Control": "max-age=3600"], body: pdf),
                .init(200, headers: ["Cache-Control": "no-cache"], body: pdf),
            ])
        defer { fixture.close() }
        try await fixture.open()
        let pinned = try #require(fixture.reader.display.reading?.document)
        _ = try await fixture.store.pin(pinned, enabled: true, permit: fixture.reader.session.permit())
        fixture.clock.withLock { $0.addTimeInterval(60) }
        try await fixture.open(1)
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, client: fixture.client)
        defer { scene.close() }
        try await scene.settle { scene.reader.library.linkedItems.count == 2 }
        scene.reader.showLibrary()
        try await scene.settle { scene.element("library.done") != nil }
        #expect(scene.element("library.empty") == nil)
        try await scene.settle {
            scene.libraryValue("library.pinned.0")?.contains("Pinned offline") == true
                && scene.libraryValue("library.link.0")?.contains("Connection required") == true
        }
        let row = try #require(scene.libraryRow("library.pinned.0"))
        let label = try #require(row.accessibilityLabel?())
        let value = try #require(scene.libraryValue("library.pinned.0"))
        #expect(label == "A Field Guide to Tides" && row.accessibilityRole?() == .button)
        #expect(
            value.contains("manuals.example.com") && value.contains("Checked") && value.contains("Manual"))
        #expect(!value.contains("private="))
        let available = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
        for name in ["library.pinned.0", "library.link.0"] {
            let frame = try #require(scene.libraryRow(name)?.accessibilityFrame?())
            #expect(available.contains(frame) && frame.height >= 32)
        }
        let pixels = try scene.snapshot("linked-library")
        let frame = try #require(row.accessibilityFrame?())
        try scene.checkInk(in: frame, against: pixels, excludingLeading: 46, trailing: 12)
        #expect(fixture.server.requests.count == 2)
        try #require(row.accessibilityPerformPress?() == true)
        try await scene.settle { scene.reader.display.reading?.document == pinned }
        #expect(scene.reader.libraryID == nil && scene.element("library.done") == nil)
        #expect(await scene.reader.finishWrites())
        #expect(fixture.server.requests.count == 2)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLinkedLibraryRechecksExpiryOnWakeAndKeepsThePinReachable() async throws {
    for dark in [false, true] {
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(
                    200, headers: ["Cache-Control": "must-revalidate, max-age=60"],
                    body: ReferenceManual.pdf(.original))
            ])
        defer { fixture.close() }
        try await fixture.open()
        let document = try #require(fixture.reader.display.reading?.document)
        _ = try await fixture.store.pin(document, enabled: true, permit: fixture.reader.session.permit())
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, client: fixture.client)
        defer { scene.close() }
        try await scene.settle { scene.reader.library.pinnedLinks.count == 1 }
        scene.reader.showLibrary()
        try await scene.settle {
            scene.libraryValue("library.pinned.0")?.contains("Pinned offline until") == true
        }
        try scene.snapshot("linked-library-until")
        fixture.clock.withLock { $0.addTimeInterval(60) }
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        try await scene.settle {
            scene.libraryValue("library.pinned.0")?.contains("Connection required") == true
        }
        try scene.snapshot("linked-library-expired")
        #expect(scene.libraryValue("library.pinned.0")?.contains("Pinned offline") == false)
        #expect(scene.libraryValue("library.pinned.0")?.contains("Pin paused") == true)
        #expect(scene.libraryValue("library.pinned.0")?.contains("Reconnect…") == true)
        try #require(scene.element("library.done")?.accessibilityPerformPress?() == true)
        try await scene.settle {
            scene.documentValue("resume.link.0")?.hasPrefix("Reconnect…") == true
        }
        let image = try scene.snapshot("continue-expired-480")
        let reconnect = try #require(scene.element("resume.link.0")?.accessibilityFrame?())
        let library = try #require(scene.element("resume.all")?.accessibilityFrame?())
        #expect(library.minX > reconnect.maxX)
        // Without a saved position, keep the explanation above its action.
        let status = NSRect(x: reconnect.minX, y: reconnect.maxY + 10, width: reconnect.width, height: 18)
        try scene.checkInk(in: status, against: image, excludingLeading: 12, trailing: 12)
        try #require(scene.element("resume.link.0")?.accessibilityPerformPress?() == true)
        try await scene.settle { scene.documentValue("open.publisher") == "manuals.example.com" }
        #expect(scene.element("open.retry")?.accessibilityLabel?() == "Reconnect")
        #expect(fixture.server.requests.count == 1)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneContinuesLinkedPDFsBesideLocalFilesAndNeverDisplaysTheQuery() async throws {
    for dark in [false, true] {
        let pdf = ReferenceManual.pdf(.original)
        let fixture = try await PublisherScene(
            dark: dark,
            replies: [
                .init(200, body: pdf), .init(200, headers: ["Cache-Control": "no-cache"], body: pdf),
                .init(200, body: pdf),
            ])
        defer { fixture.close() }
        try await fixture.open()
        fixture.clock.withLock { $0.addTimeInterval(60) }
        let file = fixture.root.appending(component: "The Harbor Almanac.pdf")
        try pdf.write(to: file)
        await fixture.reader.openFile(file).value
        await fixture.reader.remember()?.value
        fixture.clock.withLock { $0.addTimeInterval(60) }
        try await fixture.open(1)
        fixture.clock.withLock { $0.addTimeInterval(60) }
        try await fixture.open(2)
        let active = try #require(fixture.reader.display.reading?.document)
        fixture.reader.checkFocus { true }
        try await fixture.reader.display.go(to: 1)
        #expect(await fixture.reader.finishWrites())
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, client: fixture.client)
        defer { scene.close() }
        try await scene.settle { scene.reader.library.recents.count == 4 }
        try await scene.settle {
            scene.documentValue("resume.link.0")?.contains("Page 2 of 4") == true
                && scene.documentValue("resume.link.1")?.contains("Connection required") == true
                && scene.documentValue("resume.link.3")?.contains("Offline copy") == true
        }
        let bounds = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
        for id in ["resume.link.0", "resume.link.1", "resume.file.2", "resume.link.3", "resume.all"] {
            let item = try #require(scene.element(id))
            #expect(item.accessibilityRole?() == .button)
            let frame = try #require(item.accessibilityFrame?())
            #expect(bounds.contains(frame))
            #expect(frame.height >= 22)
            let value: Any? = item.accessibilityValue?()
            let safe = [item.accessibilityLabel?(), item.accessibilityHelp?(), value as? String]
                .compactMap { $0 }.allSatisfy { !$0.contains("private=") }
            #expect(safe)
        }
        let link = try #require(scene.element("resume.link.0"))
        #expect(link.accessibilityLabel?() == "A Field Guide to Tides")
        let detail: Any? = link.accessibilityValue?()
        #expect((detail as? String)?.contains("manuals.example.com") == true)
        #expect(scene.element("resume.link.1")?.accessibilityLabel?() == "manuals.example.com")
        #expect(scene.element("resume.file.2")?.accessibilityLabel?() == file.lastPathComponent)
        let pixels = try scene.snapshot("linked-continue")
        let frame = try #require(link.accessibilityFrame?())
        try scene.checkInk(in: frame, against: pixels, excludingLeading: 40, trailing: 28)
        try #require(scene.element("resume.link.1")?.accessibilityPerformPress?() == true)
        try await scene.settle { scene.element("open.retry") != nil }
        #expect(scene.documentValue("open.publisher") == "manuals.example.com")
        #expect(fixture.server.requests.count == 3)
        #expect(scene.documentValue("resume.link.0")?.hasPrefix("Resume") == true)
        #expect(scene.documentValue("resume.link.1")?.hasPrefix("Manage") == true)
        try scene.checkVisibleButtons([
            "open.retry", "open.dismiss", "resume.link.0", "resume.link.1", "resume.file.2",
            "resume.link.3", "resume.all", "welcome.open", "welcome.link",
        ])
        try scene.snapshot("continue-reconnect-480")
        try #require(scene.element("open.dismiss")?.accessibilityPerformPress?() == true)
        try await scene.settle { scene.element("open.retry") == nil }
        #expect(scene.documentValue("resume.link.1")?.hasPrefix("Reconnect…") == true)
        try #require(scene.element("resume.link.0")?.accessibilityPerformPress?() == true)
        try await scene.settle { scene.reader.display.reading?.document == active }
        #expect(scene.reader.display.reading?.anchor.page == 1)
        #expect(await scene.reader.finishWrites())
        #expect(fixture.server.requests.count == 3)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLinkedLibraryFindsTheActiveListAboveTheReadersOwnScrollView() async throws {
    let fixture = try await PublisherScene(
        dark: false,
        replies: [
            .init(200, headers: ["Cache-Control": "public"], body: ReferenceManual.pdf(.original))
        ])
    defer { fixture.close() }
    try await fixture.open()
    let scene = fixture.scene
    await scene.reader.loadRecentFiles()
    scene.reader.showLibrary()
    try await scene.settle {
        scene.element("library.done") != nil && scene.child(NSTableView.self) != nil
    }
    #expect(scene.child(NSScrollView.self) !== scene.child(NSTableView.self)?.enclosingScrollView)
    #expect(scene.element("link.status") == nil)
    try await scene.settle { scene.libraryRow("library.link.0") != nil }
    let link = try #require(scene.libraryRow("library.link.0"))
    #expect(link.accessibilityLabel?() == "A Field Guide to Tides" && link.accessibilityRole?() == .button)
    #expect(fixture.server.requests.count == 1)
}

@Test(.hostedScene) @MainActor
func ordinarySceneLibraryReconnectsAnExpiredPinOnlyAfterHostDisclosure() async throws {
    for dark in [false, true] {
        let fixture = try await LibraryCollection(additionalReplies: [
            .init(404), .init(304, headers: ["Cache-Control": "must-revalidate, max-age=600"]),
        ])
        defer { fixture.close() }
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, client: fixture.client)
        defer { scene.close() }
        let reader = scene.reader
        try await scene.waitForRecentCovers()
        let pin = try #require(reader.library.pinnedLinks.last)
        try #require(pin.host == "lab.example.com" && pin.position == nil)
        reader.showLibrary()
        try await scene.settle { scene.element("library.filter.pinned") != nil }
        try #require(scene.element("library.filter.pinned")?.accessibilityPerformPress?() == true)
        try await scene.settle {
            scene.libraryValue("library.pinned.2")?.contains("Pin paused") == true
        }
        let row = try #require(scene.libraryRow("library.pinned.2"))
        #expect(scene.libraryValue("library.pinned.2")?.contains("Reconnect…") == true)
        #expect(fixture.server.requests.count == 4)
        try #require(row.accessibilityPerformPress?() == true)
        try await scene.settle { scene.documentValue("open.publisher") == "lab.example.com" }
        #expect(reader.display.reading == nil && reader.libraryID == nil)
        #expect(fixture.server.requests.count == 4)
        try scene.checkVisibleButtons([
            "open.retry", "open.dismiss", "resume.link.0", "resume.file.1", "resume.link.2",
            "resume.link.3", "resume.all", "welcome.open", "welcome.link",
        ])
        try await scene.waitForRecentCovers()
        try scene.snapshot("recover-pin-480")
        try #require(scene.element("open.retry")?.accessibilityPerformPress?() == true)
        try await scene.settle { reader.problem == .publisher(.missing) && !reader.isOpening }
        #expect(scene.documentValue("open.publisher") == "lab.example.com")
        #expect(reader.library.pinnedLinks.last?.id == pin.id && fixture.server.requests.count == 5)
        try await scene.waitForRecentCovers()
        try scene.snapshot("recover-pin-failed-480")
        try #require(scene.element("open.retry")?.accessibilityPerformPress?() == true)
        try await scene.settle {
            reader.display.reading?.document == pin.id && reader.link.item?.isPinned == true
        }
        #expect(reader.display.reading?.revision == pin.revision && reader.display.reading?.anchor.page == 1)
        #expect(scene.element("open.publisher") == nil && fixture.server.requests.count == 6)
        #expect(await reader.finishWrites())
    }
}
