import AppKit
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering
@testable import UnboundViews

private enum PassageInput: CaseIterable { case range, ranges, native, revealExisting }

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
        func inView() -> Bool {
            let frame = text.accessibilityFrame(for: range)
            return host.window.convertToScreen(text.convert(text.visibleRect, to: nil)).intersects(frame)
        }
        try #require(inView() == visible)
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
            try #require(!inView() && display.reading?.anchor == surface.visiblePosition)
            #expect(display.reading?.anchor.page == 0 && display.focus?.id == focus.id)
            text.setAccessibilitySelectedTextRange(range)
            #expect(display.focus?.id == focus.id)
        }
        let selected = text.accessibilitySelectedText() == phrase && text.selectedRange() == range
        try #require(selected && surface.selectionStart == target && display.focus?.position == target)
        if input == .range || input == .revealExisting { #expect(inView()) }
        // An immediate mode switch must see the selection before another redraw.
        #expect(display.reading?.anchor == target)
        #expect(try session.perform(.read).anchor == target)
        try await display.setMode(.original)
        try await host.settle { host.child(OriginalReader.self)?.pageIndex != nil }
        #expect(host.child(OriginalReader.self)?.pageIndex == target.page)
        #expect(display.reading?.anchor == target && reader.problem == nil)
        let withheld = text.accessibilitySelectedText() == nil && text.accessibilityString(for: range) == nil
        #expect(withheld)
    }
}
