import AppKit

// NSTextInputClient can query the selection independently of accessibility.
// Guard its replies, leaving TextKit's backing store and string consistent for
// the duration of a layout pass. The lock path empties that same store.
extension PassageView {
    override func attributedString() -> NSAttributedString {
        accessible(super.attributedString(), otherwise: NSAttributedString())
    }

    override func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?)
        -> NSAttributedString?
    {
        if let result = accessible(
            super.attributedSubstring(forProposedRange: range, actualRange: actualRange), otherwise: nil)
        {
            return result
        }
        actualRange?.pointee = NSRange()
        return nil
    }

    override func rtf(from range: NSRange) -> Data? {
        accessible(super.rtf(from: range), otherwise: nil)
    }

    override func rtfd(from range: NSRange) -> Data? {
        accessible(super.rtfd(from: range), otherwise: nil)
    }

    override func selectedRange() -> NSRange {
        accessible(super.selectedRange(), otherwise: NSRange())
    }

    override func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        if canPresent {
            let frame = super.firstRect(forCharacterRange: range, actualRange: actualRange)
            if canPresent { return frame }
        }
        actualRange?.pointee = NSRange()
        return .zero
    }

    override func characterIndex(for point: NSPoint) -> Int {
        accessible(super.characterIndex(for: point), otherwise: NSNotFound)
    }

    override var unionRectInVisibleSelectedRange: NSRect {
        accessible(super.unionRectInVisibleSelectedRange, otherwise: .zero)
    }
}
