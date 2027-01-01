import AppKit
import CryptoKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering
import os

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
func privateWindowsEnforceIdleBeforeAnAppUpdateWithoutExtendingEitherDeadline() async throws {
    let desktop = Desktop()
    let (a, surface, first) = try await desktop.create()
    let (b, other, second) = try await desktop.create()
    let sheet = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 150, height: 90), styleMask: [.titled],
        backing: .buffered, defer: false)
    sheet.isReleasedWhenClosed = false
    defer {
        sheet.close()
        a.close()
        b.close()
    }
    let bar = NSToolbar(identifier: UUID().uuidString)
    a.toolbar = bar
    bar.isVisible = true
    a.beginSheet(sheet, completionHandler: nil)
    let undo = try #require(a.undoManager)
    undo.registerUndo(withTarget: a) { _ in }
    let grant = try first.session.permit()
    let peer = try second.session.permit()

    desktop.clock.advance(.seconds(299), deliver: false)
    desktop.windows.activity(in: b)
    desktop.app.post(name: NSApplication.willUpdateNotification, object: NSApp)
    try #require(first.state == .unlocked && second.state == .unlocked)
    try #require(a.contentView?.isHidden == false && bar.isVisible && undo.canUndo)
    try #require(sheet.sheetParent === a && sheet.contentView?.isHidden == false)
    try grant.check()

    desktop.clock.advance(.seconds(1), deliver: false)
    try #require(first.state == .unlocked && a.contentView?.isHidden == false)
    desktop.app.post(name: NSApplication.willUpdateNotification, object: NSApp)
    #expect(first.state == .locked() && first.session.isLocked)
    #expect(a.contentView?.isHidden == true && !bar.isVisible && !undo.canUndo)
    #expect(sheet.contentView?.isHidden == true && !sheet.isVisible)
    #expect(throws: ReadingError.stale) { try grant.check() }
    #expect(second.state == .unlocked && b.contentView?.isHidden == false)
    try peer.check()

    desktop.app.post(name: NSApplication.willUpdateNotification, object: NSApp)
    surface.showGate()
    #expect(a.contentView?.isHidden == false && bar.isVisible)
    await first.unlock()?.value
    try #require(first.state == .unlocked)
    desktop.clock.advance(.seconds(299), deliver: false)
    desktop.app.post(name: NSApplication.willUpdateNotification, object: NSApp)
    #expect(second.state == .locked() && other.window?.contentView?.isHidden == true)
    #expect(first.state == .unlocked && a.contentView?.isHidden == false)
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

private actor RemovalOwner: OwnerChallenge {
    var key: SymmetricKey?
    private(set) var prompts = 0
    private(set) var deletions = 0
    private var delay: AsyncStream<Void>?
    private var failDeletion = false
    func holdPrompt(until stream: AsyncStream<Void>) { delay = stream }

    private var deny = false
    private var cancelled = false

    func configure(failDeletion: Bool = false, deny: Bool = false, cancelled: Bool = false) {
        self.failDeletion = failDeletion
        self.deny = deny
        self.cancelled = cancelled
    }

    func confirmOwner() async throws {}
    func confirmRemoval() async throws {
        prompts += 1
        if let delay {
            for await _ in delay { break }
        }
        if deny { throw ReadingError.authenticationFailed }
        if cancelled { throw CancellationError() }
    }

    func readKey() throws -> SymmetricKey? { key }
    func addKey() throws { key = SymmetricKey(size: .bits256) }
    func deleteKey() throws {
        deletions += 1
        if failDeletion { throw ReadingError.authenticationFailed }
        key = nil
    }
    func invalidate() {}
}

@MainActor private final class RemovalProfile {
    let owner = RemovalOwner()
    let desktop = Desktop()
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    lazy var store = LibraryStore(root: root, scope: .protected)
    var windows: PrivateWindows { desktop.windows }

    func create(dark: Bool = false) throws -> (PrivateReading, ShieldedHost) {
        let session = WindowSession.privateWindow(store: store, visible: { true }, make: { [owner] in owner })
        let surface = PrivateWindowSurface()
        let candidate = WindowProtection(
            session: session, clock: desktop.clock, visible: { true }, cover: surface.cover)
        let policy = try #require(candidate)
        let reading = PrivateReading(protection: policy, surface: surface, store: store) { [owner] store in
            try await store.resumePrivateRemoval(using: owner)
        }
        let host = ShieldedHost(dark: dark) {
            PrivateReader(reading: reading, windows: windows, restoration: .constant(nil))
        }
        return (reading, host)
    }
}

@Test(.hostedScene) @MainActor
func privateWindowsRequireConfirmationAndAFreshChallengeEvenWithAMissingKey() async throws {
    let profile = RemovalProfile()
    let (book, host) = try profile.create()
    defer {
        book.reader.close()
        host.window.close()
        try? FileManager.default.removeItem(at: profile.root)
    }
    try await host.settle { host.element("private.unlock") != nil }
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("private.issue") != nil }
    try #require(host.press("private.remove"))
    try await host.settle { host.element("private.remove.confirm") != nil }
    #expect(await profile.owner.prompts == 0)
    await profile.owner.configure(cancelled: true)
    try #require(host.press("private.remove.confirm"))
    try await host.settle { host.element("private.unlock") != nil }
    #expect(await profile.owner.prompts == 1)
    #expect(await profile.owner.deletions == 0)
    try #require(host.press("private.remove"))
    try await host.settle { host.element("private.remove.confirm") != nil }
    await profile.owner.configure(deny: true)
    try #require(host.press("private.remove.confirm"))
    try await host.settle { host.element("private.remove.retry") != nil }
    #expect(await profile.owner.deletions == 0)
    try #require(host.press("private.remove.retry"))
    try await host.settle { host.element("private.remove.confirm") != nil }
    #expect(await profile.owner.prompts == 2)
    await profile.owner.configure()
    try #require(host.press("private.remove.confirm"))
    try await host.settle { host.element("private.removed") != nil }
    #expect(await profile.owner.prompts == 3)
    #expect(await profile.owner.deletions == 1)
    #expect(book.protection.state == .setup && book.reader.session.isLocked)
    #expect(host.fits("private.approve") && host.fits("private.cancel"))
    try #require(host.press("private.approve"))
    try await host.settle { host.element("welcome.open") != nil }
    #expect(book.protection.state == .unlocked)
}

@Test(.hostedScene) @MainActor
func privateWindowsCancelAnUnlockedQuestionOnLockAndReturnBothWindowsToSetupAfterRemoval() async throws {
    let profile = RemovalProfile()
    let (book, host) = try profile.create()
    let (peer, second) = try profile.create(dark: true)
    let held = AsyncStream<Void>.makeStream()
    defer {
        held.continuation.finish()
        book.reader.close()
        peer.reader.close()
        host.window.close()
        second.window.close()
        try? FileManager.default.removeItem(at: profile.root)
    }
    try await host.settle { host.element("private.setup") != nil }
    try #require(host.press("private.setup"))
    try await host.settle { host.element("private.approve") != nil }
    try #require(host.press("private.approve"))
    try await host.settle { host.element("welcome.open") != nil }
    let panel = profile.windows.removal
    panel.ask(book.protection)
    try await host.settle { host.element("private.remove.confirm") != nil }
    try #require(host.press("private.remove.cancel"))
    try await host.settle { host.element("welcome.open") != nil }
    #expect(book.protection.state == .unlocked)
    panel.ask(book.protection)
    try await host.settle { host.element("private.remove.confirm") != nil }
    profile.desktop.clock.advance(.seconds(301))
    #expect(throws: ReadingError.locked) { _ = try book.reader.session.permit() }
    panel.confirm(book.protection)
    try await host.settle { host.element("private.unlock") != nil && !host.view.isHidden }
    panel.confirm(book.protection)
    #expect(await profile.owner.prompts == 0)
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("welcome.open") != nil }
    try await second.settle { second.element("private.unlock") != nil }
    try #require(second.press("private.unlock"))
    try await second.settle { second.element("welcome.open") != nil }
    let grant = try peer.reader.session.permit()
    let manual = profile.root.appending(component: "manual.pdf")
    let marker = UUID()
    try ReferenceManual.pdf(.original, sentinel: marker).write(to: manual)
    await peer.reader.openFile(manual).value
    await peer.reader.remember()?.value
    try #require(peer.reader.display.progress.status == .saved)
    try await peer.reader.display.go(to: 1)
    let windows = ReaderWindows()
    await profile.owner.holdPrompt(until: held.stream)
    panel.ask(book.protection)
    try await host.settle { host.element("private.remove.confirm") != nil }
    try #require(host.press("private.remove.confirm"))
    try await host.settle { host.element("private.remove.progress") != nil }
    #expect(!panel.canAsk(peer.protection))
    held.continuation.finish()
    try await host.settle { host.element("private.removed") != nil && !host.view.isHidden }
    try await second.settle { second.element("private.removed") != nil && !second.view.isHidden }
    #expect(!host.exposes(marker) && !second.exposes(marker))
    #expect(throws: ReadingError.stale) { try grant.check() }
    #expect(book.protection.state == .setup && peer.protection.state == .setup)
    #expect(await profile.owner.prompts == 1)
    #expect(await profile.owner.deletions == 1)
    #expect(FileManager.default.fileExists(atPath: manual.path))
    #expect(!windows.needsTerminationWait(including: profile.store))
    #expect(await windows.finishForTermination(including: profile.store))
    profile.desktop.app.post(name: NSApplication.willResignActiveNotification, object: nil)
    try await host.settle { host.element("private.unlock") != nil && !host.view.isHidden }
    try await second.settle { second.element("private.unlock") != nil && !second.view.isHidden }
    #expect(book.protection.state == .locked() && peer.protection.state == .locked())
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func privateWindowsResumeOnlyCommittedCleanupAndNeverDeleteAReplacement(replaced: Bool) async throws {
    let profile = RemovalProfile()
    let (book, host) = try profile.create()
    defer {
        book.reader.close()
        host.window.close()
        try? FileManager.default.removeItem(at: profile.root)
    }
    await profile.owner.configure(failDeletion: true)
    try await host.settle { host.element("private.remove") != nil }
    try #require(host.press("private.remove"))
    try await host.settle { host.element("private.remove.confirm") != nil }
    try #require(host.press("private.remove.confirm"))
    try await host.settle { host.element("private.remove.retry") != nil }
    try #require(try await profile.store.privateRemovalStatus() == .incomplete)
    let (peer, second) = try profile.create(dark: true)
    defer {
        peer.reader.close()
        second.window.close()
    }
    try await second.settle { second.element("private.remove.retry") != nil }
    #expect(second.element("private.setup") == nil && second.element("private.unlock") == nil)
    await profile.owner.configure()
    if replaced {
        try await profile.store.resumePrivateRemoval(using: profile.owner)
        let fresh = WindowSession.privateWindow(
            store: profile.store, visible: { true }, make: { profile.owner })
        defer { fresh.close() }
        try await fresh.setUpPrivateLibrary()
    }
    let before = await profile.owner.key
    try #require(host.press("private.remove.retry"))
    if replaced {
        try await host.settle { host.element("private.unlock") != nil }
        #expect(host.element("private.removed") == nil)
        #expect(await profile.owner.key == before && before != nil)
    } else {
        try await host.settle { host.element("private.removed") != nil }
        try await second.settle { second.element("private.removed") != nil }
    }
    #expect(try await profile.store.privateRemovalStatus() == .ready)
    #expect(await profile.owner.prompts == 1)
    #expect(await profile.owner.deletions == 2)
}

@Test(.hostedScene) @MainActor
func privateWindowsRecognizeCommittedCleanupOnColdOpenAndRetryWithoutASecondRemoval() async throws {
    let profile = RemovalProfile()
    let retired = profile.root.appending(component: "RemovingProtected.noindex")
    try FileManager.default.createDirectory(at: retired, withIntermediateDirectories: true)
    let (book, host) = try profile.create()
    defer {
        book.reader.close()
        host.window.close()
        try? FileManager.default.removeItem(at: profile.root)
    }
    await profile.owner.configure(failDeletion: true)
    try await host.settle { host.element("private.remove.retry") != nil }
    #expect(host.element("private.setup") == nil && host.element("private.unlock") == nil)
    try #require(host.press("private.remove.retry"))
    let start = ContinuousClock.now
    while await profile.owner.deletions == 0 && ContinuousClock.now - start < .seconds(3) {
        try await Task.sleep(for: .milliseconds(16))
    }
    try #require(await profile.owner.deletions == 1)
    try await host.settle { host.element("private.remove.retry") != nil }
    await profile.owner.configure()
    let event = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: host.window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    host.window.sendEvent(event)
    try await host.settle { host.element("private.removed") != nil }
    #expect(await profile.owner.deletions == 2)
    #expect(await profile.owner.prompts == 0)
}

@Test(.hostedScene) @MainActor
func privateWindowsCancelRemovalWithoutTriggeringAnotherPublisherCheck() async throws {
    let profile = RemovalProfile()
    let (book, host) = try profile.create()
    var unlocks = 0
    profile.windows.afterUnlock = { _ in unlocks += 1 }
    defer {
        book.reader.close()
        host.window.close()
        try? FileManager.default.removeItem(at: profile.root)
    }
    try await host.settle { host.element("private.setup") != nil }
    try #require(host.press("private.setup"))
    try await host.settle { host.element("private.approve") != nil }
    try #require(host.press("private.approve"))
    try await host.settle { host.element("welcome.open") != nil && unlocks == 1 }
    profile.windows.removal.ask(book.protection)
    try await host.settle { host.element("private.remove.cancel") != nil }
    try #require(host.press("private.remove.cancel"))
    try await host.settle { host.element("welcome.open") != nil }
    let file = profile.root.appending(component: "manual.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    await book.reader.openFile(file).value
    try await host.settle { host.child(NativeReader.self)?.selectionStart != nil }
    #expect(unlocks == 1)
    book.protection.lock()
    try await host.settle { host.element("private.unlock") != nil }
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("welcome.open") != nil && unlocks >= 2 }
    #expect(unlocks == 2)
}

@Test(.hostedScene) @MainActor
func privateWindowsAcknowledgeARecoveredFinalParentSyncWithoutAnotherDeletion() async throws {
    let profile = RemovalProfile()
    let blocked = OSAllocatedUnfairLock(initialState: false)
    profile.store = LibraryStore(
        root: profile.root, scope: .protected, now: { Date() },
        beforePrivateSync: {
            if blocked.withLock({ $0 }) { throw StorageFailure.unavailable }
        },
        checkpoint: { checkpoint in
            if case .deletedPrivateKey = checkpoint { blocked.withLock { $0 = true } }
        })
    let (book, host) = try profile.create()
    let (peer, second) = try profile.create(dark: true)
    defer {
        book.reader.close()
        peer.reader.close()
        host.window.close()
        second.window.close()
        try? FileManager.default.removeItem(at: profile.root)
    }
    try await host.settle { host.element("private.remove") != nil }
    try #require(host.press("private.remove"))
    try await host.settle { host.element("private.remove.confirm") != nil }
    try #require(host.press("private.remove.confirm"))
    try await host.settle { host.element("private.remove.retry") != nil }
    try await second.settle { second.element("private.remove.retry") != nil }
    #expect(await profile.owner.deletions == 1)
    #expect(try await profile.store.privateRemovalStatus() == .incomplete)
    blocked.withLock { $0 = false }
    try #require(host.press("private.remove.retry"))
    try await host.settle { host.element("private.removed") != nil }
    try await second.settle { second.element("private.removed") != nil }
    #expect(await profile.owner.deletions == 1)
    #expect(await profile.owner.prompts == 1)
    #expect(try await profile.store.privateRemovalStatus() == .ready)
}

@Test(.hostedScene) @MainActor
func privateWindowsNeverReportRemovalAfterATransientStatusErrorWithOnlyAKey() async throws {
    let profile = RemovalProfile()
    try FileManager.default.createDirectory(at: profile.root, withIntermediateDirectories: true)
    try await profile.owner.addKey()
    let key = await profile.owner.key
    let original = profile.windows.removal.completion
    let blocked = OSAllocatedUnfairLock(initialState: true)
    profile.store = LibraryStore(
        root: profile.root, scope: .protected, now: { Date() },
        beforePrivateSync: {
            if blocked.withLock({ $0 }) { throw StorageFailure.unavailable }
        }, checkpoint: { _ in })
    let (book, host) = try profile.create()
    defer {
        book.reader.close()
        host.window.close()
        try? FileManager.default.removeItem(at: profile.root)
    }
    try await host.settle { host.element("private.remove.retry") != nil }
    blocked.withLock { $0 = false }
    try #require(host.press("private.remove.retry"))
    try await host.settle { host.element("private.removed") != nil || host.element("private.unlock") != nil }
    #expect(host.element("private.removed") == nil && host.element("private.unlock") != nil)
    #expect(profile.windows.removal.completion == original)
    #expect(await profile.owner.key == key && key != nil)
    #expect(await profile.owner.prompts == 0)
    #expect(await profile.owner.deletions == 0)
}
