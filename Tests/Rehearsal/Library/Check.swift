import AppKit
import UnboundRendering

@testable import UnboundFixtures

extension Rehearsal {
    // Stay inside this unordered window. Never send input to the desktop.
    private func element(_ id: String) -> AnyObject? {
        guard let view = window.contentView else { return nil }
        var queue: [AnyObject] = [view]
        var seen = Set<ObjectIdentifier>()
        while let node = queue.popLast(), seen.count < 1024 {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == id { return node }
            if let children = node.accessibilityChildrenInNavigationOrder?() as NSArray? {
                for child in children { queue.append(child as AnyObject) }
            }
        }
        return nil
    }

    private func press(_ id: String) throws {
        guard let button = element(id), button.accessibilityRole?() == .button,
            button.accessibilityPerformPress?() == true
        else { throw Failure.action }
    }

    private func value(_ id: String) -> String? {
        let value: Any? = element(id)?.accessibilityValue?()
        return value as? String
    }

    func check(inLibrary: Bool) async throws {
        let listing = reader.library
        let local = source == .local
        let retry = local ? "library.retry" : "library.retryLinks"
        let available = local ? "resume.link.0" : "resume.file.0"
        try await wait {
            self.element(retry) != nil
                && self.value(available)?.contains(local ? "Page 3 of 5" : "Page 2") == true
        }
        guard !window.isVisible, !window.isRestorable, NSApp.activationPolicy() == .prohibited,
            element("welcome.open") == nil, element("welcome.link") == nil,
            listing.count(.all) == nil,
            listing.count(.local) == (local ? nil : 1), listing.count(.linked) == (local ? 1 : nil),
            listing.count(.pinned) == (local ? 1 : nil), listing.recents.count == 1
        else { throw Failure.partial }
        func acceptsDrop(_ view: NSView) -> Bool {
            !view.registeredDraggedTypes.isEmpty || view.subviews.contains { acceptsDrop($0) }
        }
        guard let content = window.contentView, !acceptsDrop(content) else { throw Failure.action }

        if inLibrary {
            try press("resume.all")
            let filter = local ? "library.filter.local" : "library.filter.linked"
            try await wait { self.element(filter) != nil && self.element(retry) != nil }
            guard value(filter) == "Unavailable", value("library.filter.all") == "Some sources unavailable",
                value("library.filter.pinned") == (local ? "1" : "Unavailable"),
                value("library.results") == "1 PDF shown"
            else { throw Failure.partial }
            try press(filter)
            try await wait { self.element("library.partial") != nil && self.element(retry) != nil }
            guard listing.results.isEmpty, element("library.noMatches") == nil,
                element("library.done") != nil, !acceptsDrop(content)
            else {
                throw Failure.partial
            }
        }

        let responder = window.firstResponder
        let menu = rehearsalMenu()
        guard
            let index = menu.items.firstIndex(where: {
                $0.keyEquivalent == "r" && $0.keyEquivalentModifierMask == [.command, .shift]
            })
        else { throw Failure.action }
        menu.performActionForItem(at: index)
        guard !menu.items[index].isEnabled, window.firstResponder === responder, listing.count(.all) == nil,
            element(retry) != nil
        else { throw Failure.prematureRefresh }
        try press(retry)
        try await wait {
            guard listing.count(.all) == 2, self.element(retry) == nil else { return false }
            if inLibrary { return self.value("library.results") == "1 result" }
            return self.value("resume.link.0")?.contains("Pinned offline") == true
                && self.value("resume.file.1")?.contains("Page 2") == true
        }
        guard !window.isVisible, !acceptsDrop(content), listing.localItems.first?.name == "Harbor Notes.pdf",
            listing.localItems.first?.position?.page == 2, listing.recents.first?.host == "tides.example.com",
            let link = listing.pinnedLinks.first, link.position?.page == 3,
            try await listing.inspect(link).reuse == .offline,
            listing.recents.count == 2, listing.results.count == (inLibrary ? 1 : 2),
            listing.source == (inLibrary ? source : .all), server.requests.count == 1
        else { throw Failure.restored }
    }
}
