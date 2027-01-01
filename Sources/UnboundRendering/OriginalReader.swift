import AppKit
import PDFKit
import UnboundCore

/// PDFKit owns a separate in-memory document on the UI actor. Never give it a source URL.
@MainActor
public final class OriginalReader: NSView, ReadingSurface {
    private weak var owner: WindowSession?
    let pdf: SnapshotPDFView
    private let shade = PageShade()
    private var aligning = false
    private var lastSelection: (page: Int, range: NSRange)?
    private var lastCenter: Int?
    private var alignedScale: CGFloat?
    private var settling: UUID?
    private var alignedPage: Int?
    weak var zoomState: WindowZoom?
    var pendingPage: (() -> Int?)?
    var onPosition: ((SourcePosition) -> Void)?
    var onSelection: ((SourcePosition) -> Void)?

    var whenSized: ((OriginalReader) -> Void)?

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil && whenSized != nil { needsLayout = true }
    }

    public override func layout() {
        super.layout()
        guard window != nil, !bounds.isEmpty, let pending = whenSized else { return }
        whenSized = nil
        pending(self)
    }

    // When the entire document fits, even scrolling to an end page cannot
    // put it at the center. Keep the requested page until the center moves.
    public var pageIndex: Int? {
        guard let center = centerPage else { return nil }
        return center == lastCenter ? alignedPage ?? center : center
    }

    private var centerPage: Int? {
        guard pdf.presentedReading != nil, let doc = pdf.document,
            let page = pdf.page(for: CGPoint(x: pdf.bounds.midX, y: pdf.bounds.midY), nearest: true)
        else { return nil }
        let index = doc.index(for: page)
        return index < doc.pageCount && pdf.presentedReading != nil ? index : nil
    }

    public var isDimmed: Bool {
        get { !shade.isHidden }
        set { shade.isHidden = !newValue }
    }

    public init(frame: NSRect, owner: WindowSession) {
        self.owner = owner
        pdf = SnapshotPDFView(owner: owner)
        super.init(frame: frame)
        pdf.delegate = self
        // PDFKit exposes descendants in place of its own PDFView. Name their
        // container so the document remains navigable as a group.
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("original.pages")
        setAccessibilityLabel(String(localized: "Original PDF"))
        setAccessibilityElement(false)
        pdf.displayMode = .singlePageContinuous
        pdf.displayDirection = .vertical
        pdf.displayBox = .cropBox
        pdf.acceptsDraggedFiles = false
        pdf.autoScales = true
        pdf.displaysPageBreaks = true
        pdf.pageBreakMargins = NSEdgeInsets(top: 14, left: 18, bottom: 14, right: 18)
        shade.isHidden = true
        shade.setAccessibilityElement(false)
        for view in [pdf, shade] as [NSView] {
            view.autoresizingMask = [.width, .height]
            view.frame = bounds
            addSubview(view)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(observePage), name: .PDFViewPageChanged, object: pdf)
        NotificationCenter.default.addObserver(
            self, selector: #selector(observeScale), name: .PDFViewScaleChanged, object: pdf)
        NotificationCenter.default.addObserver(
            self, selector: #selector(observeSelection), name: .PDFViewSelectionChanged, object: pdf)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    public func display(
        _ revision: UUID, at position: SourcePosition, scheme: Scheme, selecting length: Int = 0
    ) throws {
        guard let owner else { throw ReadingError.closed }
        let bytes = try owner.originalBytes(for: revision)
        guard let doc = (pdf.revision == revision ? pdf.document : nil) ?? PDFDocument(data: bytes),
            !doc.isLocked
        else { throw PDFReadError.invalid }
        guard (0..<doc.pageCount).contains(position.page),
            let page = doc.page(at: position.page), position.offset >= 0, length >= 0,
            (position.offset == 0 && length == 0)
                || (doc.allowsCopying && length <= page.numberOfCharacters - position.offset)
        else { throw ReadingError.invalidPosition }
        let selection: PDFSelection?
        if length == 0 {
            selection = nil
        } else {
            guard let match = page.selection(for: NSRange(location: position.offset, length: length))
            else { throw ReadingError.invalidPosition }
            selection = match
        }
        try owner.bind(self, to: revision)
        // Installing the document and a Find match can both notify observers.
        // Neither is a second choice of passage.
        settling = nil
        aligning = true
        defer { aligning = false }
        pdf.backgroundColor = NSColor(readerRGB: scheme == .dark ? 0x151619 : 0xE9E9EB)
        let initial = pdf.document !== doc
        if initial {
            guard let opening = owner.installedOpening else { throw ReadingError.stale }
            if owner.scope == .protected {
                guard let grant = owner.presentationPermit else { throw ReadingError.stale }
                pdf.protectedPages = OriginalAccessibility(reader: self, opening: opening, grant: grant)
            }
            pdf.opening = opening
            pdf.revision = revision
            pdf.document = doc
            if owner.scope == .protected { pdf.guardScrollerHits() }
            pdf.autoScales = true
        }
        // A clip-view scroll alone can report the new page while its canvas is still blank.
        // Materialize the destination with PDFKit, then align the character without a second visit.
        if initial || pageIndex != position.page { pdf.go(to: page) }
        lastSelection = length > 0 ? (position.page, NSRange(location: position.offset, length: length)) : nil
        pdf.currentSelection = selection
        pdf.isHidden = false
        setAccessibilityElement(true)
        try align(page, at: position)
    }

    private func align(_ page: PDFPage, at position: SourcePosition) throws {
        pdf.layoutSubtreeIfNeeded()
        guard let surface = pdf.documentView else { throw PDFReadError.invalid }
        let bounds = page.bounds(for: pdf.displayBox)
        var target = bounds
        var context = pdf.pageBreakMargins.top
        // A page jump and a match on the first character both use offset zero.
        // Only the latter should scroll past artwork above the first line.
        let selected =
            lastSelection?.page == position.page && lastSelection?.range.location == position.offset
        if position.offset > 0 || selected, position.offset < page.numberOfCharacters,
            let selection = page.selection(for: NSRange(location: position.offset, length: 1))
        {
            let rect = selection.bounds(for: page)
            if !rect.isEmpty && !rect.isInfinite && rect.intersects(bounds) {
                target = rect
                context = min(96, surface.visibleRect.height / 4)
            }
        }
        let rect = surface.convert(pdf.convert(target, from: page), from: pdf)
        let visible = surface.visibleRect
        // Keep the passage near the top when zoomed in. When more than
        // one page fits, center the selected page itself so the next page
        // does not become current merely because the window is tall.
        let pageFrame = surface.convert(pdf.convert(bounds, from: page), from: pdf)
        let y: CGFloat
        if visible.height >= pageFrame.height {
            y = pageFrame.midY - visible.height / 2
        } else {
            let ideal = surface.isFlipped ? rect.minY - context : rect.maxY - visible.height + context
            let margin = pdf.pageBreakMargins.top
            y = min(pageFrame.maxY - visible.height + margin, max(pageFrame.minY - margin, ideal))
        }
        var x = visible.minX
        if rect.width < visible.width && (rect.minX < visible.minX || rect.maxX > visible.maxX) {
            x = rect.midX - visible.width / 2
        }
        if x.isFinite && y.isFinite { surface.scroll(NSPoint(x: x, y: y)) }
        lastCenter = centerPage
        alignedPage = position.page
        alignedScale = pdf.scaleFactor
    }

    func canZoom(_ command: ZoomCommand) -> Bool {
        guard pdf.presentedReading?.mode == .original else { return false }
        switch command {
        case .zoomIn: return pdf.canZoomIn
        case .zoomOut: return pdf.canZoomOut
        case .actualSize: return pdf.autoScales || pdf.scaleFactor != 1
        case .fit: return !pdf.autoScales
        }
    }

    func zoom(_ command: ZoomCommand) {
        guard !aligning, !isHiddenOrHasHiddenAncestor, canZoom(command) else { return }
        aligning = true
        pdf.autoScales = command == .fit
        switch command {
        case .zoomIn: pdf.zoomIn(nil)
        case .zoomOut: pdf.zoomOut(nil)
        case .actualSize: pdf.scaleFactor = 1
        case .fit: break
        }
        aligning = false
        zoomState?.update(self)
        settleLayout()
    }

    func restoreScale(_ factor: CGFloat) {
        guard !aligning else { return }
        aligning = true
        pdf.autoScales = false
        pdf.scaleFactor = factor
        aligning = false
        settleLayout()
    }

    public override func resizeSubviews(withOldSize oldSize: NSSize) {
        let wasAligning = aligning
        aligning = true
        super.resizeSubviews(withOldSize: oldSize)
        aligning = wasAligning
        guard !wasAligning, settling == nil else { return }
        // Opening or closing a panel can resize the canvas between two page
        // turns in one event. Only a scale change needs a deferred alignment.
        guard let current = pdf.presentedReading, current.mode == .original else { return }
        guard pdf.scaleFactor == alignedScale else { return settleLayout() }
        lastCenter = centerPage
        alignedPage = pendingPage?() ?? current.anchor.page
        zoomState?.update(self)
    }

    @objc private func observeScale() {
        guard !aligning, pdf.presentedReading?.mode == .original else { return }
        zoomState?.update(self)
        guard pdf.scaleFactor != alignedScale else { return }
        settleLayout()
    }

    // PDFKit can deliver a new center both before its scale notification
    // and after the setter returns. Never set a scale from a layout callback.
    private func settleLayout() {
        guard let current = pdf.presentedReading, current.mode == .original else { return }
        let id = UUID()
        settling = id
        DispatchQueue.main.async { [weak self] in
            guard let self, self.settling == id else { return }
            defer { self.settling = nil }
            guard let current = self.pdf.presentedReading, current.mode == .original else { return }
            let index = self.pendingPage?() ?? current.anchor.page
            guard let page = self.pdf.document?.page(at: index) else { return }
            let position =
                index == current.anchor.page ? current.anchor : SourcePosition(page: index, offset: 0)
            self.aligning = true
            defer { self.aligning = false }
            try? self.align(page, at: position)
            self.zoomState?.update(self)
        }
    }

    @objc private func observePage() {
        guard !aligning, settling == nil, pdf.scaleFactor == alignedScale,
            !isHiddenOrHasHiddenAncestor, let onPosition, let current = pdf.presentedReading,
            current.mode == .original, let index = centerPage
        else { return }
        // A redraw can repeat the center while a page or selection is mapping.
        // Only a new center should supersede the pending position.
        guard lastCenter != index else { return }
        alignedPage = nil
        lastCenter = index
        // A quick return to the same page also cancels a queued page change.
        onPosition(index == current.anchor.page ? current.anchor : SourcePosition(page: index, offset: 0))
    }

    @objc private func observeSelection() {
        guard !aligning, !isHiddenOrHasHiddenAncestor, let onSelection,
            let current = pdf.presentedReading, current.mode == .original,
            current.summary.allowsCopy, let document = pdf.document, document.allowsCopying
        else { return }
        guard let selection = pdf.currentSelection, selection.pages.count == 1,
            let page = selection.pages.first, page.document === document,
            selection.numberOfTextRanges(on: page) == 1
        else {
            lastSelection = nil
            return
        }
        let index = document.index(for: page)
        let range = selection.range(at: 0, on: page)
        // A delayed notification can describe the same Find highlight after layout.
        if lastSelection?.page == index, lastSelection?.range == range { return }
        lastSelection = nil
        // The selected page may be visible before the viewport reports it.
        // Another page's text mapping is checked when extraction finishes.
        guard (0..<document.pageCount).contains(index), range.length > 0, range.location >= 0,
            range.length <= page.numberOfCharacters - range.location
        else { return }
        if index == current.page.index {
            guard current.page.mapsSelection(at: range.location) else { return }
        } else {
            guard pdf.visibleRect.intersects(pdf.convert(selection.bounds(for: page), from: page))
            else { return }
        }
        lastSelection = (index, range)
        // PDFKit can move the center before delivering its page notification.
        // Report that turn even if the selection later proves unmappable.
        observePage()
        guard pdf.presentedReading != nil else { return }
        onSelection(SourcePosition(page: index, offset: range.location))
    }

    public func clearReading() {
        whenSized = nil
        settling = nil
        alignedScale = nil
        alignedPage = nil
        zoomState = nil
        pendingPage = nil
        onPosition = nil
        onSelection = nil
        lastSelection = nil
        lastCenter = nil
        pdf.protectedPages = nil
        setAccessibilityElement(false)
        pdf.isHidden = true
        pdf.opening = nil
        pdf.revision = nil
        pdf.clearSelection()
        pdf.highlightedSelections = nil
        pdf.document = nil
        isDimmed = false
    }
}

private final class PageShade: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.23).setFill()
        dirtyRect.fill()
    }
}

final class SnapshotPDFView: PDFView {
    private(set) weak var owner: WindowSession?
    var revision: UUID?
    fileprivate var opening: UUID?
    fileprivate var presentedReading: ReadingSnapshot? {
        guard let opening, let reading = owner?.presentedReading(for: opening),
            reading.revision == revision
        else { return nil }
        return reading
    }
    private let isProtected: Bool
    private var scrollerObservations: [NSKeyValueObservation] = []
    var protectedPages: OriginalAccessibility? {
        didSet { scrollerObservations.removeAll() }
    }

    init(owner: WindowSession) {
        self.owner = owner
        isProtected = owner.scope == .protected
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func accessibilityChildren() -> [Any]? {
        guard isProtected else { return super.accessibilityChildren() }
        guard let protectedPages, protectedPages.allows() else { return [] }
        return protectedPages.elements(super.accessibilityChildren())
    }

    // These NSObject entry points also run before installation and during teardown.
    // Never fall back to unguarded PDFKit objects in a private window.
    nonisolated fileprivate var accessibleRoot: OriginalAccessibilityElement? {
        guard Thread.isMainThread else { return nil }
        return NSAccessibility.unignoredDescendant(of: self) as? OriginalAccessibilityElement
    }

    override var accessibilityFocusedUIElement: Any? {
        guard isProtected else { return super.accessibilityFocusedUIElement }
        return accessibleRoot?.represent(super.accessibilityFocusedUIElement)
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard isProtected else { return super.accessibilityHitTest(point) }
        return accessibleRoot?.accessibilityHitTest(point)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard isProtected, let hit, hit !== self else { return hit }
        // NSWindow can start an accessibility hit on the innermost mouse target,
        // skipping PDFView entirely. Preserve PDFKit's gesture handling while
        // routing the ignored page surface back through its guarded parent.
        if let bar = hit as? OriginalScroller { return bar.currentPDF === self ? bar : nil }
        if !hit.isAccessibilityElement() {
            let parent =
                documentView.flatMap { hit.isDescendant(of: $0) ? $0 : nil }
                ?? hit.enclosingScrollView
            hit.setAccessibilityParent(protectedPages?.element(parent) ?? self)
            return hit
        }
        return self
    }

    fileprivate func guardScrollerHits() {
        guard let scroll = documentView?.enclosingScrollView else { return }
        // PDFKit can add or replace either bar after a zoom. Install the guard
        // when AppKit assigns the control, before a client can retain a hit.
        scrollerObservations = [\NSScrollView.verticalScroller, \.horizontalScroller].map { key in
            let install: @MainActor (NSScrollView) -> Void = { [weak self] scroll in
                guard let self, let pages = self.protectedPages, let bar = scroll[keyPath: key],
                    (bar as? OriginalScroller)?.presentation !== pages
                else { return }
                let replacement = OriginalScroller(frame: bar.frame)
                replacement.pdf = self
                replacement.presentation = pages
                replacement.controlSize = bar.controlSize
                replacement.scrollerStyle = bar.scrollerStyle
                replacement.knobStyle = bar.knobStyle
                scroll[keyPath: key] = replacement
            }
            return scroll.observe(key, options: [.initial]) { scroll, _ in
                MainActor.assumeIsolated { install(scroll) }
            }
        }
    }

    // The Original surface is read-only. PDF actions never control the app or open external content.
    override func perform(_ action: PDFAction) {}

    // PDFKit records visits internally. A second responder-chain history would
    // silently move this view away from the session's source anchor.
    override var canGoBack: Bool { false }
    override var canGoForward: Bool { false }
    override func goBack(_ sender: Any?) {}
    override func goForward(_ sender: Any?) {}

    override func print(with printInfo: NSPrintInfo, autoRotate doRotate: Bool) {}
    override func print(
        with printInfo: NSPrintInfo, autoRotate doRotate: Bool, pageScaling scale: PDFPrintScalingMode
    ) {}

    private func canCopy() -> Bool {
        guard !isHiddenOrHasHiddenAncestor, let opening, let owner,
            owner.installedOpening == opening, let snapshot = try? owner.perform(.copy)
        else { return false }
        return snapshot.revision == revision
    }

    func textForCopy() -> String? {
        guard canCopy(), let value = currentSelection?.string, !value.isEmpty,
            !isHiddenOrHasHiddenAncestor, presentedReading != nil
        else { return nil }
        return value
    }

    override func copy(_ sender: Any?) {
        guard let value = textForCopy() else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(value, forType: .string)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard canCopy() else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "Copy"), action: #selector(copy(_:)), keyEquivalent: "c")
        return menu
    }
}

// NSScroller hit tests can return a button whose parent is the live native
// bar. Keep AppKit's drawing and tracking, and bind those hits just like pages.
private final class OriginalScroller: NSScroller {
    weak var pdf: SnapshotPDFView?
    weak var presentation: OriginalAccessibility?
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    var currentPDF: SnapshotPDFView? {
        guard let pdf, let presentation, pdf.protectedPages === presentation,
            isDescendant(of: pdf), presentation.allows()
        else { return nil }
        return pdf
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard Thread.isMainThread, let pdf = MainActor.assumeIsolated({ self.currentPDF }) else { return nil }
        return pdf.accessibleRoot?.represent(super.accessibilityHitTest(point))
    }
}

extension OriginalReader: PDFViewDelegate {
    public nonisolated func pdfViewWillClick(onLink sender: PDFView, with url: URL) {}
    public nonisolated func pdfViewOpenPDF(_ sender: PDFView, forRemoteGoToAction action: PDFActionRemoteGoTo)
    {}
    public nonisolated func pdfViewPerformPrint(_ sender: PDFView) {}
}
