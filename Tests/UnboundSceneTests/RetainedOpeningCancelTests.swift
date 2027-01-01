import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering
import UniformTypeIdentifiers

@testable import UnboundViews

// Keep both requests pending until the reader cancels their providers.
@MainActor private func heldDrop(in reader: ReaderWindow) throws -> Progress {
    let item = NSItemProvider()
    let progress = Progress(totalUnitCount: 1)
    item.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { reply in
        progress.cancellationHandler = { reply(nil, CancellationError()) }
        return progress
    }
    try #require(reader.acceptFileDrop([item]))
    return progress
}

@MainActor private func cancelButton(in host: ShieldedHost) -> AnyObject? {
    // Retain the button published by the window, without searching backing views.
    var pending: [AnyObject] = [host.window]
    var seen = Set<ObjectIdentifier>()
    while let node = pending.popLast(), seen.count < 1024 {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == "open.cancel", node.accessibilityRole?() == .button {
            return node
        }
        if let children = node.accessibilityChildrenInNavigationOrder?() as NSArray? {
            for child in children { pending.append(child as AnyObject) }
        }
    }
    return nil
}

private enum Replacement: CaseIterable { case ordinary, sameGrant, afterUnlock, atDeadline }

@Test(.hostedScene, arguments: Replacement.allCases, [false, true]) @MainActor
private func retainedOpeningCancelCannotStopAReplacement(
    replacement: Replacement, traverse: Bool
) async throws {
    let scope: Protection = replacement == .ordinary ? .ordinary : .protected
    let session = WindowSession(scope: scope, authenticator: SceneOwner())
    let clock = FixtureWindowClock()
    let protection: WindowProtection?
    if replacement == .atDeadline {
        protection = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
        let controller = try #require(protection)
        await controller.unlock()?.value
    } else {
        protection = nil
        if scope == .protected { try await session.unlock() }
    }
    let grant = try session.permit()
    let reader = ReaderWindow(session: session)
    let host = ShieldedHost(dark: scope == .protected, width: 800, height: 640) {
        ReaderScene(reader: reader)
    }
    defer {
        reader.close()
        host.window.close()
    }

    let first = try heldDrop(in: reader)
    try await host.settle { first.cancellationHandler != nil && cancelButton(in: host) != nil }
    let previous = try #require(cancelButton(in: host))
    let original = try #require(reader.openingCancellation)

    // Start the next drop without rendering an idle scene in between.
    if replacement == .afterUnlock {
        session.lock()
        try #require(!reader.isOpening && session.isLocked)
        try await session.unlock()
    }
    let second = try heldDrop(in: reader)
    try #require((try session.permit() === grant) == (replacement != .afterUnlock))
    host.view.needsLayout = true
    try await host.settle { first.isCancelled && second.cancellationHandler != nil }
    original()
    try #require(reader.isOpening && !second.isCancelled)

    // Even looking up a different control can refresh the retained button.
    if traverse { try #require(host.element("welcome.open") != nil) }
    _ = previous.accessibilityPerformPress?()
    try #require(reader.isOpening && !second.isCancelled)
    let current = try #require(cancelButton(in: host))
    if let protection {
        clock.advance(.seconds(300), deliver: false)
        try #require(!reader.isOpening && protection.state == .unlocked)
        _ = previous.accessibilityPerformPress?()
        try #require(protection.state == .unlocked && !second.isCancelled)
    }
    try #require(current.accessibilityPerformPress?() == true)
    try await host.settle { second.isCancelled && !reader.isOpening && cancelButton(in: host) == nil }
    if let protection {
        #expect(protection.state == .locked())
    } else {
        #expect(reader.canReceiveDrop && reader.problem == nil)
    }
}
