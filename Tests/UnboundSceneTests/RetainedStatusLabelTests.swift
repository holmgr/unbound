import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

private enum StatusLabel: String, CaseIterable {
    case file = "saved.file"
    case download = "open.host"
    case reconnect = "open.publisher"
}

// Only retain elements reachable by navigating the window. Looking through
// the backing views would also find text hidden behind the review panel.
@MainActor private func visibleLabels(in window: NSWindow) -> [AnyObject] {
    var pending: [AnyObject] = [window]
    var seen = Set<ObjectIdentifier>()
    var labels: [AnyObject] = []
    while let node = pending.popLast(), seen.count < 1024 {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityRole?() == .staticText { labels.append(node) }
        if let children = node.accessibilityChildrenInNavigationOrder?() as NSArray? {
            for child in children { pending.append(child as AnyObject) }
        }
    }
    return labels
}

@Test(.hostedScene, arguments: StatusLabel.allCases) @MainActor
private func retainedPrivateStatusLabelBelongsToOnePresentation(_ source: StatusLabel) async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let marker = UUID().uuidString.lowercased()
    let expected = marker + (source == .file ? ".pdf" : ".example.com")
    let publisher: LocalPublisher?
    switch source {
    case .file: publisher = nil
    case .download:
        publisher = try await LocalPublisher.start(
            Array(repeating: .init(200, body: Data([1]), hold: true), count: 3))
    case .reconnect:
        publisher = try await LocalPublisher.start([
            .init(200, headers: ["Cache-Control": "no-cache"], body: ReferenceManual.pdf(.original))
        ])
    }
    defer { publisher?.stop() }
    let session = WindowSession(scope: .protected, authenticator: SceneOwner())
    let clock = FixtureWindowClock()
    // Keep the tree mounted so the value must be withdrawn before any redraw.
    let controller = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
    let protection = try #require(controller)
    let store = LibraryStore(root: root.appending(component: "Library"), scope: .protected)
    let client = publisher.map { LinkedLibrary(store: store, route: $0.route) } ?? LinkedLibrary(store: store)
    let reader = ReaderWindow(session: session, client: client)
    defer { reader.close() }

    func submit() throws -> Task<Void, Never> {
        let draft = try #require(reader.enterLink("https://" + expected + "/book"))
        try draft.choose(.manualOnly)
        return try #require(reader.submitLink(draft))
    }

    if source != .download {
        try await #require(protection.unlock()).value
        let file = root.appending(component: expected)
        if source == .file {
            try ReferenceManual.pdf(.original).write(to: file)
            await reader.openFile(file).value
            try await #require(reader.remember()).value
        } else {
            try await submit().value
        }
        try await reader.display.go(to: 1)
        try #require(await reader.finishWrites())
        protection.lock()
        if source == .file { try ReferenceManual.pdf(.duplicated).write(to: file) }
    }
    try await #require(protection.unlock()).value
    let host = ShieldedHost(dark: true) { ReaderScene(reader: reader) }
    defer { host.window.close() }
    try await host.settle { host.element("welcome.open") != nil }
    var download: Task<Void, Never>?

    func value(_ label: AnyObject) -> Any? { label.accessibilityValue?() }

    func withheld(_ label: AnyObject) -> Bool {
        let fields: [String?] = [
            label.accessibilityLabel?(), label.accessibilityTitle?(), label.accessibilityHelp?(),
            label.accessibilityValueDescription?(),
        ]
        return value(label) == nil && !fields.contains { $0?.contains(marker) == true }
    }

    func present() async throws -> AnyObject {
        if source == .download {
            download = try submit()
            try await host.settle { reader.transfer == .receiving(bytes: 1, total: 2) }
        } else {
            await reader.loadRecentFiles()
            try await #require(reader.restoreWindow(session.id)).value
        }
        func label() -> AnyObject? {
            visibleLabels(in: host.window).first { $0.accessibilityIdentifier?() == source.rawValue }
        }
        try await host.settle { label() != nil }
        let current = try #require(label())
        let readable = value(current) as? String == expected
        try #require(readable)
        if source != .file { #expect(current.accessibilityLabel?() == "Publisher") }
        let frame = try #require(current.accessibilityFrame?())
        #expect(!frame.isEmpty && host.available.contains(frame))
        let copies = visibleLabels(in: host.window).filter {
            (value($0) as? String)?.contains(marker) == true
        }
        #expect(copies.count == 1)
        return current
    }

    let first = try await present()
    if source == .reconnect {
        // The same explanation returns after Cancel, but it is a new decision.
        let draft = try #require(reader.enterLink())
        reader.dismissLink(draft)
        let sameHost = reader.reconnectHost == expected
        try #require(sameHost)
        #expect(withheld(first))
    }
    // Supersede the label before SwiftUI gets a layout pass. Cancelling the
    // unrelated open must not revive it when the same offer returns.
    let other = reader.openFile(root.appending(component: "Other.pdf"))
    try #require(reader.isOpening)
    #expect(withheld(first))
    reader.cancelOpen()
    await other.value
    await download?.value
    let second = try await present()
    #expect(withheld(first) && first !== second)

    clock.advance(.seconds(299), deliver: false)
    let stillReadable = value(second) as? String == expected
    try #require(stillReadable)
    clock.advance(.seconds(1), deliver: false)
    #expect(withheld(second) && protection.state == .unlocked)
    protection.lock()
    #expect(withheld(second) && session.isLocked)
    await download?.value
    try await #require(protection.unlock()).value
    let fresh = try await present()
    #expect(withheld(second) && second !== fresh)
    protection.lock()
    #expect(withheld(fresh))
    await download?.value
    if let publisher { #expect(publisher.activity.received == (source == .download ? 3 : 1)) }
}
