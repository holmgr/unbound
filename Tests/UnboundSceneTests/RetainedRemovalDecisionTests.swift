import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundViews

@Test(.hostedScene, arguments: [false, true], [false, true]) @MainActor
func retainedRemovalButtonsCannotAnswerAReplacementQuestion(confirm: Bool, relock: Bool) async throws {
    try await withRemovalQuestion(compact: false) { panel, protection, host in
        let held = confirm ? "private.remove.confirm" : "private.remove.cancel"
        let sibling = confirm ? "private.remove.cancel" : "private.remove.confirm"
        try await host.settle { host.windowButton(held) != nil }
        let previous = try #require(host.windowButton(held))
        var delivered = false
        let stale = panel.action(for: protection, step: .confirm) { delivered = true }

        // Replace the question in one turn, then refresh the accessibility tree
        // through the other button before delivering either retained action.
        if relock { protection.lock() } else { panel.dismiss(protection) }
        try #require(panel.canAsk(protection))
        panel.ask(protection)
        try await host.settle {
            !host.view.isHidden && panel.step(for: protection) == .confirm
                && host.windowButton(sibling) != nil
        }
        stale()
        try #require(!delivered)
        _ = previous.accessibilityPerformPress?()
        let untouched = panel.step(for: protection) == .confirm
        if !untouched && confirm { try await host.settle { panel.step(for: protection) == .failed } }
        try #require(untouched)

        try await host.settle {
            host.windowButton("private.remove.cancel")?.isAccessibilityFocused?() == true
        }
        #expect(host.element("private.remove.scope") != nil && host.element("private.remove.limits") != nil)
        if confirm {
            let current = try #require(host.windowButton("private.remove.confirm"))
            try #require(current.accessibilityPerformPress?() == true)
            try #require(panel.step(for: protection) == .working)
            try await host.settle {
                panel.step(for: protection) == .failed && host.windowButton("private.remove.retry") != nil
            }
            try #require(host.press("private.remove.retry"))
            try await host.settle {
                panel.step(for: protection) == .confirm && host.windowButton("private.remove.cancel") != nil
            }
            _ = current.accessibilityPerformPress?()
            try #require(panel.step(for: protection) == .confirm)
        }
        let cancel = try #require(host.windowButton("private.remove.cancel"))
        try #require(cancel.accessibilityPerformPress?() == true)
        try await host.settle {
            panel.step(for: protection) == nil
                && host.element(relock ? "private.unlock" : "welcome.open") != nil
        }
    }
}

@Test(.hostedScene) @MainActor
func retainedEscapeCannotCancelAReplacementScrollingQuestion() async throws {
    try await withRemovalQuestion(compact: true) { panel, protection, host in
        try await host.settle { host.child(NSScrollView.self)?.documentView != nil }
        let scroll = try #require(host.child(NSScrollView.self))
        let document = try #require(scroll.documentView)
        try #require(scroll.documentVisibleRect.height < document.bounds.height)
        let escape = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: host.window.windowNumber, context: nil,
                characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))

        // Offscreen AppKit can omit a scroll view's hosted accessibility
        // children. Exercise the native Escape responder in that branch.
        @MainActor func cancelWithEscape() -> NSView? {
            guard let document = host.child(NSScrollView.self)?.documentView else { return nil }
            let views = host.elements(from: document).compactMap { $0 as? NSView }
            return views.first { $0.subviews.isEmpty && $0.performKeyEquivalent(with: escape) }
        }

        let previous = try #require(cancelWithEscape())
        try #require(panel.canAsk(protection))
        panel.ask(protection)
        try await host.settle { host.child(NSScrollView.self)?.documentView != nil }
        _ = previous.performKeyEquivalent(with: escape)
        try #require(panel.step(for: protection) == .confirm)
        try #require(cancelWithEscape() != nil)
        #expect(panel.step(for: protection) == nil)
    }
}

@MainActor private func withRemovalQuestion(
    compact: Bool,
    verify: @MainActor (PrivateRemovalPanel, WindowProtection, ShieldedHost) async throws -> Void
) async throws {
    // SceneOwner can unlock the synthetic session but WindowSession rejects it
    // before device authentication or removal, even on a fresh confirmation.
    let owner = SceneOwner()
    let session = WindowSession(scope: .protected, authenticator: owner)
    let surface = PrivateWindowSurface()
    let candidate = WindowProtection(
        session: session, clock: FixtureWindowClock(), visible: { true }, cover: surface.cover)
    let protection = try #require(candidate)
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let reading = PrivateReading(
        protection: protection, surface: surface, store: LibraryStore(root: root, scope: .protected))
    let windows = PrivateWindows(
        application: NotificationCenter(), workspace: NotificationCenter(), distributed: NotificationCenter())
    let host = ShieldedHost(dark: compact, width: 800, height: 640) {
        PrivateReader(reading: reading, windows: windows, restoration: .constant(nil))
            .frame(height: compact ? 246 : 640)
    }
    defer {
        reading.reader.close()
        host.window.close()
        try? FileManager.default.removeItem(at: root)
    }
    let panel = windows.removal
    let completion = panel.completion
    try await host.settle { !host.view.isHidden && host.windowButton("private.unlock") != nil }
    try #require(host.press("private.unlock"))
    try await host.settle { protection.state == .unlocked && host.element("welcome.open") != nil }
    panel.ask(protection)
    try await verify(panel, protection, host)
    #expect(owner.prompts == 1 && panel.completion == completion)
}
