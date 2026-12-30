import AppKit
import UnboundCore

/// Hide the old view tree in the same main-actor turn as revocation. A neutral
/// replacement must have mounted before the window can be uncovered again.
@MainActor final class PrivateWindowSurface {
    private(set) weak var window: NSWindow?
    private(set) weak var protection: WindowProtection?
    private weak var removal: PrivateRemovalPanel?
    private weak var toolbar: NSToolbar?
    private var titleVisibility: NSWindow.TitleVisibility = .visible
    private var visibleButtons: [NSWindow.ButtonType] = []
    private var covered = false
    var visible: Bool {
        guard let window else { return false }
        return !covered && NSApp.isActive && window.isVisible && !window.isMiniaturized
    }

    func attach(_ window: NSWindow, protection: WindowProtection, to windows: PrivateWindows) {
        guard !protection.session.isClosed else { return }
        if self.window === window, self.protection === protection { return }
        self.protection?.lock()
        self.window = window
        self.protection = protection
        removal = windows.removal
        window.tabbingMode = .disallowed
        window.isExcludedFromWindowsMenu = true
        window.title = String(localized: "Private Window")
        window.representedURL = nil
        window.backgroundColor = .windowBackgroundColor
        windows.track(self)
    }

    func cover() {
        guard !covered, let window else { return }
        covered = true
        window.contentView?.isHidden = true
        // Lock can precede the confirmation's first SwiftUI update. Retire
        // this window's question before presenting the locked gate.
        if let protection { removal?.dismissUnlockedQuestion(protection) }
        // Leave the native accessibility hierarchy dynamic. Assigning an empty
        // children array prevents AppKit from publishing the next Unlock button.
        titleVisibility = window.titleVisibility
        window.titleVisibility = .hidden
        visibleButtons = [.closeButton, .miniaturizeButton, .zoomButton].filter {
            window.standardWindowButton($0)?.isHidden == false
        }
        for kind in visibleButtons { window.standardWindowButton(kind)?.isHidden = true }
        if let bar = window.toolbar, bar.isVisible {
            toolbar = bar
            bar.isVisible = false
        }
        let sheets = window.sheets
        for child in window.childWindows ?? [] where !sheets.contains(child) {
            child.orderOut(nil)
        }
        for sheet in sheets {
            sheet.contentView?.isHidden = true
            sheet.orderOut(nil)
            clearEditor(in: sheet)
            if let panel = sheet as? NSOpenPanel {
                panel.cancel(nil)
            } else {
                window.endSheet(sheet, returnCode: .cancel)
            }
        }
        clearEditor(in: window)
    }

    private func clearEditor(in window: NSWindow) {
        if let editor = window.fieldEditor(false, for: nil) as? NSTextView {
            editor.string = ""
            editor.undoManager?.removeAllActions()
        }
        window.makeFirstResponder(nil)
        window.undoManager?.removeAllActions()
    }

    func showGate() {
        guard covered, let window, case .locked = protection?.state else { return }
        if let toolbar, toolbar === window.toolbar { toolbar.isVisible = true }
        toolbar = nil
        window.contentView?.isHidden = false
        for kind in visibleButtons { window.standardWindowButton(kind)?.isHidden = false }
        visibleButtons = []
        window.titleVisibility = titleVisibility
        NSAccessibility.post(element: window, notification: .layoutChanged)
        covered = false
    }
}

@MainActor final class PrivateWindows: NSObject {
    let requests = PrivateRequests()
    let removal = PrivateRemovalPanel()
    var afterUnlock: (@MainActor (SessionPermit) -> Void)?

    func activePermit() -> SessionPermit? {
        for surface in surfaces.allObjects {
            guard let protection = surface.protection, protection.state == .unlocked,
                let grant = try? protection.session.permit()
            else { continue }
            return grant
        }
        return nil
    }

    private let surfaces = NSHashTable<PrivateWindowSurface>.weakObjects()
    private let centers: [NotificationCenter]
    private var monitor: Any?
    private var checkingIdle = false

    static func system() -> PrivateWindows {
        PrivateWindows(
            application: .default, workspace: NSWorkspace.shared.notificationCenter,
            distributed: DistributedNotificationCenter.default())
    }

    init(application: NotificationCenter, workspace: NotificationCenter, distributed: NotificationCenter) {
        centers = [application, workspace, distributed]
        super.init()
        application.addObserver(
            self, selector: #selector(checkIdle), name: NSApplication.willUpdateNotification, object: nil)
        for name in [
            NSApplication.willResignActiveNotification, NSApplication.willHideNotification,
            NSApplication.willTerminateNotification,
        ] {
            application.addObserver(self, selector: #selector(interrupt), name: name, object: nil)
        }
        for name in [
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification,
        ] {
            workspace.addObserver(self, selector: #selector(interrupt), name: name, object: nil)
        }
        // Untrusted supplemental signal. Do not consume a payload or subscribe to unlock.
        distributed.addObserver(
            self, selector: #selector(interrupt),
            name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        for name in [NSWindow.willMiniaturizeNotification, NSWindow.willCloseNotification] {
            application.addObserver(self, selector: #selector(windowEvent), name: name, object: nil)
        }
    }

    isolated deinit {
        for center in centers { center.removeObserver(self) }
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    fileprivate func track(_ surface: PrivateWindowSurface) {
        surfaces.add(surface)
        guard monitor == nil else { return }
        // Observe only local routing. Never collect characters, key codes, positions or event histories.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged,
            .scrollWheel, .magnify, .swipe, .smartMagnify, .rotate,
        ]) { [weak self] event in
            self?.activity(in: event.window)
            return event
        }
    }

    @objc private func interrupt(_ notification: Notification) { lockAll() }

    // An update can precede delivery of the idle alarm. Requesting the current
    // permit enforces its deadline without counting as input. Covering a window
    // can itself trigger another update while AppKit dismisses its sheets.
    @objc private func checkIdle(_ notification: Notification) {
        guard !checkingIdle else { return }
        checkingIdle = true
        defer { checkingIdle = false }
        for surface in surfaces.allObjects where surface.window != nil {
            guard let protection = surface.protection, protection.state == .unlocked else { continue }
            _ = try? protection.session.permit()
        }
    }

    func lockAll() {
        for surface in surfaces.allObjects {
            if let protection = surface.protection {
                removal.dismiss(protection)
                protection.lock()
            }
        }
    }

    @objc private func windowEvent(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        for surface in surfaces.allObjects where surface.window === window {
            if let protection = surface.protection { removal.dismiss(protection) }
            if notification.name == NSWindow.willCloseNotification {
                surface.protection?.session.close()
                surfaces.remove(surface)
            } else {
                surface.protection?.lock()
            }
        }
    }

    func activity(in window: NSWindow?) {
        guard let window else { return }
        let owner = window.sheetParent ?? window.parent ?? window
        for surface in surfaces.allObjects where surface.window === owner {
            surface.protection?.recordActivity()
        }
    }
}
