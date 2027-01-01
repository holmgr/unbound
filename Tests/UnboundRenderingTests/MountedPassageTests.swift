import AppKit
import CryptoKit
import PDFKit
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

    init(_ scope: Protection = .protected, sampling: ReviewReadClock? = nil) {
        _ = NSApplication.shared
        session = WindowSession(scope: scope, authenticator: PassageOwner())
        protection = WindowProtection(
            session: session, clock: sampling ?? clock, visible: { true }, cover: {})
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

    func openOriginal() async throws -> OriginalReader {
        await protection?.unlock()?.value
        try await session.open(request)
        try session.perform(.mode(.original))
        let hit = try #require(try await session.find("the two readings"))
        let reader = OriginalReader(frame: window.frame, owner: session)
        window.contentView = reader
        try reader.display(request.revision, at: hit.position, scheme: .dark, selecting: hit.utf16Count)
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

@Test(.readerFixture) @MainActor
func textInputRequestsExpireBeforeTheAlarmAndLockClearsTheOriginalStore() async throws {
    let book = MountedPassage()
    defer { book.close() }
    let reader = try await book.open()
    let text: NSTextView = reader.text
    let storage = try #require(text.textStorage)
    let selected = text.selectedRange()
    var actual = NSRange()
    book.clock.advance(.seconds(299), deliver: false)
    let hasMatch =
        text.attributedSubstring(forProposedRange: selected, actualRange: &actual)?.string
        == "the two readings"
    try #require(hasMatch && actual == selected && storage.length > 0)
    let hasText = text.attributedString().string.contains(book.marker.uuidString)
    try #require(hasText && selected.length > 0 && !text.unionRectInVisibleSelectedRange.isEmpty)
    try #require(text.rtf(from: selected)?.isEmpty == false && text.rtfd(from: selected)?.isEmpty == false)
    let frame = text.firstRect(forCharacterRange: selected, actualRange: &actual)
    try #require(!frame.isEmpty && actual.length > 0)
    let point = NSPoint(x: frame.midX, y: frame.midY)
    try #require(text.characterIndex(for: point) != NSNotFound)

    book.clock.advance(.seconds(1), deliver: false)
    let hidden = text.attributedSubstring(forProposedRange: selected, actualRange: &actual) == nil
    #expect(hidden && actual.length == 0)
    let documentHidden = text.attributedString().length == 0
    #expect(documentHidden && text.selectedRange().length == 0)
    #expect(text.unionRectInVisibleSelectedRange.isEmpty)
    let noRTF = text.rtf(from: selected) == nil && text.rtfd(from: selected) == nil
    #expect(noRTF)
    actual = selected
    #expect(text.firstRect(forCharacterRange: selected, actualRange: &actual).isEmpty)
    #expect(actual.length == 0 && text.characterIndex(for: point) == NSNotFound)
    #expect(book.protection?.state == .unlocked)
    book.protection?.lock()
    #expect(storage.length == 0)
    let fresh = try await book.open()
    let freshText = fresh.text.string.contains(book.marker.uuidString)
    #expect(freshText && fresh.isUsingTextKit2 && storage.length == 0 && text.string.isEmpty)
}

@Test(.readerFixture) @MainActor
func selectionExpiringDuringAReadDoesNotBecomeTheFirstPosition() async throws {
    let clock = ReviewReadClock()
    let book = MountedPassage(sampling: clock)
    defer { book.close() }
    let reader = try await book.open()
    let start = clock.count
    let selected = reader.selectionStart
    let samples = clock.count - start
    try #require(selected != nil && samples > 0)

    clock.expire(on: samples)
    #expect(reader.selectionStart == nil)
    #expect(book.protection?.state == .unlocked)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func reflowUnderACoverPreservesSelectionWithoutPublishingIt(scope: Protection) async throws {
    let book = MountedPassage(scope)
    defer { book.close() }
    let reader = try await book.open()
    let revision = try book.session.perform(.read).revision
    let slice = try await book.session.slice(pages: 0..<4, for: revision)
    let selected = reader.text.selectedRange()
    try #require(selected.length > 0)

    reader.isHidden = true
    try reader.display(slice, scheme: .light, increasedContrast: true)
    #expect(reader.text.selectedRange().length == 0)
    let hidden = reader.text.attributedSubstring(forProposedRange: selected, actualRange: nil) == nil
    #expect(hidden)
    reader.isHidden = false
    #expect(reader.text.selectedRange() == selected)
}

private enum OriginalObservation: CaseIterable { case position, pageNotification, selectionNotification }

@Test(.readerFixture, arguments: OriginalObservation.allCases) @MainActor
private func observingMountedOriginalCannotLockDuringLayout(_ observation: OriginalObservation) async throws {
    let book = MountedPassage()
    defer { book.close() }
    let reader = try await book.openOriginal()
    book.clock.advance(.seconds(299), deliver: false)
    try #require(reader.pageIndex != nil)
    var callbacks = 0
    reader.onPosition = { _ in callbacks += 1 }
    reader.onSelection = { _ in callbacks += 1 }
    book.clock.advance(.seconds(1), deliver: false)
    switch observation {
    case .position: #expect(reader.pageIndex == nil)
    case .pageNotification:
        NotificationCenter.default.post(name: .PDFViewPageChanged, object: reader.pdf)
    case .selectionNotification:
        NotificationCenter.default.post(name: .PDFViewSelectionChanged, object: reader.pdf)
    }
    #expect(callbacks == 0)
    #expect(book.protection?.state == .unlocked)
    #expect(throws: ReadingError.locked) { _ = try book.session.permit() }
    #expect(book.protection?.state == .locked())
    #expect(reader.pdf.document == nil && reader.pageIndex == nil)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func aCoveredDocumentDoesNotOfferItsCopyCommand(scope: Protection, original: Bool) async throws {
    let book = MountedPassage(scope)
    defer { book.close() }
    let surface: NSView
    let target: NSView
    if original {
        let reader = try await book.openOriginal()
        surface = reader
        target = reader.pdf
    } else {
        let reader = try await book.open()
        surface = reader
        target = reader.text
    }
    let event = try #require(
        NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: book.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
            pressure: 1))
    try #require(target.menu(for: event)?.items.first?.action == #selector(NSText.copy(_:)))
    surface.isHidden = true
    #expect(target.menu(for: event) == nil)
    surface.isHidden = false
    #expect(target.menu(for: event)?.items.first?.action == #selector(NSText.copy(_:)))
    book.session.close()
    #expect(target.menu(for: event) == nil)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func preparingCopyRequiresTheVisibleSelectionThroughTheEndOfTheRead(original: Bool) async throws {
    let clock = ReviewReadClock()
    let book = MountedPassage(sampling: clock)
    defer { book.close() }
    let surface: NSView
    let selection: @MainActor () -> String?
    if original {
        let reader = try await book.openOriginal()
        surface = reader
        selection = { reader.pdf.textForCopy() }
    } else {
        let reader = try await book.open()
        surface = reader
        selection = { reader.text.textForCopy() }
    }
    surface.isHidden = true
    let covered = selection() == nil
    #expect(covered)
    surface.isHidden = false
    let grant = try book.session.permit()
    let start = clock.count
    let matches = selection() == "the two readings"
    let samples = clock.count - start
    try #require(matches && samples > 0)

    // Exercise preparation only. A test must never write the system clipboard.
    clock.expire(on: samples)
    let withheld = selection() == nil
    #expect(withheld)
    #expect((try? grant.check()) == nil)
    book.protection?.lock()
    let afterLock = selection() == nil
    #expect(afterLock)
}
