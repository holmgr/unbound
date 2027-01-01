import Foundation
import Observation

public struct ReadingFocus: Identifiable, Sendable {
    public let id = UUID()
    public let position: SourcePosition
    fileprivate let match: SearchHit?
    public var selectionLength: Int { match?.utf16Count ?? 0 }
    public var originalSelectionLength: Int { match?.originalCount ?? 0 }
}

// Scrolling away and back can leave both the focus ID and the anchor
// unchanged. A queued answer or retry still belongs to the earlier visit.
package struct ReviewFocus: Equatable, Sendable {
    package let id: UUID
    fileprivate let version: UInt64
}

/// Only a successful open can bind these observable values to a window.
@MainActor @Observable
public final class ReadingPresentation: ReadingSurface {
    public let session: WindowSession
    package var reviewFocus: ReviewFocus? {
        guard let id = focus?.id, let version = session.reviewVersion else { return nil }
        return ReviewFocus(id: id, version: version)
    }

    // Read the observable backing value even while hidden. A new opening
    // after unlock must still invalidate a view of the empty presentation.
    private func presented<Value>(_ value: Value?) -> Value? {
        session.canPresentMetadata ? value : nil
    }

    public private(set) var reading: ReadingSnapshot? {
        get { presented(snapshot) }
        set { snapshot = newValue }
    }
    // Capturing progress can synchronously lock the session and clear this
    // surface. Recheck reading before publishing focus or preparing more pages.
    private var snapshot: ReadingSnapshot? {
        didSet {
            // Publishing another slice, redrawing or restoring the first frame
            // is never a new choice of reading position.
            guard let prior = oldValue, let reading, reading.revision == prior.revision,
                reading.anchor != prior.anchor || reading.mode != prior.mode || reading.style != prior.style
            else { return }
            guard reading.document == progress.trackingDocument else { return }
            session.fileResume?.invalidate()
            if let navigationInput, reading.anchor != prior.anchor || reading.mode != prior.mode {
                // Inspecting a graphic at the same passage changes only the
                // preferred mode. It must not promote the passage again.
                let intent =
                    reading.anchor == prior.anchor && navigationInput.intent == .focusedNavigation
                    ? ProgressIntent.focusedPreferences : navigationInput.intent
                progress.note(intent, order: navigationInput.order)
            } else {
                let intent: ProgressIntent =
                    reading.anchor == prior.anchor ? .focusedPreferences : .focusedNavigation
                progress.note(isFocused() ? intent : .restoreWindow)
            }
        }
    }
    private var preparedSlice: ReadingSlice?
    private var currentFocus: ReadingFocus?
    private var sourceName: String?
    public private(set) var slice: ReadingSlice? {
        get { presented(preparedSlice) }
        set { preparedSlice = newValue }
    }
    public private(set) var focus: ReadingFocus? {
        get { presented(currentFocus) }
        set { currentFocus = newValue }
    }
    public private(set) var fileName: String? {
        get { presented(sourceName) }
        set { sourceName = newValue }
    }
    public var isExpanding: Bool {
        (preparation != nil || queuedReaderExpansion != nil) && session.canPresentMetadata
    }

    /// PDFKit reports its center before extraction can commit the new anchor.
    /// A selection alone can be on a neighboring page without moving that center.
    public var visiblePage: Int? {
        guard let reading else { return nil }
        guard reading.mode == .original, let page = originalPageTurn?.position.page,
            (0..<reading.summary.pageCount).contains(page)
        else { return reading.anchor.page }
        return page
    }

    public let progress: WindowProgress
    @ObservationIgnored package var isFocused: @MainActor () -> Bool = { false }

    public init(session: WindowSession) {
        self.session = session
        progress = WindowProgress(session: session)
    }

    private var history = PassageHistory()
    private var preparation: UUID?
    private var queuedReaderExpansion: UUID?
    @ObservationIgnored private var warningSource: ReadingFocus?
    @MainActor final class NavigationInput {
        fileprivate let intent: ProgressIntent
        fileprivate var order: InputOrder?
        fileprivate let findExcursion: UUID?

        fileprivate init(_ intent: ProgressIntent, findExcursion: UUID?) {
            self.intent = intent
            self.findExcursion = findExcursion
        }
    }

    private struct UnregisteredInput {
        weak var input: NavigationInput?
    }

    private struct OriginalPageTurn {
        let position: SourcePosition
        let input: NavigationInput
        let failure: () -> Void
    }

    @ObservationIgnored private var navigationInput: NavigationInput?
    @ObservationIgnored private var unregisteredInputs: [UnregisteredInput] = []
    private var originalPageTurn: OriginalPageTurn?
    @ObservationIgnored private var originalSelectionPage: Int?
    // Keep the accepted version with the mapping. A later turn can finish
    // before the Find waiting for this particular input resumes.
    typealias OriginalPosition = (focus: UUID, anchor: SourcePosition, version: UInt64)
    private typealias OriginalMapping = (position: OriginalPosition, turn: NavigationInput?)
    private var pendingOriginalPosition: Task<OriginalMapping?, Never>? {
        didSet {
            if pendingOriginalPosition != nil, progress.document != nil { session.fileResume?.invalidate() }
        }
    }
    package var hasPendingOriginalPosition: Bool { pendingOriginalPosition != nil }

    private var navigationIntent: ProgressIntent { isFocused() ? .focusedNavigation : .restoreWindow }

    // A window can disappear or a peer can navigate before extraction finishes.
    // Only the input whose position we accept should order that edit.
    func captureNavigationInput(findExcursion: UUID? = nil) -> NavigationInput {
        let input = NavigationInput(navigationIntent, findExcursion: findExcursion)
        if progress.trackingDocument != nil {
            input.order = InputOrder(input.intent, revision: reading?.revision)
        }
        if progress.document == nil, input.intent == .focusedNavigation, reading?.origin == .local {
            // Until Remember succeeds, only the operation owns its input.
            unregisteredInputs.removeAll { $0.input == nil }
            unregisteredInputs.append(UnregisteredInput(input: input))
        }
        return input
    }

    package func prepareRegistration(in store: LibraryStore) throws -> LocalRegistration {
        let request = try session.prepareRegistration(in: store)
        try progress.stage(request)
        // A pending selection and a Find submitted after it each need their
        // own place after the initial save and before the next peer input.
        for entry in unregisteredInputs {
            entry.input?.order = InputOrder(.focusedNavigation, revision: request.edit.record.revision)
        }
        return request
    }

    package func register(_ request: LocalRegistration, using files: LocalFiles) async throws {
        do {
            try await session.rememberLocal(request, using: files, tracking: progress)
            if session.installedOpening == request.opening { unregisteredInputs.removeAll() }
        } catch {
            if progress.discardRegistration(request) {
                // A fresh Remember must order any unresolved inputs after its own initial save.
                for entry in unregisteredInputs { entry.input?.order = nil }
            }
            throw error
        }
    }

    public func clearReading() {
        history = PassageHistory()
        cancelOriginalPosition()
        unregisteredInputs.removeAll()
        preparation = nil
        warningSource = nil
        queuedReaderExpansion = nil
        reading = nil
        focus = nil
        slice = nil
        fileName = nil
    }

    public func presentCurrent() async throws {
        let current = try session.perform(.read)
        try session.bind(self, to: current.revision)
        if session.scope == .ordinary, let source = try? session.localOpening() {
            fileName = source.file.url.lastPathComponent
        } else {
            fileName = nil
        }
        try await present(current, keeping: nil)
    }

    private func present(
        _ current: ReadingSnapshot, keeping previous: ReadingSlice?,
        input: NavigationInput? = nil,
        match: SearchHit? = nil, scroll: Bool = true, returningTo source: ReadingFocus? = nil
    ) async throws {
        cancelOriginalPosition()
        let id = UUID()
        preparation = current.mode == .reader ? id : nil
        if scroll { queuedReaderExpansion = nil }
        defer {
            if preparation == id {
                if current.mode == .reader && slice == nil {
                    // The open or navigation already committed. Cancelling neighbor
                    // preparation must never leave the active page blank.
                    slice = try? session.committedPage(for: current.revision, at: current.page.index)
                }
                preparation = nil
            }
        }
        warningSource = source
        // Only this committed destination uses the jump's order. Later input
        // during neighbor preparation must capture its own focus and order.
        navigationInput = input
        reading = current
        navigationInput = nil
        guard reading != nil else { throw ReadingError.stale }
        if scroll { focus = ReadingFocus(position: current.anchor, match: match) }
        guard current.mode == .reader else {
            slice = nil
            return
        }
        slice = previous
        try await session.progressiveReading(for: current.revision, keeping: previous) { next in
            guard self.preparation == id else { throw ReadingError.stale }
            self.slice = next
        }
    }
}

extension ReadingPresentation {
    private var historyOrigin: PassageHistory.Entry? {
        reading.map { PassageHistory.Entry($0.anchor, match: focus?.match) }
    }

    public func canNavigate(_ direction: HistoryDirection) -> Bool {
        guard let historyOrigin else { return false }
        return history.destination(direction, from: historyOrigin) != nil
    }

    public func navigate(_ direction: HistoryDirection) async throws {
        _ = try session.perform(.inspect)
        guard let opening = session.installedOpening else { throw ReadingError.empty }
        let input = captureNavigationInput()
        let navigation = session.navigation
        try await finishOriginalPosition()
        try Task.checkCancellation()
        try session.requireOpening(opening)
        guard navigation == session.navigation, let current = historyOrigin,
            let version = session.positionVersion
        else { throw ReadingError.stale }
        // Work on a copy until the same opening accepts this exact position.
        var proposed = history
        guard let entry = proposed.traverse(direction, from: current) else {
            throw ReadingError.invalidPosition
        }
        let target = entry.position
        let next = try await session.showPage(
            target.page, at: target, originalSelection: nil,
            ifCurrent: {
                self.session.installedOpening == opening && self.session.positionVersion == version
                    && !self.hasPendingOriginalPosition
            })
        history = proposed
        try await present(next, keeping: retained(for: target.page), input: input, match: entry.match)
    }

    public func go(to page: Int, mode: ReadingMode? = nil) async throws {
        let current = try session.perform(.read)
        if mode == .reader && !current.summary.allowsCopy { throw ReadingError.restricted }
        let input = captureNavigationInput()
        let navigation = session.navigation
        // A cancelled jump must leave the page PDFKit already displayed
        // available to the next mode switch, bookmark or close.
        try await finishOriginalPosition()
        try Task.checkCancellation()
        // A later selection reserves navigation before its page is mapped.
        // A replacement page observation alone can still finish before Go.
        guard session.navigation == navigation else { throw ReadingError.stale }
        var target = try await session.showPage(page)
        if let mode { target = try session.perform(.mode(mode)) }
        history.record(from: historyOrigin, to: .init(target.anchor))
        try await present(target, keeping: retained(for: page), input: input)
    }

    /// A warning opens Original for inspection. Only the immediate switch back
    /// to Reader should restore the passage, including a still-current Find hit.
    public func inspectOriginal(on page: Int, from origin: ReadingFocus) async throws {
        let current = try session.perform(.read)
        guard current.mode == .reader, focus?.id == origin.id, let slice,
            try session.read(slice).sourcePages.contains(where: { $0.index == page && $0.warning != nil })
        else { throw ReadingError.stale }
        let source =
            origin.position == current.anchor ? origin : ReadingFocus(position: current.anchor, match: nil)
        let input = captureNavigationInput()
        try await session.showPage(page)
        try await present(session.perform(.mode(.original)), keeping: nil, input: input, returningTo: source)
    }

    public func setMode(_ mode: ReadingMode) async throws {
        // An Original selection can delay the switch even when it has no
        // Reader range. The switch keeps its own submission focus and order.
        let waitsForOriginal = mode == .reader && (warningSource != nil || hasPendingOriginalPosition)
        let input = waitsForOriginal ? captureNavigationInput() : nil
        if mode == .reader {
            try await finishOriginalPosition()
            if let source = warningSource {
                // A native page change can arrive while extracting the old
                // passage. Let it finish without first committing the return.
                _ = try await session.showPage(
                    source.position.page, at: source.position, originalSelection: nil,
                    keepingCurrentIf: { self.warningSource == nil || self.hasPendingOriginalPosition })
                try await finishOriginalPosition()
            }
        }
        let current = try session.perform(.mode(mode))
        guard current.mode != reading?.mode else { return }
        let origin = warningSource ?? focus
        let selection = origin?.position == current.anchor ? origin?.match : nil
        try await present(current, keeping: nil, input: input, match: selection)
    }

    public func setStyle(_ style: ReaderStyle) throws {
        reading = try session.perform(.style(style))
    }

    private func validate(_ current: ReadingSnapshot, from origin: ReadingFocus) throws {
        try Task.checkCancellation()
        guard origin.id == focus?.id, current.revision == reading?.revision,
            current.mode == reading?.mode, current.anchor == reading?.anchor
        else { throw ReadingError.stale }
    }

    /// AppKit can move before reporting a selection or page change. While
    /// Forget PDF reserves this file, keep the visible position consistent
    /// with the edits we can save, even if the removal later rolls back.
    private func realignDuringRemoval(from origin: ReadingFocus) {
        guard session.isForgettingLocal, origin.id == focus?.id, let reading,
            let current = try? session.perform(.read), current.revision == reading.revision,
            current.anchor == reading.anchor, current.mode == reading.mode
        else { return }
        let match = origin.position == reading.anchor ? origin.match : nil
        focus = ReadingFocus(position: reading.anchor, match: match)
    }

    /// The displayed Reader slice already maps the selected text. Publish
    /// that anchor before an immediate bookmark or close can capture the old one.
    package func selectInReader(_ position: SourcePosition, from origin: ReadingFocus) throws -> ReadingFocus
    {
        let current = try session.perform(.copy)
        try validate(current, from: origin)
        guard current.mode == .reader, let slice else { throw ReadingError.stale }
        defer { realignDuringRemoval(from: origin) }
        return try acceptSelection(session.selectInReader(position, within: slice))
    }

    /// An explicit selection supersedes Find and the warning return even when
    /// its first character hasn't changed. PDFKit already shows the new range.
    package func selectInOriginal(_ position: SourcePosition, from origin: ReadingFocus) throws
        -> ReadingFocus
    {
        let current = try session.perform(.copy)
        try validate(current, from: origin)
        guard current.mode == .original else { throw ReadingError.stale }
        defer { realignDuringRemoval(from: origin) }
        let next = try session.selectInOriginal(position, for: current.revision)
        cancelOriginalPosition()
        return try acceptSelection(next)
    }

    // The window can lock while sampling focus. Recheck the submitting
    // surface before installing a pending selection or page turn.
    private func captureOriginalInput(from origin: ReadingFocus) -> NavigationInput? {
        let input = captureNavigationInput()
        return focus?.id == origin.id ? input : nil
    }

    /// Accept a selection on the current page immediately. Otherwise keep
    /// PDFKit in place until the selected page has an exact Reader mapping.
    package func selectInOriginal(
        _ position: SourcePosition, from origin: ReadingFocus, accepted: @escaping (ReadingFocus) -> Void
    ) throws {
        if position.page == reading?.page.index {
            accepted(try selectInOriginal(position, from: origin))
            return
        }
        try validate(session.perform(.copy), from: origin)
        defer { realignDuringRemoval(from: origin) }
        let ticket = try session.beginOriginalSelection()
        guard let input = captureOriginalInput(from: origin) else { throw ReadingError.stale }
        // Replace the mapping work but keep the last reported page as a
        // fallback in case the selected text is absent from Reader.
        pendingOriginalPosition?.cancel()
        originalSelectionPage = position.page
        navigationInput = input
        pendingOriginalPosition = Task { [weak self] in
            guard let self, !Task.isCancelled else { return nil }
            defer {
                if !Task.isCancelled {
                    clearOriginalPosition()
                    realignDuringRemoval(from: origin)
                }
            }
            do {
                let next = try await session.showPage(position.page, at: position, originalSelection: ticket)
                let selected = try acceptSelection(next)
                guard let version = session.positionVersion else { return nil }
                accepted(selected)
                return ((selected.id, next.anchor, version), nil)
            } catch ReadingError.invalidPosition {
                // Selecting an omitted line alone preserves the warning or Find origin.
                guard let turn = originalPageTurn else {
                    guard let version = session.positionVersion else { return nil }
                    return reading.map { ((origin.id, $0.anchor, version), nil) }
                }
                // A later turn can supersede this fallback while it extracts.
                originalSelectionPage = nil
                return await applyOriginalPage(turn, from: origin)
            } catch {
                return nil
            }
        }
    }

    /// Record the page change before yielding. Returning to Reader must see
    /// the latest center even if the PDF extraction queue hasn't run yet.
    package func observeOriginalPage(
        _ position: SourcePosition, from origin: ReadingFocus, failure: @escaping () -> Void
    ) {
        guard reading?.mode == .original, focus?.id == origin.id,
            let input = captureOriginalInput(from: origin)
        else { return }
        let turn = OriginalPageTurn(position: position, input: input, failure: failure)
        if originalSelectionPage == position.page {
            // Centering the selected page confirms it without losing the exact offset.
            originalPageTurn = turn
            return
        }
        cancelOriginalPosition()
        guard reading?.anchor != position else { return }
        originalPageTurn = turn
        pendingOriginalPosition = Task { [weak self] in
            guard let self, !Task.isCancelled else { return nil }
            defer { if !Task.isCancelled { clearOriginalPosition() } }
            return await applyOriginalPage(turn, from: origin)
        }
    }

    private func applyOriginalPage(_ turn: OriginalPageTurn, from origin: ReadingFocus) async
        -> OriginalMapping?
    {
        navigationInput = turn.input
        do {
            try await applyViewport(turn.position, from: origin)
            guard let version = session.positionVersion else { return nil }
            return ((origin.id, turn.position, version), turn.input)
        } catch is CancellationError {
        } catch ReadingError.stale {
        } catch {
            if focus?.id == origin.id { turn.failure() }
        }
        return nil
    }

    private func cancelOriginalPosition() {
        pendingOriginalPosition?.cancel()
        clearOriginalPosition()
    }

    private func clearOriginalPosition() {
        navigationInput = nil
        originalPageTurn = nil
        originalSelectionPage = nil
        pendingOriginalPosition = nil
    }

    /// Saving follows the latest accepted position. A cancelled observation
    /// or an unmapped selection leaves the prior passage intact.
    package func waitForOriginalPosition() async {
        while let pending = pendingOriginalPosition { _ = await pending.value }
    }

    /// Find follows only the mapping submitted before it. Wait for a change
    /// first so cancellation or replacement can stop Find during extraction.
    func pendingOriginalMapping() -> (@MainActor () async throws -> OriginalPosition)? {
        guard let pending = pendingOriginalPosition else { return nil }
        let priorTurn = originalPageTurn?.input
        let completion = AsyncStream<Void> { continuation in
            withObservationTracking {
                _ = hasPendingOriginalPosition
            } onChange: {
                continuation.finish()
            }
        }
        return {
            var iterator = completion.makeAsyncIterator()
            _ = await iterator.next()
            try Task.checkCancellation()
            guard !pending.isCancelled, let mapped = await pending.value else { throw ReadingError.stale }
            // A center reported after Find may confirm a selection. If the
            // selection failed and that turn moved us instead, it wins.
            guard mapped.turn == nil || mapped.turn === priorTurn else { throw ReadingError.stale }
            return mapped.position
        }
    }

    private func finishOriginalPosition() async throws {
        while let pending = pendingOriginalPosition {
            let origin = focus?.id
            let resolved = await pending.value
            try Task.checkCancellation()
            // A newer page observation replaces the work but keeps the focus.
            if pending.isCancelled, focus?.id == origin { continue }
            guard let resolved, focus?.id == resolved.position.focus else { throw ReadingError.stale }
        }
    }

    private func acceptSelection(_ next: ReadingSnapshot) throws -> ReadingFocus {
        reading = next
        guard reading != nil else { throw ReadingError.stale }
        warningSource = nil
        let selected = ReadingFocus(position: next.anchor, match: nil)
        focus = selected
        return selected
    }

    /// Accepted viewport observations never issue a second scroll. Reject delayed
    /// observations after a deliberate jump, replacement or change of mode.
    public func follow(_ position: SourcePosition, from origin: ReadingFocus) async throws {
        try await finishOriginalPosition()
        if reading?.mode == .reader {
            if let request = try observeReaderViewport(position, from: origin) {
                try await prepareReaderViewport(request, from: origin)
            }
        } else {
            try await applyViewport(position, from: origin)
        }
    }

    /// Commit the visible line before another command can read the old one.
    /// Only crossing a page can require another neighborhood of text. The
    /// request reserves preparation for this surface, never navigation.
    package func observeReaderViewport(_ position: SourcePosition, from origin: ReadingFocus) throws -> UUID?
    {
        let current = try session.perform(.read)
        try validate(current, from: origin)
        guard current.mode == .reader, let slice else { throw ReadingError.stale }
        guard current.anchor != position else { return nil }
        defer { realignDuringRemoval(from: origin) }
        reading = try session.observeReaderViewport(position, within: slice)
        guard reading != nil else { return nil }
        warningSource = nil
        guard current.anchor.page != position.page else { return nil }
        guard needsNeighbors(of: position.page, in: slice.pages, count: current.summary.pageCount) else {
            queuedReaderExpansion = nil
            return nil
        }
        if queuedReaderExpansion == nil { queuedReaderExpansion = UUID() }
        return queuedReaderExpansion
    }

    private func needsNeighbors(of page: Int, in range: Range<Int>, count: Int) -> Bool {
        range.lowerBound > 0 && page <= range.lowerBound + 1
            || range.upperBound < count && page >= range.upperBound - 2
    }

    package func cancelReaderExpansion(_ request: UUID) {
        if queuedReaderExpansion == request { queuedReaderExpansion = nil }
    }

    /// A burst of clip changes may have replaced the first visible line or
    /// moved away from the edge while an earlier expansion was in flight.
    package func prepareReaderViewport(_ request: UUID, from origin: ReadingFocus) async throws {
        guard queuedReaderExpansion == request else { return }
        queuedReaderExpansion = nil
        let current = try session.perform(.read)
        try validate(current, from: origin)
        let page = current.anchor.page
        guard current.mode == .reader, let retained = retained(for: page) else { throw ReadingError.stale }
        if needsNeighbors(of: page, in: retained.pages, count: current.summary.pageCount) {
            try await present(current, keeping: retained, scroll: false)
        }
    }

    private func applyViewport(_ position: SourcePosition, from origin: ReadingFocus) async throws {
        let current = try session.perform(.read)
        try validate(current, from: origin)
        guard position != current.anchor else { return }
        defer { realignDuringRemoval(from: origin) }
        if current.anchor.page == position.page {
            reading = try session.perform(.move(revision: current.revision, to: position))
            warningSource = nil
            return
        }
        let next = try await session.observeViewport(position, within: nil) {
            origin.id == self.focus?.id
        }
        guard origin.id == focus?.id else { throw ReadingError.stale }
        warningSource = nil
        reading = next
    }

    public func visit(
        _ bookmark: PersonalBookmark, in store: LibraryStore, resolution: RevisionResolution = .automatic
    ) async throws -> BookmarkVisit {
        try await visit(bookmark, in: store, resolution: resolution, input: captureNavigationInput())
    }

    func visit(
        _ bookmark: PersonalBookmark, in store: LibraryStore, resolution: RevisionResolution,
        input: NavigationInput
    ) async throws -> BookmarkVisit {
        let result = try await session.visit(bookmark, in: store, resolution: resolution)
        if result == .displayed {
            let next = try session.perform(.read)
            try await present(next, keeping: retained(for: next.anchor.page), input: input)
        }
        return result
    }

    public func visit(_ match: SearchHit) async throws {
        try await visit(match, input: captureNavigationInput(), ifCurrent: { true })
    }

    func visit(_ match: SearchHit, input: NavigationInput, ifCurrent: () -> Bool) async throws {
        let next = try await session.visit(match, ifCurrent: ifCurrent)
        history.record(from: historyOrigin, to: .init(next.anchor, match: match), find: input.findExcursion)
        try await present(next, keeping: retained(for: next.anchor.page), input: input, match: match)
    }

    func inspectFindGap(on page: Int, input: NavigationInput, ifCurrent: () -> Bool) async throws {
        _ = try await session.showPage(page, at: nil, originalSelection: nil, ifCurrent: ifCurrent)
        let next = try session.perform(.mode(.original))
        history.record(from: historyOrigin, to: .init(next.anchor), find: input.findExcursion)
        try await present(next, keeping: nil, input: input)
    }

    public func visit(_ chapter: DocumentChapter) async throws {
        let input = captureNavigationInput()
        let navigation = session.navigation
        try await finishOriginalPosition()
        try Task.checkCancellation()
        guard session.navigation == navigation else { throw ReadingError.stale }
        let next = try await session.visit(chapter)
        history.record(from: historyOrigin, to: .init(next.anchor))
        try await present(next, keeping: retained(for: next.anchor.page), input: input)
    }

    /// A chapter divider or scanned page can take up just one line in Reader.
    /// Prepare beyond a visible trailing edge while retaining space to scroll back.
    public func extendReader(after pages: Range<Int>, from origin: ReadingFocus) async throws {
        let current = try session.perform(.read)
        try Task.checkCancellation()
        guard focus?.id == origin.id, current.mode == .reader,
            let drawn = slice, drawn.pages == pages, drawn.revision == current.revision
        else { throw ReadingError.stale }
        guard !isExpanding else { return }
        let start = max(pages.lowerBound, current.anchor.page - 3)
        let end = min(start + 32, pages.upperBound + 8, current.summary.pageCount)
        guard end > pages.upperBound else { return }
        let next = try await session.slice(pages: start..<end, for: current.revision)
        let latest = try session.perform(.read)
        guard focus?.id == origin.id, !isExpanding, latest.mode == .reader,
            slice?.pages == pages, latest.anchor.page == current.anchor.page
        else { throw ReadingError.stale }
        slice = next
    }

    private func retained(for page: Int) -> ReadingSlice? {
        guard let slice, slice.pages.contains(page) else { return nil }
        return slice
    }
}
