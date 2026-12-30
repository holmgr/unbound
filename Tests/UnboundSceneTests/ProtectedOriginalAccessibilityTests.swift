import AppKit
import PDFKit
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

// Follow only accessibility relationships. A view-tree fallback would test
// objects a client could never reach, and could hide a missing reading path.
@MainActor private func originalNodes(from root: AnyObject) -> [any NSAccessibilityProtocol] {
    var pending = [root]
    var seen = Set<ObjectIdentifier>()
    var result: [any NSAccessibilityProtocol] = []
    while let next = pending.popLast(), seen.count < 1024 {
        guard seen.insert(ObjectIdentifier(next)).inserted, let node = next as? NSAccessibilityProtocol
        else { continue }
        result.append(node)
        for children in [
            node.accessibilityChildren(),
            node.accessibilityContents(), node.accessibilityVisibleChildren(),
        ] {
            if let children { pending.append(contentsOf: children.map { $0 as AnyObject }) }
        }
        if let ordered = node.accessibilityChildrenInNavigationOrder() as NSArray? {
            for item in ordered { pending.append(item as AnyObject) }
        }
    }
    return result
}

private enum OriginalTransition: CaseIterable { case idle, manual, reopen }

@Test(.hostedScene, arguments: OriginalTransition.allCases) @MainActor
private func protectedOriginalAccessibilityBelongsToOneOpening(_ transition: OriginalTransition) async throws
{
    _ = NSApplication.shared
    let clock = FixtureWindowClock()
    let session = WindowSession(scope: .protected, authenticator: SceneOwner())
    let policy = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
    let protection = try #require(policy)
    let marker = UUID()
    let request = OpenPDF(data: ReferenceManual.pdf(.original, sentinel: marker), mode: .original)
    let reader = OriginalReader(frame: NSRect(x: 0, y: 0, width: 800, height: 640), owner: session)
    let window = NSWindow(
        contentRect: reader.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isRestorable = false
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer {
        session.close()
        window.close()
    }
    let phrase = "At dawn, the water"
    func open() async throws {
        await protection.unlock()?.value
        try await session.open(request)
        let hit = try #require(try await session.find(phrase))
        try reader.display(request.revision, at: hit.position, scheme: .dark, selecting: hit.utf16Count)
        reader.layoutSubtreeIfNeeded()
        try #require(window.makeFirstResponder(reader.pdf))
    }
    func value(_ node: any NSAccessibilityProtocol) -> String? {
        let value = node.accessibilityValue()
        return value as? String ?? (value as? NSAttributedString)?.string
    }
    func exposesContent(_ node: any NSAccessibilityProtocol) -> Bool {
        let fields = [
            value(node), node.accessibilitySelectedText(), node.accessibilityLabel(),
            node.accessibilityTitle(), node.accessibilityHelp(), node.accessibilityValueDescription(),
        ]
        return fields.contains { $0?.contains(marker.uuidString) == true || $0?.contains(phrase) == true }
    }
    try await open()
    let grant = try session.permit()
    let opening = try #require(session.installedOpening)
    let nodes = originalNodes(from: window)
    let hasGroup = nodes.contains {
        $0 === reader && $0.accessibilityLabel() == String(localized: "Original PDF")
    }
    let hasMarker = nodes.contains { value($0)?.contains(marker.uuidString) == true }
    try #require(hasGroup && hasMarker)
    let passage = nodes.first { value($0)?.contains(phrase) == true }
    let text = try #require(passage)
    let range = text.accessibilitySelectedTextRange()
    let selected = text.accessibilitySelectedText() == phrase
    let plain = text.accessibilityString(for: range) == phrase
    let attributed = text.accessibilityAttributedString(for: range)?.string == phrase
    try #require(selected && plain && attributed)
    let frame = text.accessibilityFrame(for: range)
    try #require(!frame.isEmpty)
    let point = NSPoint(x: frame.midX, y: frame.midY)
    let hit = try #require(window.accessibilityHitTest(point) as AnyObject?)
    let focus = try #require(window.accessibilityFocusedUIElement as AnyObject?)
    let hitReads = originalNodes(from: hit).contains(where: exposesContent)
    let focusReads = originalNodes(from: focus).contains(where: exposesContent)
    try #require(hitReads && focusReads)
    let short = NSRange(location: range.location, length: 2)
    let select = #selector(NSAccessibilityProtocol.setAccessibilitySelectedTextRange(_:))
    #expect(text.isAccessibilitySelectorAllowed(select))
    text.setAccessibilitySelectedTextRange(short)
    let selectedNatively = reader.pdf.currentSelection?.string == "At"
    #expect(selectedNatively)
    text.setAccessibilitySelectedTextRanges([NSValue(range: range)])
    let restored = reader.pdf.currentSelection?.string == phrase
    #expect(restored)
    let scroll = nodes.first { $0.accessibilityRole() == .scrollArea }
    let bar = scroll?.accessibilityVerticalScrollBar() as? NSAccessibilityProtocol
    let navigable = bar.map { control in nodes.contains { $0 === control } } == true
    #expect(navigable)
    let start = bar?.accessibilityValue() as? NSNumber
    bar?.setAccessibilityValue(NSNumber(value: 0.6))
    let moved = reader.pdf.documentView?.enclosingScrollView?.verticalScroller?.doubleValue ?? 0
    #expect(moved > 0.5)
    bar?.setAccessibilityValue(start)

    func checkRetained() {
        let stale = nodes.contains(where: exposesContent)
        let oldHit = originalNodes(from: hit).contains(where: exposesContent)
        let oldFocus = originalNodes(from: focus).contains(where: exposesContent)
        let oldText = text.accessibilityString(for: range) != nil
        let oldAttributed = text.accessibilityAttributedString(for: range) != nil
        #expect(!stale)
        #expect(!oldHit)
        #expect(!oldFocus)
        #expect(!oldText && !oldAttributed)
        #expect(text.accessibilityNumberOfCharacters() == 0)
        #expect(text.accessibilitySelectedTextRange().length == 0)
        #expect(!text.isAccessibilitySelectorAllowed(select))
        #expect(text.accessibilityParent() == nil)
        #expect(bar?.accessibilityValue() == nil)
    }
    reader.isHidden = true
    checkRetained()
    reader.isHidden = false
    let uncovered = exposesContent(text)
    try #require(uncovered)
    if transition == .idle {
        clock.advance(.seconds(299), deliver: false)
        let stillReadable = exposesContent(text)
        try #require(stillReadable)
        clock.advance(.seconds(1), deliver: false)
        checkRetained()
        let freshTraversal = originalNodes(from: window).contains(where: exposesContent)
        #expect(!freshTraversal)
        #expect(protection.state == .unlocked && reader.pdf.document != nil)
        // A setter is a command and must still enforce the actual lock.
        text.setAccessibilitySelectedTextRange(short)
        #expect(protection.state == .locked())
    }
    if transition != .reopen {
        protection.lock()
        #expect(reader.pdf.document == nil && reader.pdf.currentSelection == nil)
        checkRetained()
    }

    // Reuse even the same native view and revision. The earlier nodes cannot
    // acquire a new binding from the active document, even under the same grant.
    try await open()
    #expect(session.installedOpening != opening)
    #expect((try session.permit() === grant) == (transition == .reopen))
    checkRetained()
    text.setAccessibilitySelectedTextRange(short)
    let unchanged = reader.pdf.currentSelection?.string == phrase
    #expect(unchanged)
    let newContent = originalNodes(from: window).contains(where: exposesContent)
    #expect(newContent)
}
