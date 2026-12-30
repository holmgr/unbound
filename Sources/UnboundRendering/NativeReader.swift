import AppKit
import UnboundCore

/// Read-only, window-scoped text. Never consult NSLayoutManager, which switches the view to TextKit 1.
@MainActor
public final class NativeReader: NSScrollView, ReadingSurface, NSTextViewDelegate {
    private weak var owner: WindowSession?
    private var slice: ReadingSlice?
    private var measure: CGFloat = 660
    private var aligningViewport = false
    let text = PassageView(usingTextLayoutManager: true)
    public var onOriginal: ((Int) -> Void)?
    var onPosition: ((SourcePosition) -> Void)?
    var onSelection: ((SourcePosition) -> Void)?
    var whenSized: ((NativeReader) -> Void)?
    var onViewportChange: (() -> Void)?
    private var lastOrigin: NSPoint = .zero
    private var lastSelection = NSRange()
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
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(observeScroll), name: NSView.boundsDidChangeNotification,
            object: contentView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    isolated deinit {
        text.delegate = nil
        text.presentation = nil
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

    // AppKit temporarily moves the clip view while rebasing to the window's
    // pixel grid, including on first attachment. Keep the line in place and
    // don't publish those transient positions as deliberate navigation.
    public override func viewDidChangeBackingProperties() {
        guard !aligningViewport, slice != nil else {
            super.viewDidChangeBackingProperties()
            return
        }
        aligningViewport = true
        defer { aligningViewport = false }
        super.viewDidChangeBackingProperties()
        lastOrigin = contentView.bounds.origin
    }

    public override func setFrameSize(_ newSize: NSSize) {
        if frame.isEmpty || newSize.width <= 0 || newSize.height <= 0 {
            aligningViewport = true
            defer { aligningViewport = false }
            super.setFrameSize(newSize)
            guard !bounds.isEmpty, documentView === text else { return }
            tile()
            text.setFrameSize(
                NSSize(width: contentSize.width, height: max(text.frame.height, contentSize.height)))
            let pending = whenSized
            whenSized = nil
            pending?(self)
            return
        }
        guard !aligningViewport, newSize != frame.size, let saved = captureViewport() else {
            super.setFrameSize(newSize)
            return
        }
        aligningViewport = true
        defer { aligningViewport = false }
        super.setFrameSize(newSize)
        tile()
        guard let slice, let flow = owner?.presentedFlow(for: slice) else { return }
        try? positionViewport(at: saved.position, in: flow, distanceFromTop: saved.y)
        guard text.canPresent else { return }
        onViewportChange?()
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
        guard let opening = owner.installedOpening else { throw ReadingError.stale }
        let grant = try owner.permit()
        let reading = try owner.perform(.read)
        let style = reading.style
        let colors = style.palette.colors(system: scheme, increasedContrast: increasedContrast)
        let attributed = try NativeTypesetter.render(flow, style: style, colors: colors, permit: grant)
        let viewport = captureViewport()
        let oldRange = text.layoutSelection
        let oldPosition = selectionStart
        try owner.bind(self, to: slice.revision)
        guard owner.installedOpening == opening else { throw ReadingError.stale }
        self.slice = slice
        text.presentation = (opening, grant, reading.summary.allowsCopy)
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
        if let viewport, flow.offset(for: viewport.position) != nil {
            try reveal(viewport.position, distanceFromTop: viewport.y)
            // A resize can sample this line before TextKit lays out the new clip.
            // Until then, the insertion point lookup can return the document end.
            text.layoutSubtreeIfNeeded()
        }
    }

    public var selectionStart: SourcePosition? {
        let range = text.layoutSelection
        guard let slice, let flow = owner?.presentedFlow(for: slice) else { return nil }
        return flow.position(at: range.location)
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

    @objc private func observeScroll() {
        let origin = contentView.bounds.origin
        // AppKit rounds the clip origin to a device pixel after inserting a view.
        // That adjustment is not an instruction to replace a selected passage.
        let pixel = 1 / max(1, window?.backingScaleFactor ?? 1)
        guard abs(lastOrigin.y - origin.y) >= pixel else { return }
        lastOrigin = origin
        guard !aligningViewport, let onPosition, let position = visiblePosition else { return }
        // AppKit reports a new selection before scrolling it into view. Revealing
        // the same range after scrolling away moves only the viewport, without
        // issuing a new selection or promoting the line above the requested text.
        switch text.accessibilityReveal {
        case nil: onPosition(position)
        case .newSelection: break
        case .existingSelection:
            if let selected = selectionStart { onPosition(selected) }
        }
        onViewportChange?()
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        // Remember programmatic selections too. A repeated notification after
        // layout is not a manual change, but a shorter range at the same start is.
        let range = text.layoutSelection
        guard range != lastSelection else { return }
        lastSelection = range
        guard !aligningViewport, text.canPresent, let select = onSelection ?? onPosition, range.length > 0,
            let position = selectionStart
        else { return }
        select(position)
    }

    public func clearReading() {
        onPosition = nil
        onSelection = nil
        onViewportChange = nil
        whenSized = nil
        slice = nil
        text.presentation = nil
        lastSelection = NSRange()
        discardText()
    }
}

final class PassageView: NSTextView {
    enum AccessibilityReveal { case newSelection, existingSelection }

    weak var owner: WindowSession?
    fileprivate var presentation: (opening: UUID, grant: SessionPermit, allowsCopy: Bool)?
    var accessibilityReveal: AccessibilityReveal?

    // A covered surface can reflow. Preserve its selection internally without
    // interpreting an unavailable text-input response as the first character.
    fileprivate var layoutSelection: NSRange { super.selectedRange() }

    // The alarm may still be queued. Queries must not revoke the session from inside AppKit.
    var canPresent: Bool {
        guard !isHiddenOrHasHiddenAncestor, let owner, let presentation else { return false }
        return owner.installedOpening == presentation.opening
            && owner.presentationPermit === presentation.grant
    }

    func canPerform(_ command: ReadingCommand) -> Bool {
        guard !isHiddenOrHasHiddenAncestor, let owner, let presentation,
            owner.installedOpening == presentation.opening,
            (try? owner.validate(presentation.grant)) != nil
        else { return false }
        return (try? owner.perform(command)) != nil
    }

    // Route selection through AppKit's mouse-tracking path. With the macOS 27
    // SDK a fresh set of text-selection recognizers otherwise survives each view.
    override func mouseDown(with event: NSEvent) {
        guard canPerform(.read) else { return }
        super.mouseDown(with: event)
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        owner?.scope == .ordinary && canPresent && presentation?.allowsCopy == true ? [.string] : []
    }

    func textForCopy() -> String? {
        guard canPerform(.copy) else { return nil }
        let range = layoutSelection
        guard range.length > 0 else { return nil }
        let selection = (string as NSString).substring(with: range)
        return canPresent ? selection : nil
    }

    override func copy(_ sender: Any?) {
        guard let selection = textForCopy() else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(selection, forType: .string)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard canPerform(.copy) else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "Copy"), action: #selector(copy(_:)), keyEquivalent: "c")
        menu.addItem(
            withTitle: String(localized: "Select All"), action: #selector(selectAll(_:)), keyEquivalent: "a")
        return menu
    }
}

extension NativeReader {
    var needsMoreText: Bool {
        let visible = contentView.documentVisibleRect
        guard !visible.isEmpty, text.canPresent else { return false }
        return text.bounds.height - visible.maxY < max(100, visible.height * 0.25)
    }

    public var visiblePosition: SourcePosition? {
        guard text.canPresent, let slice, let flow = owner?.presentedFlow(for: slice),
            !flow.text.isEmpty, !contentView.documentVisibleRect.isEmpty
        else { return nil }
        // The text view is already clipped by the new window during setFrameSize.
        // The clip view still describes the actual pre-resize passage.
        let visible = contentView.documentVisibleRect
        // TextKit can return the end of the document for a point above the
        // first glyph. While the top inset is visible the first item is in view.
        if visible.minY < text.textContainerOrigin.y { return flow.position(at: 0) }
        let point = NSPoint(
            x: text.textContainerOrigin.x + 1,
            y: visible.minY + min(20, visible.height * 0.1))
        let index = text.characterIndexForInsertion(at: point)
        return text.canPresent ? flow.position(at: index) : nil
    }

    private func captureViewport() -> (position: SourcePosition, y: CGFloat)? {
        guard let slice, let flow = owner?.presentedFlow(for: slice),
            let position = visiblePosition, let index = flow.offset(for: position),
            let line = lineFrame(at: index), line.intersects(contentView.documentVisibleRect)
        else { return nil }
        return (position, line.minY - contentView.documentVisibleRect.minY)
    }

    private func lineFrame(at index: Int) -> NSRect? {
        guard let layout = text.textLayoutManager, let content = layout.textContentManager,
            let start = content.location(content.documentRange.location, offsetBy: index)
        else { return nil }
        let end = content.location(start, offsetBy: 1) ?? start
        guard let range = NSTextRange(location: start, end: end) else { return nil }
        layout.ensureLayout(for: range)
        var frame: NSRect?
        layout.enumerateTextSegments(in: range, type: .standard, options: [.rangeNotRequired]) {
            _, box, _, _ in
            frame = box.offsetBy(dx: text.textContainerOrigin.x, dy: text.textContainerOrigin.y)
            return false
        }
        return frame
    }

    public func reveal(_ position: SourcePosition, distanceFromTop: CGFloat = 46) throws {
        guard let owner else { throw ReadingError.closed }
        _ = try owner.permit()
        guard let slice else { throw ReadingError.empty }
        try positionViewport(at: position, in: owner.read(slice), distanceFromTop: distanceFromTop)
    }

    private func positionViewport(
        at position: SourcePosition, in flow: ReadingFlow, distanceFromTop: CGFloat
    ) throws {
        guard distanceFromTop.isFinite, let index = flow.offset(for: position) else {
            throw ReadingError.invalidPosition
        }
        layoutSubtreeIfNeeded()
        // Stabilize TextKit's estimated fragment heights in this bounded slice before scrolling.
        if let layout = text.textLayoutManager, let range = layout.textContentManager?.documentRange {
            layout.ensureLayout(for: range)
            layout.textViewportLayoutController.layoutViewport()
        }
        text.scrollRangeToVisible(NSRange(location: index, length: 0))
        guard let frame = lineFrame(at: index), frame.minY.isFinite else {
            throw ReadingError.invalidPosition
        }
        let top = min(contentSize.height, max(-contentSize.height, distanceFromTop))
        let target = NSPoint(x: 0, y: frame.minY - top)
        contentView.scroll(to: target)
        reflectScrolledClipView(contentView)
    }
}
