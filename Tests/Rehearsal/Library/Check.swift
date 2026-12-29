import AppKit
import UnboundCore

@testable import UnboundFixtures
@testable import UnboundRendering

extension Rehearsal {
    // Stay inside this unordered window. Never send input to the desktop.
    private func element(_ id: String, in list: NSScrollView? = nil) -> AnyObject? {
        guard let view = list ?? window.contentView else { return nil }
        var queue: [AnyObject] = [view]
        var seen = Set<ObjectIdentifier>()
        while let node = queue.popLast(), seen.count < 1024 {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if list != nil, let view = node as? NSView {
                guard !view.isHiddenOrHasHiddenAncestor else { continue }
                queue.append(contentsOf: view.subviews)
            }
            if node.accessibilityIdentifier?() == id { return node }
            if let children = node.accessibilityChildrenInNavigationOrder?() as NSArray? {
                for child in children { queue.append(child as AnyObject) }
            }
        }
        return nil
    }

    private func press(_ id: String, line: Int = #line) throws {
        guard let button = element(id), button.accessibilityRole?() == .button,
            button.accessibilityPerformPress?() == true
        else { throw Failure.action(line) }
    }

    private func value(_ id: String) -> String? {
        let value: Any? = element(id)?.accessibilityValue?()
        return value as? String
    }

    // As in LinkedLibrarySceneTests, only follow separately hosted row views
    // inside the visible Library table. Keep modal checks on the navigation tree.
    private func rowValue(_ id: String) -> String? {
        guard element("library.done") != nil, let root = window.contentView else { return nil }
        if let detail = value(id) { return detail }
        var views = [root]
        while let view = views.popLast() {
            guard !view.isHiddenOrHasHiddenAncestor else { continue }
            if let list = (view as? NSTableView)?.enclosingScrollView {
                let detail: Any? = element(id, in: list)?.accessibilityValue?()
                return detail as? String
            }
            views.append(contentsOf: view.subviews)
        }
        return nil
    }

    enum Interruption: CaseIterable { case lastRowRemoved, forget, manage, storage, resume, enterLink }

    func checkIsolation(_ action: Interruption) async throws {
        guard let recent = reader.library.recents.first else { throw Failure.startup }
        try await wait { self.element("resume.all") != nil }
        switch action {
        case .lastRowRemoved:
            // Bypass the host's UI restriction using a second ordinary session.
            guard let store = reader.library.store else { throw Failure.startup }
            let peer = WindowSession(scope: .ordinary)
            defer { peer.close() }
            try await peer.confirmRemoval(peer.reviewLocalRemoval(recent.id, in: store))
        case .forget:
            guard reader.requestRemoval(recent.id) != nil else { throw Failure.action(#line) }
        case .manage, .storage:
            try press("resume.all")
            try await wait { self.element("library.storage") != nil }
            if action == .storage {
                try press("library.storage")
            } else {
                guard case .link(let link) = recent, let token = reader.libraryID,
                    reader.manageLink(link, from: token) != nil
                else { throw Failure.action(#line) }
            }
        case .resume: try press("resume.file.0")
        case .enterLink:
            guard reader.enterLink() != nil else { throw Failure.action(#line) }
        }
        let entry = [
            "welcome.open", "welcome.link", "library.open", "library.link", "open.choose", "open.relink",
            "link.instructions",
        ]
        func exposed() -> Bool { entry.contains { element($0) != nil } }
        try await wait {
            exposed() || (self.element("rehearsal.ended") != nil && self.reader.session.isClosed)
        }
        guard !exposed(), !reader.canPresentFilePanel, !reader.canEnterLink, !reader.canReceiveDrop,
            window.attachedSheet == nil, !window.isVisible, server.requests.count == 1
        else { throw Failure.externalEntry }
    }

    func check(inLibrary: Bool, appearance: NSAppearance.Name) async throws {
        let listing = reader.library
        let local = source == .local
        let retry = local ? "library.retry" : "library.retryLinks"
        let available = local ? "resume.link.0" : "resume.file.0"
        try await wait {
            self.element(retry) != nil
                && self.value(available)?.contains(local ? "Page 3 of 5" : "Page 2") == true
        }
        guard window.contentView?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == appearance
        else { throw Failure.appearance }
        guard !window.isVisible, !window.isRestorable, NSApp.activationPolicy() == .prohibited,
            element("welcome.open") == nil, element("welcome.link") == nil,
            listing.count(.all) == nil,
            listing.count(.local) == (local ? nil : 1), listing.count(.linked) == (local ? 1 : nil),
            listing.count(.pinned) == (local ? 1 : nil), listing.recents.count == 1
        else { throw Failure.partial }
        func acceptsDrop(_ view: NSView) -> Bool {
            !view.registeredDraggedTypes.isEmpty || view.subviews.contains { acceptsDrop($0) }
        }
        guard let content = window.contentView, !acceptsDrop(content) else { throw Failure.action(#line) }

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
        else { throw Failure.action(#line) }
        menu.performActionForItem(at: index)
        guard !menu.items[index].isEnabled, window.firstResponder === responder, listing.count(.all) == nil,
            element(retry) != nil
        else { throw Failure.prematureRefresh }
        try press(retry)
        try await wait {
            guard listing.count(.all) == 2, self.element(retry) == nil else { return false }
            if inLibrary {
                guard self.value("library.results") == "1 result" else { return false }
                if local { return self.rowValue("library.open.0")?.contains("Page 2") == true }
                guard let detail = self.rowValue("library.pinned.0") else { return false }
                return detail.contains("Page 3 of 5") && detail.contains("Pinned offline")
            }
            guard let detail = self.value("resume.link.0") else { return false }
            return detail.contains("Page 3 of 5") && detail.contains("Pinned offline")
                && self.value("resume.file.1")?.contains("Page 2") == true
        }
        guard content.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == appearance
        else { throw Failure.appearance }
        guard !window.isVisible, !acceptsDrop(content), listing.localItems.first?.name == "Harbor Notes.pdf",
            listing.localItems.first?.position?.page == 2, listing.recents.first?.host == "tides.example.com",
            let link = listing.pinnedLinks.first, link.position?.page == 3,
            try await listing.inspect(link).reuse == .offline,
            listing.recents.count == 2, listing.results.count == (inLibrary ? 1 : 2),
            listing.source == (inLibrary ? source : .all), server.requests.count == 1
        else { throw Failure.restored }
    }
}
