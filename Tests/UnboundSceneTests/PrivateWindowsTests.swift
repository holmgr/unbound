import AppKit
import CryptoKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

@MainActor final class SceneOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    var denied = false
    var cancelled = false
    var prompts = 0

    func authenticate() async throws -> SymmetricKey {
        prompts += 1
        if denied { throw ReadingError.authenticationFailed }
        if cancelled { throw CancellationError() }
        return key
    }
    func cancel() {}
}

@MainActor private final class Desktop {
    let app = NotificationCenter()
    let workspace = NotificationCenter()
    let distributed = NotificationCenter()
    lazy var windows = PrivateWindows(application: app, workspace: workspace, distributed: distributed)
    let clock = FixtureWindowClock()

    func create() async throws -> (NSWindow, PrivateWindowSurface, WindowProtection) {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 420),
            styleMask: [.titled, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        let session = WindowSession(scope: .protected, authenticator: SceneOwner())
        let surface = PrivateWindowSurface()
        let candidate = WindowProtection(
            session: session, clock: clock, visible: { true }, cover: surface.cover)
        let protection = try #require(candidate)
        surface.attach(window, protection: protection, to: windows)
        await protection.unlock()?.value
        return (window, surface, protection)
    }
}

@Test @MainActor
func privateWindowsCoverTheCorrectWindowsSynchronouslyAndDiscardNativeState() async throws {
    let desktop = Desktop()
    let (a, surface, first) = try await desktop.create()
    let (b, other, second) = try await desktop.create()
    defer {
        a.close()
        b.close()
    }
    let ordinary = WindowSession(scope: .ordinary)
    try await ordinary.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    #expect(surface.window === a && other.window === b)
    #expect(!surface.visible)
    #expect(a.isExcludedFromWindowsMenu && a.tabbingMode == .disallowed)
    #expect(a.title == String(localized: "Private Window") && a.representedURL == nil)
    let available = (a.accessibilityChildren() ?? []).count
    try #require(available > 0)
    let undo = try #require(a.undoManager)
    undo.registerUndo(withTarget: a) { _ in }
    #expect(undo.canUndo)
    let old = try first.session.permit()
    desktop.app.post(name: NSWindow.willMiniaturizeNotification, object: a)
    #expect(first.state == .locked())
    #expect(a.contentView?.isHidden == true)
    #expect(!undo.canUndo)
    #expect(a.accessibilityChildren()?.isEmpty != false)
    #expect(throws: ReadingError.stale) { try old.check() }
    #expect(second.state == .unlocked && b.contentView?.isHidden == false)
    surface.showGate()
    #expect(a.contentView?.isHidden == false)
    #expect(a.accessibilityChildren()?.count == available)
    let unlock = NSButton(title: "Unlock", target: nil, action: nil)
    a.contentView?.addSubview(unlock)
    #expect(a.accessibilityChildren()?.count == available + 1)
    for (center, name) in [
        (desktop.app, NSApplication.willResignActiveNotification),
        (desktop.app, NSApplication.willHideNotification),
        (desktop.workspace, NSWorkspace.sessionDidResignActiveNotification),
        (desktop.workspace, NSWorkspace.willSleepNotification),
        (desktop.workspace, NSWorkspace.screensDidSleepNotification),
        (desktop.distributed, Notification.Name("com.apple.screenIsLocked")),
        (desktop.app, NSApplication.willTerminateNotification),
    ] {
        surface.showGate()
        other.showGate()
        await first.unlock()?.value
        await second.unlock()?.value
        try #require(first.state == .unlocked && second.state == .unlocked)
        #expect(a.accessibilityChildren()?.count == available + 1)
        center.post(name: name, object: nil)
        #expect(a.contentView?.isHidden == true && b.contentView?.isHidden == true)
        #expect(first.state == .locked() && second.state == .locked())
        desktop.app.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        #expect(first.session.isLocked && second.session.isLocked)
        try ordinary.perform(.read)
    }
    desktop.app.post(name: NSWindow.willCloseNotification, object: a)
    #expect(first.session.isClosed && !second.session.isClosed)
    ordinary.close()
}

@Test @MainActor
func privateWindowsCountInputOnlyInsideTheOwningWindowAndItsSheet() async throws {
    let desktop = Desktop()
    let (a, surface, first) = try await desktop.create()
    let (b, other, second) = try await desktop.create()
    defer {
        a.close()
        b.close()
    }
    let panel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 150, height: 90), styleMask: [.titled],
        backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    defer { panel.close() }
    a.beginSheet(panel, completionHandler: nil)
    try #require(panel.sheetParent === a)
    desktop.clock.advance(.seconds(298))
    desktop.windows.activity(in: nil)
    desktop.windows.activity(in: a)
    desktop.clock.advance(.seconds(1))
    desktop.windows.activity(in: panel)
    desktop.clock.advance(.seconds(1))
    #expect(throws: ReadingError.locked) { _ = try second.session.permit() }
    try first.session.permit().check()
    desktop.clock.advance(.seconds(298))
    try first.session.permit().check()
    desktop.clock.advance(.seconds(1))
    #expect(throws: ReadingError.locked) { _ = try first.session.permit() }
    #expect(panel.contentView?.isHidden == true && !panel.isVisible)
    #expect(surface.window === a && other.window === b)
}
