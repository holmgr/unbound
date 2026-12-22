import AppKit
import UnboundCore

/// Read-only, window-scoped text. Never consult NSLayoutManager, which switches the view to TextKit 1.
@MainActor
public final class NativeReader: NSScrollView, ReadingSurface, NSTextViewDelegate {
    private weak var owner: WindowSession?
    private var slice: ReadingSlice?
    private var measure: CGFloat = 660
    let text = PassageView(usingTextLayoutManager: true)
    public var onOriginal: ((Int) -> Void)?
    public var isUsingTextKit2: Bool { text.textLayoutManager != nil }

    public init(frame: NSRect, owner: WindowSession) {
        self.owner = owner
        super.init(frame: frame)
        borderType = .noBorder
        hasVerticalScroller = true
        autohidesScrollers = true
        drawsBackground = true
        text.setAccessibilityIdentifier("reader.passage")
        text.setAccessibilityLabel(String(localized: "Reading text"))
        text.owner = owner
        text.delegate = self
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = true
        text.allowsUndo = false
        text.usesAdaptiveColorMappingForDarkAppearance = false
        text.isAutomaticDataDetectionEnabled = false
        text.isAutomaticLinkDetectionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.isGrammarCheckingEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isAutomaticTextCompletionEnabled = false
        text.usesFindPanel = false
        text.usesFindBar = false
        text.displaysLinkToolTips = false
        text.isHorizontallyResizable = false
        text.isVerticallyResizable = true
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.autoresizingMask = .width
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.heightTracksTextView = false
        text.frame = CGRect(origin: .zero, size: contentSize)
        documentView = text
        setMargins()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    isolated deinit {
        text.delegate = nil
        discardText()
        if let layout = text.textLayoutManager {
            layout.textContentManager?.removeTextLayoutManager(layout)
        }
    }

    private func discardText() {
        // AppKit can keep the prior viewport's rendering surfaces after a storage
        // change, even after the host view goes away. Lay out the empty viewport now.
        let layout = text.textLayoutManager
        if let range = layout?.textContentManager?.documentRange {
            layout?.invalidateLayout(for: range)
        }
        text.setSelectedRange(NSRange(location: 0, length: 0))
        text.textStorage?.setAttributedString(NSAttributedString(string: ""))
        layout?.textViewportLayoutController.layoutViewport()
    }

    public override func tile() {
        super.tile()
        if documentView === text { setMargins() }
    }

    private func setMargins() {
        let inset = NSSize(width: max(24, floor((contentSize.width - measure) / 2)), height: 46)
        if text.textContainerInset != inset { text.textContainerInset = inset }
    }

    public func display(_ slice: ReadingSlice, scheme: Scheme, increasedContrast: Bool) throws {
        guard let owner else { throw ReadingError.closed }
        let flow = try owner.read(slice)
        let style = try owner.perform(.read).style
        let colors = style.palette.colors(system: scheme, increasedContrast: increasedContrast)
        let attributed = try NativeTypesetter.render(
            flow, style: style, colors: colors, permit: owner.permit())
        let oldRange = text.selectedRange()
        let oldPosition = oldRange.length > 0 ? selectionStart : nil
        try owner.bind(self, to: slice.revision)
        self.slice = slice
        text.revision = slice.revision
        backgroundColor = NSColor(readerRGB: colors.canvas)
        text.backgroundColor = backgroundColor
        text.linkTextAttributes = [
            .foregroundColor: NSColor(readerRGB: colors.link),
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand,
        ]
        text.selectedTextAttributes = [
            .backgroundColor: NSColor.selectedTextBackgroundColor,
            .foregroundColor: NSColor.selectedTextColor,
        ]
        measure = CGFloat(style.measure)
        setMargins()
        text.textStorage?.setAttributedString(attributed)
        if let oldPosition, let start = flow.offset(for: oldPosition),
            oldRange.length <= attributed.length - start
        {
            text.setSelectedRange(NSRange(location: start, length: oldRange.length))
        } else {
            text.setSelectedRange(NSRange(location: 0, length: 0))
        }
    }

    public var selectionStart: SourcePosition? {
        guard let owner, let slice, let flow = try? owner.read(slice) else { return nil }
        return flow.position(at: text.selectedRange().location)
    }

    public func select(_ position: SourcePosition, length: Int = 0) throws {
        guard let owner else { throw ReadingError.closed }
        _ = try owner.permit()
        guard let slice else { throw ReadingError.empty }
        let flow = try owner.read(slice)
        guard let start = flow.offset(for: position), length >= 0, length <= flow.text.utf16.count - start
        else { throw ReadingError.invalidPosition }
        let range = NSRange(location: start, length: length)
        text.setSelectedRange(range)
        text.scrollRangeToVisible(range)
    }

    public func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard textView === text, let owner, let slice, let flow = try? owner.read(slice),
            let page = link as? Int,
            flow.items.contains(where: {
                $0.page == page && $0.warning != nil && NSLocationInRange(charIndex, $0.range)
            })
        else { return true }
        onOriginal?(page)
        return true
    }

    public func clearReading() {
        slice = nil
        text.revision = nil
        discardText()
    }
}

final class PassageView: NSTextView {
    weak var owner: WindowSession?
    var revision: UUID?

    // Route selection through AppKit's mouse-tracking path. With the macOS 27
    // SDK a fresh set of text-selection recognizers otherwise survives each view.
    override func mouseDown(with event: NSEvent) {
        guard let owner, let revision, (try? owner.perform(.read).revision) == revision else { return }
        super.mouseDown(with: event)
    }

    private var mayCopy: Bool {
        guard let owner, let revision, let snapshot = try? owner.perform(.copy) else { return false }
        return snapshot.revision == revision
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        mayCopy && owner?.scope == .ordinary ? [.string] : []
    }

    override func copy(_ sender: Any?) {
        guard mayCopy, selectedRange().length > 0 else { return }
        let selection = (string as NSString).substring(with: selectedRange())
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(selection, forType: .string)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard mayCopy else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "Copy"), action: #selector(copy(_:)), keyEquivalent: "c")
        menu.addItem(
            withTitle: String(localized: "Select All"), action: #selector(selectAll(_:)), keyEquivalent: "a")
        return menu
    }
}
