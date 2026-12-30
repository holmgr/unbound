import AppKit
import CryptoKit
import PDFKit
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

private typealias AX = any NSAccessibilityProtocol
private typealias ScrollerHit = (native: NSScroller, screen: NSPoint, bar: AX, part: AX)

@MainActor private final class ScrollerOwner: SessionAuthenticating {
    func authenticate() async throws -> SymmetricKey { SymmetricKey(size: .bits256) }
    func cancel() {}
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func zoomedPrivateOriginalGuardsNewAndReplacedScrollers(expire: Bool) async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .protected, authenticator: ScrollerOwner())
    let clock = FixtureWindowClock()
    let protection = WindowProtection(session: owner, clock: clock, visible: { true }, cover: {})
    let policy = try #require(protection)
    let request = OpenPDF(data: ReferenceManual.pdf(.original), mode: .original)
    let reader = OriginalReader(frame: NSRect(x: 0, y: 0, width: 820, height: 640), owner: owner)
    let window = NSWindow(
        contentRect: reader.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isRestorable = false
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer {
        owner.close()
        window.close()
    }

    func open() async throws -> NSScrollView {
        await policy.unlock()?.value
        try await owner.open(request)
        try reader.display(request.revision, at: SourcePosition(page: 0, offset: 0), scheme: .dark)
        let scroll = try #require(reader.pdf.documentView?.enclosingScrollView)
        // Keep the knob visible offscreen without changing any system preference.
        scroll.scrollerStyle = .legacy
        reader.layoutSubtreeIfNeeded()
        return scroll
    }

    func exercise(_ scroll: NSScrollView, horizontal: Bool) throws -> ScrollerHit {
        let area = try #require(reader.accessibilityChildren()?.first as? AX)
        let native = try #require(horizontal ? scroll.horizontalScroller : scroll.verticalScroller)
        let handle =
            horizontal ? area.accessibilityHorizontalScrollBar() : area.accessibilityVerticalScrollBar()
        let bar = try #require(handle as? AX)
        try #require(bar !== native && bar.accessibilityRole() == .scrollBar)
        let start = scroll.contentView.bounds.origin
        let to = native.doubleValue > 0.4 ? 0.25 : 0.75
        bar.setAccessibilityValue(NSNumber(value: to))
        reader.layoutSubtreeIfNeeded()
        let end = scroll.contentView.bounds.origin
        #expect(horizontal ? end.x != start.x : end.y != start.y)
        #expect(abs(native.doubleValue - to) < 0.05)

        let knob = native.rect(for: .knob)
        try #require(!knob.isEmpty)
        let point = native.convert(NSPoint(x: knob.midX, y: knob.midY), to: nil)
        let tracksNatively = reader.hitTest(point) === native
        #expect(tracksNatively)
        let screen = window.convertPoint(toScreen: point)
        try #require(bar.accessibilityFrame().contains(screen))
        let part = try #require(window.accessibilityHitTest(screen) as? AX)
        let parent = part.accessibilityParent() as? AX
        let sameBar = part === bar || parent === bar
        #expect(sameBar)
        return (native, screen, bar, part)
    }

    let scroll = try await open()
    let opening = try #require(owner.installedOpening)
    let grant = try owner.permit()
    try #require(scroll.horizontalScroller == nil)
    reader.pdf.scaleFactor = 2
    reader.layoutSubtreeIfNeeded()

    // Zoom creates the horizontal bar. Replace the other axis without another zoom.
    let previous = try exercise(scroll, horizontal: false)
    let active = previous.native.accessibilityHitTest(previous.screen) != nil
    try #require(active)
    scroll.verticalScroller = NSScroller(frame: previous.native.frame)
    reader.layoutSubtreeIfNeeded()
    let detachedHit = previous.native.accessibilityHitTest(previous.screen) != nil
    #expect(!detachedHit)

    let hits = try [true, false].map { try exercise(scroll, horizontal: $0) }
    let retained = hits.flatMap { [$0.bar, $0.part] }
    func checkWithdrawn() {
        let stillVisible = retained.contains {
            $0.accessibilityValue() != nil || $0.accessibilityParent() != nil
                || !$0.accessibilityFrame().isEmpty || $0.accessibilityRole() != nil
        }
        #expect(!stillVisible)
        let oldHit = hits.contains { $0.native.accessibilityHitTest($0.screen) != nil }
        #expect(!oldHit)
    }
    if expire {
        clock.advance(.seconds(300), deliver: false)
        checkWithdrawn()
        for hit in hits {
            let point = window.convertPoint(fromScreen: hit.screen)
            let tracksExpiredBar = reader.hitTest(point) === hit.native
            #expect(!tracksExpiredBar)
            let target = window.accessibilityHitTest(hit.screen) as? AX
            let parent = target?.accessibilityParent() as? AX
            let visible =
                target?.accessibilityRole() == .scrollBar || parent?.accessibilityRole() == .scrollBar
            #expect(!visible)
        }
        #expect(policy.state == .unlocked && reader.pdf.document != nil)
        policy.lock()
        checkWithdrawn()
    }

    // A new opening of the same revision must not revive an old hit, even under the same grant.
    let fresh = try await open()
    try #require(owner.installedOpening != opening)
    try #require((try owner.permit() !== grant) == expire)
    reader.pdf.scaleFactor = 2
    reader.layoutSubtreeIfNeeded()
    checkWithdrawn()
    let before = fresh.contentView.bounds.origin
    for node in retained { node.setAccessibilityValue(NSNumber(value: 0.9)) }
    #expect(fresh.contentView.bounds.origin == before)
    for horizontal in [true, false] { _ = try exercise(fresh, horizontal: horizontal) }
}
