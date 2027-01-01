import AppKit
import PDFKit
import UnboundCore

/// PDFKit's accessibility objects can answer text queries even after the
/// PDFView drops its document. Give clients a stable object for each native
/// element, owned by exactly one presentation. Nothing a client retains owns
/// the PDFKit objects, the grant, or the presentation.
final class OriginalAccessibility {
    private weak var reader: OriginalReader?
    private let authorize: @MainActor (ReadingCommand?) -> Bool
    private let nodes = NSMapTable<AnyObject, OriginalAccessibilityElement>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

    @MainActor init(reader: OriginalReader, opening: UUID, grant: SessionPermit) {
        self.reader = reader
        authorize = { [weak reader] command in
            guard let pdf = reader?.pdf, !pdf.isHiddenOrHasHiddenAncestor,
                let owner = pdf.owner, owner.installedOpening == opening, let revision = pdf.revision
            else { return false }
            if let command, (try? owner.perform(command).revision) != revision { return false }
            return owner.presentationPermit === grant && owner.installedOpening == opening
        }
    }

    // NSAccessibilityElement's Objective-C callbacks are not actor isolated.
    // Do not dispatch a late read or answer it off the main thread.
    func allows(_ command: ReadingCommand? = nil) -> Bool {
        guard Thread.isMainThread else { return false }
        let authorize = self.authorize
        return MainActor.assumeIsolated { authorize(command) }
    }

    func element(_ value: Any?) -> OriginalAccessibilityElement? {
        guard let source = value as? NSObject & NSAccessibilityProtocol else { return nil }
        if let element = source as? OriginalAccessibilityElement { return element }
        if let node = nodes.object(forKey: source) { return node }
        let node = OriginalAccessibilityElement(source, in: self)
        nodes.setObject(node, forKey: source)
        return node
    }

    func elements(_ values: [Any]?) -> [Any]? { values?.compactMap(element) }

    func parent(_ value: Any?) -> Any? {
        if value as AnyObject? === reader { return reader }
        return element(value)
    }
}

/// Forward only reading, selection and navigation. In particular, never
/// return a native parent, child, focused element or hit-test result.
final class OriginalAccessibilityElement: NSAccessibilityElement, NSAccessibilityElementProtocol {
    private weak var presentation: OriginalAccessibility?
    private weak var source: (NSObject & NSAccessibilityProtocol)?

    init(_ source: NSObject & NSAccessibilityProtocol, in presentation: OriginalAccessibility) {
        self.source = source
        self.presentation = presentation
        super.init()
    }

    private func read<Value>(_ body: (NSObject & NSAccessibilityProtocol) -> Value?) -> Value? {
        guard let presentation, presentation.allows(), let source else { return nil }
        let value = body(source)
        return presentation.allows() ? value : nil
    }

    func represent(_ value: Any?) -> OriginalAccessibilityElement? {
        guard let presentation, presentation.allows() else { return nil }
        return presentation.element(value)
    }

    override func isAccessibilityElement() -> Bool { read { $0.isAccessibilityElement() } ?? false }
    override func isAccessibilityEnabled() -> Bool { read { $0.isAccessibilityEnabled() } ?? false }
    override func isAccessibilityFocused() -> Bool { read { $0.isAccessibilityFocused() } ?? false }
    override func isAccessibilitySelected() -> Bool { read { $0.isAccessibilitySelected() } ?? false }
    override func accessibilityRole() -> NSAccessibility.Role? { read { $0.accessibilityRole() } }
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { read { $0.accessibilitySubrole() } }
    override func accessibilityOrientation() -> NSAccessibilityOrientation {
        read { $0.accessibilityOrientation() } ?? .unknown
    }
    override func accessibilityRoleDescription() -> String? { read { $0.accessibilityRoleDescription() } }
    override func accessibilityFrame() -> NSRect { read { $0.accessibilityFrame() } ?? .zero }
    override func accessibilityLabel() -> String? { read { $0.accessibilityLabel() } }
    // The navigation protocol requires a nonoptional identifier. The named
    // Original group owns the stable ID. Never derive one from PDF content.
    override func accessibilityIdentifier() -> String { "" }
    override func accessibilityTitle() -> String? { read { $0.accessibilityTitle() } }
    override func accessibilityHelp() -> String? { read { $0.accessibilityHelp() } }
    override func accessibilityValueDescription() -> String? { read { $0.accessibilityValueDescription() } }

    override func accessibilityValue() -> Any? {
        read { source in
            let value = source.accessibilityValue()
            if let text = value as? NSAttributedString { return guarded(text) }
            if let text = value as? String { return text }
            return value as? NSNumber
        }
    }

    override func accessibilityParent() -> Any? {
        read { presentation?.parent($0.accessibilityParent()) }
    }

    override func accessibilityChildren() -> [Any]? {
        read { presentation?.elements($0.accessibilityChildren()) }
    }

    override func accessibilityChildrenInNavigationOrder() -> [any NSAccessibilityElementProtocol]? {
        read { source in
            // Some native PDFKit children implement accessibility without
            // declaring the navigation protocol. Wrap them before bridging.
            let ordered = source.accessibilityChildrenInNavigationOrder() as NSArray?
            return ordered?.compactMap { presentation?.element($0) }
        }
    }

    override func accessibilityContents() -> [Any]? {
        read { presentation?.elements($0.accessibilityContents()) }
    }

    override func accessibilityVisibleChildren() -> [Any]? {
        read { presentation?.elements($0.accessibilityVisibleChildren()) }
    }

    override func accessibilitySelectedChildren() -> [Any]? {
        read { presentation?.elements($0.accessibilitySelectedChildren()) }
    }

    override func accessibilityHorizontalScrollBar() -> Any? {
        read { presentation?.element($0.accessibilityHorizontalScrollBar()) }
    }

    override func accessibilityVerticalScrollBar() -> Any? {
        read { presentation?.element($0.accessibilityVerticalScrollBar()) }
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        read { presentation?.element($0.accessibilityHitTest(point)) }
    }

    override var accessibilityFocusedUIElement: Any? {
        read { presentation?.element($0.accessibilityFocusedUIElement) }
    }

    override func accessibilityNumberOfCharacters() -> Int {
        read { $0.accessibilityNumberOfCharacters() } ?? 0
    }

    override func accessibilitySelectedText() -> String? { read { $0.accessibilitySelectedText() } }

    override func accessibilitySelectedTextRange() -> NSRange {
        read { $0.accessibilitySelectedTextRange() } ?? NSRange()
    }

    override func accessibilitySelectedTextRanges() -> [NSValue]? {
        read { $0.accessibilitySelectedTextRanges() }
    }

    override func accessibilityVisibleCharacterRange() -> NSRange {
        read { $0.accessibilityVisibleCharacterRange() } ?? NSRange()
    }

    override func accessibilityString(for range: NSRange) -> String? {
        read { $0.accessibilityString(for: range) }
    }

    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        read { $0.accessibilityAttributedString(for: range).map(guarded) }
    }

    private func guarded(_ string: NSAttributedString) -> NSAttributedString {
        // AppKit represents links and attachments with accessibility elements.
        let result = NSMutableAttributedString(attributedString: string)
        for key in [NSAttributedString.Key.accessibilityAttachment, .accessibilityLink] {
            string.enumerateAttribute(key, in: NSRange(location: 0, length: string.length)) {
                value, range, _ in
                guard let value else { return }
                result.removeAttribute(key, range: range)
                if let node = presentation?.element(value) {
                    result.addAttribute(key, value: node, range: range)
                }
            }
        }
        return result
    }

    override func accessibilityFrame(for range: NSRange) -> NSRect {
        read { $0.accessibilityFrame(for: range) } ?? .zero
    }

    override func accessibilityLine(for index: Int) -> Int {
        read { $0.accessibilityLine(for: index) } ?? NSNotFound
    }

    override func accessibilityRange(forLine line: Int) -> NSRange {
        read { $0.accessibilityRange(forLine: line) } ?? NSRange()
    }

    override func accessibilityRange(for point: NSPoint) -> NSRange {
        read { $0.accessibilityRange(for: point) } ?? NSRange()
    }

    override func accessibilityRange(for index: Int) -> NSRange {
        read { $0.accessibilityRange(for: index) } ?? NSRange()
    }

    override func accessibilityStyleRange(for index: Int) -> NSRange {
        read { $0.accessibilityStyleRange(for: index) } ?? NSRange()
    }

    // Actions go through the command boundary, including the idle check which
    // can lock the window. Never make that check while advertising an action.
    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        read { source in
            guard source.isAccessibilitySelectorAllowed(selector) else { return false }
            switch selector {
            case #selector(setAccessibilityValue(_:)):
                return source.accessibilityRole() == .scrollBar
            case #selector(accessibilityPerformPress):
                return source.accessibilityRole() == .button
                    && (source.accessibilityParent() as? NSAccessibilityProtocol)?.accessibilityRole()
                        == .scrollBar
            default:
                return super.isAccessibilitySelectorAllowed(selector)
            }
        } ?? false
    }

    private func target(_ selector: Selector, command: ReadingCommand = .read) -> NSAccessibilityProtocol? {
        guard presentation?.allows(command) == true, isAccessibilitySelectorAllowed(selector) else {
            return nil
        }
        return source
    }

    override func setAccessibilitySelectedTextRange(_ range: NSRange) {
        target(#selector(setAccessibilitySelectedTextRange(_:)), command: .copy)?
            .setAccessibilitySelectedTextRange(range)
    }

    override func setAccessibilitySelectedTextRanges(_ ranges: [NSValue]?) {
        target(#selector(setAccessibilitySelectedTextRanges(_:)), command: .copy)?
            .setAccessibilitySelectedTextRanges(ranges)
    }

    override func setAccessibilityFocused(_ focused: Bool) {
        target(#selector(setAccessibilityFocused(_:)))?.setAccessibilityFocused(focused)
    }

    override func setAccessibilityValue(_ value: Any?) {
        guard let number = value as? NSNumber, (0...1).contains(number.doubleValue) else { return }
        target(#selector(setAccessibilityValue(_:)))?.setAccessibilityValue(number)
    }

    override func accessibilityPerformPress() -> Bool {
        target(#selector(accessibilityPerformPress))?.accessibilityPerformPress() ?? false
    }
}
