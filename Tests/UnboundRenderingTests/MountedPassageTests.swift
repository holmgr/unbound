import AppKit
import CryptoKit
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@MainActor private final class PassageOwner: SessionAuthenticating {
    func authenticate() async throws -> SymmetricKey { SymmetricKey(size: .bits256) }
    func cancel() {}
}

@MainActor private final class MountedPassage {
    let clock = FixtureWindowClock()
    let session: WindowSession
    let protection: WindowProtection?
    let window: NSWindow
    let marker = UUID()
    private let request: OpenPDF

    init(_ scope: Protection = .protected) {
        _ = NSApplication.shared
        session = WindowSession(scope: scope, authenticator: PassageOwner())
        protection = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
        request = OpenPDF(data: ReferenceManual.pdf(.original, sentinel: marker))
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 640),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isRestorable = false
        window.isReleasedWhenClosed = false
    }

    func open() async throws -> NativeReader {
        await protection?.unlock()?.value
        try await session.open(request)
        let slice = try await session.slice(pages: 0..<4, for: request.revision)
        let hit = try #require(try await session.find("the two readings"))
        let reader = NativeReader(frame: window.frame, owner: session)
        window.contentView = reader
        try reader.display(slice, scheme: .dark, increasedContrast: false)
        try reader.select(hit.position, length: hit.utf16Count)
        reader.layoutSubtreeIfNeeded()
        return reader
    }

    func close() {
        session.close()
        window.close()
    }
}

@Test(.readerFixture) @MainActor
func mountedPassageWithholdsAccessibleTextAndRangesBeforeTheIdleAlarm() async throws {
    let book = MountedPassage()
    defer { book.close() }
    let reader = try await book.open()
    let text = reader.text
    let selected = text.selectedRange()
    let target = (text.string as NSString).range(of: book.marker.uuidString)
    try #require(target.location != NSNotFound && NSIntersectionRange(selected, target).length == 0)
    book.clock.advance(.seconds(299), deliver: false)
    let selectedPhrase = text.accessibilitySelectedText() == "the two readings"
    let hasValue = text.accessibilityValue()?.contains(book.marker.uuidString) == true
    let plain = text.accessibilityString(for: target) == book.marker.uuidString
    let styled = text.accessibilityAttributedString(for: target)?.string == book.marker.uuidString
    try #require(selectedPhrase && hasValue && plain && styled)
    try #require(text.accessibilityRTF(for: target)?.isEmpty == false)
    try #require(text.accessibilitySelectedTextRange() == selected)
    try #require(text.accessibilitySelectedTextRanges()?.first?.rangeValue == selected)
    try #require(text.accessibilityNumberOfCharacters() > target.length)
    try #require(text.accessibilityVisibleCharacterRange().length > 0)
    let line = text.accessibilityLine(for: selected.location)
    try #require(line != NSNotFound && text.accessibilityRange(forLine: line).length > 0)
    let frame = text.accessibilityFrame(for: selected)
    try #require(!frame.isEmpty)
    let point = NSPoint(x: frame.midX, y: frame.midY)

    // Keep every query in the same main-actor turn, before a command or alarm can clear the view.
    book.clock.advance(.seconds(1), deliver: false)
    let selectionHidden = text.accessibilitySelectedText() == nil
    let plainHidden = text.accessibilityString(for: target) == nil
    let styledHidden = text.accessibilityAttributedString(for: target) == nil
    let richTextHidden = text.accessibilityRTF(for: target) == nil
    #expect(selectionHidden && plainHidden && styledHidden && richTextHidden)
    #expect(text.accessibilitySelectedTextRange().length == 0)
    #expect(text.accessibilitySelectedTextRanges()?.isEmpty != false)
    #expect(text.accessibilityNumberOfCharacters() == 0)
    #expect(text.accessibilityVisibleCharacterRange().length == 0)
    #expect(text.accessibilitySharedCharacterRange().length == 0)
    #expect(text.accessibilitySharedTextUIElements()?.isEmpty != false)
    #expect(text.accessibilityRange(for: point).length == 0)
    #expect(text.accessibilityRange(for: selected.location).length == 0)
    #expect(text.accessibilityStyleRange(for: selected.location).length == 0)
    #expect(text.accessibilityRange(forLine: line).length == 0)
    #expect(text.accessibilityLine(for: selected.location) == NSNotFound)
    #expect(text.accessibilityFrame(for: selected).isEmpty)
    let valueHidden = text.accessibilityValue() == nil
    #expect(valueHidden && book.protection?.state == .unlocked)
    text.setAccessibilitySelectedTextRange(target)
    #expect(book.protection?.state == .locked())
    #expect(text.string.isEmpty && text.selectedRange().length == 0)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func mountedPassagePreservesAccessibleSelectionOnlyForThePresentedOpening(scope: Protection) async throws {
    let book = MountedPassage(scope)
    defer { book.close() }
    let reader = try await book.open()
    let text = reader.text
    try #require(text.accessibilityIdentifier() == "reader.passage")
    try #require(text.accessibilityLabel() == "Reading text" && text.accessibilityRole() == .textArea)
    let original = text.selectedRange()
    let target = (text.string as NSString).range(of: book.marker.uuidString)
    try #require(target.location != NSNotFound)
    text.setAccessibilitySelectedTextRange(target)
    let selectedMarker = text.accessibilitySelectedText() == book.marker.uuidString
    try #require(selectedMarker && text.selectedRange() == target)
    reader.isHidden = true
    let hidden = text.accessibilitySelectedText() == nil && text.accessibilityString(for: original) == nil
    #expect(hidden)
    text.setAccessibilitySelectedTextRanges([NSValue(range: original)])
    reader.isHidden = false
    #expect(text.selectedRange() == target)
    text.setAccessibilitySelectedTextRanges([NSValue(range: original)])
    let restored = text.accessibilitySelectedText() == "the two readings"
    #expect(restored && reader.isUsingTextKit2)

    book.protection?.lock()
    let fresh = try await book.open()
    let retained = text.accessibilitySelectedText() != nil || text.accessibilityString(for: target) != nil
    #expect(!retained && text.string.isEmpty)
    text.setAccessibilitySelectedTextRange(target)
    let freshSelection = fresh.text.accessibilitySelectedText() == "the two readings"
    #expect(freshSelection && fresh.text.selectedRange() == original)
}

@Test(.readerFixture, arguments: ["selection", "viewport", "resize"]) @MainActor
func observingAMountedPassageDoesNotLockInsideLayout(_ observation: String) async throws {
    let book = MountedPassage()
    defer { book.close() }
    let reader = try await book.open()
    book.clock.advance(.seconds(299), deliver: false)
    try #require(reader.selectionStart != nil && reader.visiblePosition != nil)

    var callbacks = 0
    reader.onPosition = { _ in callbacks += 1 }
    reader.onViewportChange = { callbacks += 1 }
    book.clock.advance(.seconds(1), deliver: false)
    switch observation {
    case "selection": #expect(reader.selectionStart == nil)
    case "viewport": #expect(reader.visiblePosition == nil)
    default: reader.setFrameSize(NSSize(width: 720, height: 480))
    }
    #expect(book.protection?.state == .unlocked)
    #expect(!reader.needsMoreText && callbacks == 0)
    #expect(throws: ReadingError.locked) { _ = try book.session.permit() }
    #expect(book.protection?.state == .locked())
    #expect(reader.text.string.isEmpty)
}
