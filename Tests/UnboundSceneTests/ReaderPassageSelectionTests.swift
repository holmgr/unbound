import AppKit
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering
@testable import UnboundViews

private enum PassageInput: CaseIterable { case range, ranges, native, revealExisting, reflow }

@Test(.hostedScene, arguments: [Protection.ordinary, .protected], PassageInput.allCases) @MainActor
private func readerSelectionKeepsTheExactPassageInOriginal(scope: Protection, input: PassageInput)
    async throws
{
    for visible in [false, true] {
        let session = WindowSession(scope: scope, authenticator: SceneOwner())
        let policy = WindowProtection(
            session: session, clock: FixtureWindowClock(), visible: { true }, cover: {})
        let reader = ReaderWindow(session: session)
        defer {
            reader.close()
            withExtendedLifetime(policy) {}
        }
        await policy?.unlock()?.value
        try await session.open(OpenPDF(data: ReferenceManual.pdf(.original), mode: .reader))
        let display = reader.display
        try await display.presentCurrent()
        let phrase = "the two readings"
        let target = try #require(try await session.find(phrase)).position
        try #require(target.page == 1 && display.reading?.anchor.page == 0)
        if visible {
            try await display.visit(#require(try await session.find("Reading the water")))
        }
        let host = ShieldedHost(dark: scope == .protected, width: 820, height: 640) {
            ReaderScene(reader: reader)
        }
        defer { host.window.close() }
        try await host.settle {
            guard let text = host.child(NativeReader.self)?.text else { return false }
            return text.string.contains(phrase) && host.window.firstResponder === text
        }
        let surface = try #require(host.child(NativeReader.self))
        let text = surface.text
        let range = (text.string as NSString).range(of: phrase)
        try #require(range.location != NSNotFound)
        func inView(_ range: NSRange) -> Bool {
            let frame = text.accessibilityFrame(for: range)
            return host.window.convertToScreen(text.convert(text.visibleRect, to: nil)).intersects(frame)
        }
        try #require(inView(range) == visible)
        switch input {
        case .range: text.setAccessibilitySelectedTextRange(range)
        case .ranges: text.setAccessibilitySelectedTextRanges([NSValue(range: range)])
        case .native: text.setSelectedRange(range)
        case .revealExisting:
            // A client can select without scrolling and then reveal the same range.
            text.setAccessibilitySelectedTextRanges([NSValue(range: range)])
            let focus = try #require(display.focus)
            try #require(display.reading?.anchor == target)
            text.setAccessibilitySelectedTextRange(range)
            #expect(display.reading?.anchor == target && display.focus?.id == focus.id)

            // Scrolling away and asking to reveal the range again are ordered
            // viewport changes. Neither creates a second selection.
            text.scrollToBeginningOfDocument(nil)
            try #require(!inView(range) && display.reading?.anchor == surface.visiblePosition)
            #expect(display.reading?.anchor.page == 0 && display.focus?.id == focus.id)
            text.setAccessibilitySelectedTextRange(range)
            #expect(display.focus?.id == focus.id)
        case .reflow:
            text.setAccessibilitySelectedTextRange(range)
            try #require(inView(range) && display.reading?.anchor == target)
            // This also catches a temporary move followed by a silent return.
            let focus = try #require(display.reviewFocus)
            let line = try #require(surface.visiblePosition)
            let flow = try session.read(#require(display.slice))
            let first = NSRange(location: try #require(flow.offset(for: line)), length: 1)
            try #require(inView(first))

            // Submit both changes before SwiftUI can redraw at the old width.
            var style = try #require(display.reading?.style)
            style.pointSize += 3
            try reader.setStyle(style)
            let size = NSSize(width: 600, height: 480)
            host.window.setContentSize(size)
            try await host.settle {
                guard let storage = text.textStorage, storage.length > range.location,
                    let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
                else { return false }
                return surface.frame.size == size && font.pointSize == CGFloat(style.pointSize)
            }
            #expect(inView(first) && inView(range))
            #expect(host.window.firstResponder === text && display.reviewFocus == focus)
        }
        let selected = text.accessibilitySelectedText() == phrase && text.selectedRange() == range
        try #require(selected && surface.selectionStart == target && display.focus?.position == target)
        if input == .range || input == .revealExisting { #expect(inView(range)) }
        // An immediate mode switch must see the selection before another redraw.
        #expect(display.reading?.anchor == target)
        #expect(try session.perform(.read).anchor == target)
        try await display.setMode(.original)
        try await host.settle { host.child(OriginalReader.self)?.pageIndex != nil }
        #expect(host.child(OriginalReader.self)?.pageIndex == target.page)
        #expect(display.reading?.anchor == target && reader.problem == nil)
        #expect(try session.perform(.read).anchor == target)
        let withheld = text.accessibilitySelectedText() == nil && text.accessibilityString(for: range) == nil
        #expect(withheld)
    }
}
