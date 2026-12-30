import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

extension ShieldedHost {
    // Follow the window's accessibility tree without reaching into backing
    // views. Traversing to a sibling can refresh an already retained button.
    func windowButton(_ identifier: String) -> AnyObject? {
        var pending: [AnyObject] = [window]
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast(), seen.count < 1024 {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == identifier, node.accessibilityRole?() == .button {
                return node
            }
            if let children: [Any] = node.accessibilityChildren?() {
                pending.append(contentsOf: children.map { $0 as AnyObject })
            }
            if let order = node.accessibilityChildrenInNavigationOrder?() as NSArray? {
                for child in order { pending.append(child as AnyObject) }
            }
        }
        return nil
    }
}

private enum PublisherOffer: CaseIterable { case online, revalidation }

@Test(.hostedScene, arguments: [Protection.ordinary, .protected], PublisherOffer.allCases) @MainActor
private func retainedRecoveryButtonsCannotAnswerANewPublisherDecision(
    scope: Protection, offer: PublisherOffer
) async throws {
    let policy = offer == .online ? "no-store" : "no-cache"
    let server = try await LocalPublisher.start([
        .init(200, headers: ["Cache-Control": "public"], body: ReferenceManual.pdf(.original)),
        .init(
            200, headers: ["Cache-Control": policy, "ETag": "\"b\""], body: ReferenceManual.pdf(.inserted)),
        .init(404),
        offer == .online
            ? .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.deleted))
            : .init(304),
    ])
    defer { server.stop() }
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: scope, now: { Date(timeIntervalSince1970: 1_744_170_000) })
    let owner = SceneOwner()
    let session = WindowSession(scope: scope, authenticator: owner)
    let peer = WindowSession(scope: scope, authenticator: owner)
    defer { peer.close() }
    if scope == .protected {
        try await session.unlock()
        try await peer.unlock()
    }
    let reader = ReaderWindow(session: session, client: LinkedLibrary(store: store, route: server.route))
    let host = ShieldedHost(dark: scope == .protected, width: 850, height: 700) {
        ReaderScene(reader: reader).buttonStyle(RecoveryKeyboardStyle())
    }
    defer {
        reader.close()
        host.window.close()
    }
    let draft = try #require(reader.enterLink("https://manuals.example.com/current"))
    try draft.choose(.manualOnly)
    try await #require(reader.submitLink(draft)).value
    let saved = try #require(reader.display.reading)
    await reader.link.inspect()?.value
    try await #require(reader.link.check()).value
    switch offer {
    case .online:
        let update = try #require(reader.link.onlineUpdate)
        try await #require(reader.acceptOnline(update)).value
    case .revalidation:
        let update = try #require(reader.versions.update)
        try await #require(reader.acceptUpdate(update)).value
    }
    try await host.settle { host.windowButton("open.retry")?.isAccessibilityFocused?() == true }
    try #require(reader.problem == .publisher(.missing) && server.activity.received == 3)
    let retry = try #require(host.windowButton("open.retry"))
    let dismiss = try #require(host.windowButton("open.dismiss"))
    let decision = reader.recoveryActions
    try #require(decision.current === reader)
    let before = server.activity
    try await store.setUpdates(.automatic, for: saved.document, permit: peer.permit())
    try await host.settle {
        reader.link.item?.updates == .automatic && reader.link.status == .ready && reader.canRetry
            && decision.current == nil
    }
    try #require(host.windowButton("open.dismiss") != nil)
    try #require(decision.retry() == nil && !reader.isOpening && server.activity.received == before.received)
    _ = retry.accessibilityPerformPress?()
    let started = reader.isOpening
    #expect(!started)
    try await host.settle { !reader.isOpening }
    #expect(server.activity.routed == before.routed && server.activity.received == before.received)
    #expect(reader.display.reading?.revision == saved.revision)
    guard !started else { return }
    _ = dismiss.accessibilityPerformPress?()
    let stillOffered = reader.problem == .publisher(.missing) && reader.canRetry
    try #require(stillOffered)

    try await host.settle { host.windowButton("open.retry")?.isAccessibilityFocused?() == true }
    // A second renewal should leave a reader who moved away from Try Again
    // at the passage, with the replacement button still available.
    let passage = try #require(host.element("reader.passage") as? NSTextView)
    try #require(host.window.makeFirstResponder(passage))
    try await host.settle { host.windowButton("open.retry")?.isAccessibilityFocused?() == false }
    try await store.setUpdates(.manualOnly, for: saved.document, permit: peer.permit())
    try await host.settle {
        reader.link.item?.updates == .manualOnly && reader.link.status == .ready
            && host.windowButton("open.dismiss") != nil
    }
    let keptFocus = host.window.firstResponder === passage
    #expect(keptFocus)
    let current = try #require(host.windowButton("open.retry"))
    #expect(current.accessibilityLabel?() == "Try Again")
    try #require(current.accessibilityPerformPress?() == true)
    try await host.settle { !reader.isOpening && reader.problem == nil }
    #expect(server.activity.received == before.received + 1)
    let replacement = try #require(reader.display.reading)
    #expect(replacement.revision != saved.revision)
    #expect(replacement.origin == (offer == .online ? .onlineOnly : .linked))
}

// Make buttons eligible for keyboard focus independently of the Mac's settings.
private struct RecoveryKeyboardStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).buttonStyle(.automatic).focusable(true, interactions: .edit)
    }
}
