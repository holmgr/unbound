import AppKit

// AppKit serves these requests independently of the text area's main value, even
// to clients that retained the view before the window was covered or locked.
extension PassageView {
    func accessible<T>(_ read: @autoclosure () -> T, otherwise fallback: T) -> T {
        guard canPresent else { return fallback }
        let result = read()
        // Layout and rich text conversion can take us past the deadline.
        return canPresent ? result : fallback
    }

    override func accessibilityValue() -> String? {
        accessible(super.accessibilityValue(), otherwise: nil)
    }

    override func accessibilitySelectedText() -> String? {
        accessible(super.accessibilitySelectedText(), otherwise: nil)
    }

    override func accessibilityString(for range: NSRange) -> String? {
        accessible(super.accessibilityString(for: range), otherwise: nil)
    }

    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        accessible(super.accessibilityAttributedString(for: range), otherwise: nil)
    }

    override func accessibilityRTF(for range: NSRange) -> Data? {
        accessible(super.accessibilityRTF(for: range), otherwise: nil)
    }

    override func accessibilityNumberOfCharacters() -> Int {
        accessible(super.accessibilityNumberOfCharacters(), otherwise: 0)
    }

    override func accessibilitySelectedTextRange() -> NSRange {
        accessible(super.accessibilitySelectedTextRange(), otherwise: NSRange())
    }

    override func accessibilitySelectedTextRanges() -> [NSValue]? {
        accessible(super.accessibilitySelectedTextRanges(), otherwise: nil)
    }

    override func accessibilityVisibleCharacterRange() -> NSRange {
        accessible(super.accessibilityVisibleCharacterRange(), otherwise: NSRange())
    }

    override func accessibilitySharedCharacterRange() -> NSRange {
        accessible(super.accessibilitySharedCharacterRange(), otherwise: NSRange())
    }

    override func accessibilitySharedTextUIElements() -> [Any]? {
        accessible(super.accessibilitySharedTextUIElements(), otherwise: nil)
    }

    override func accessibilityInsertionPointLineNumber() -> Int {
        accessible(super.accessibilityInsertionPointLineNumber(), otherwise: NSNotFound)
    }

    override func accessibilityLine(for index: Int) -> Int {
        accessible(super.accessibilityLine(for: index), otherwise: NSNotFound)
    }

    override func accessibilityRange(forLine line: Int) -> NSRange {
        accessible(super.accessibilityRange(forLine: line), otherwise: NSRange())
    }

    override func accessibilityRange(for point: NSPoint) -> NSRange {
        accessible(super.accessibilityRange(for: point), otherwise: NSRange())
    }

    override func accessibilityRange(for index: Int) -> NSRange {
        accessible(super.accessibilityRange(for: index), otherwise: NSRange())
    }

    override func accessibilityStyleRange(for index: Int) -> NSRange {
        accessible(super.accessibilityStyleRange(for: index), otherwise: NSRange())
    }

    override func accessibilityFrame(for range: NSRange) -> NSRect {
        accessible(super.accessibilityFrame(for: range), otherwise: .zero)
    }

    override func setAccessibilitySelectedTextRange(_ range: NSRange) {
        guard canPerform(.read) else { return }
        let previous = accessibilityReveal
        if range.length > 0 {
            accessibilityReveal = range == super.selectedRange() ? .existingSelection : .newSelection
        } else {
            accessibilityReveal = nil
        }
        defer { accessibilityReveal = previous }
        super.setAccessibilitySelectedTextRange(range)
    }

    override func setAccessibilitySelectedTextRanges(_ ranges: [NSValue]?) {
        guard canPerform(.read) else { return }
        super.setAccessibilitySelectedTextRanges(ranges)
    }

    override func setAccessibilityVisibleCharacterRange(_ range: NSRange) {
        guard canPerform(.read) else { return }
        super.setAccessibilityVisibleCharacterRange(range)
    }
}
