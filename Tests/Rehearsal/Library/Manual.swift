import AppKit

extension LibraryRehearsal {
    // desktop.py leaves its exclusive lock open through exec. Reject a directly
    // invoked binary without acquiring or changing any desktop lock ourselves.
    static func inheritedDesktopLease() -> Bool {
        let lock = scratch.deletingLastPathComponent().appending(
            component: "com.holmgr.Unbound.UIFixture.lock")
        var expected = stat()
        guard lstat(lock.path, &expected) == 0 else { return false }
        var file = stat()
        return (3..<getdtablesize()).contains {
            fstat($0, &file) == 0 && file.st_dev == expected.st_dev && file.st_ino == expected.st_ino
        }
    }
}

extension Rehearsal {
    func rehearsalMenu() -> NSMenu {
        let menu = NSMenu(title: "Rehearsal")
        menu.autoenablesItems = false
        let repair = menu.addItem(withTitle: "Restore Source", action: #selector(repair), keyEquivalent: "r")
        repair.target = self
        repair.keyEquivalentModifierMask = [.command, .shift]
        let quit = menu.addItem(
            withTitle: "Quit Rehearsal", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "q")
        quit.target = window
        return menu
    }

    @objc private func repair(_ sender: NSMenuItem) {
        do {
            try restore()
            sender.isEnabled = false
        } catch {
            print("Source repair failed. Close the rehearsal and start a fresh trial.")
        }
    }

    func present() async {
        let bar = NSMenu()
        let item = NSMenuItem()
        bar.addItem(item)
        item.submenu = rehearsalMenu()
        NSApp.mainMenu = bar
        let closed = NotificationCenter.default.notifications(
            named: NSWindow.willCloseNotification, object: window)
        window.title = "Library Rehearsal"
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        for await _ in closed { break }
    }
}
