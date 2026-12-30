import Foundation
import Observation
import UnboundCore

@MainActor @Observable
public final class LocalReview: ReadingSurface {
    public enum Notice: Equatable {
        case none, available, later, moved, removed, unavailable
        case choose(PassageMatch)
    }
    private var quiet = false
    private var status = Notice.none {
        didSet { if oldValue != status { quiet = false } }
    }

    // A pending turn has a visible page but no confirmed passage yet.
    private enum ReviewPosition: Equatable {
        case settled(SourcePosition)
        case turningTo(Int)
    }
    private var review:
        (display: ReadingPresentation, position: ReviewPosition, focus: ReviewFocus, match: PassageMatch?)?
    private var atReviewedPassage: Bool {
        // Original may already show a different page before the anchor changes.
        guard let review, case .settled(let anchor) = review.position,
            !review.display.hasPendingOriginalPosition
        else { return false }
        return review.display.reading?.anchor == anchor && review.display.reviewFocus == review.focus
    }

    public var notice: Notice {
        guard replacement?.isCurrent != false else { return .none }
        let match = atReviewedPassage ? review?.match : nil
        let value = match.map(Notice.choose) ?? status
        return session.canPresentMetadata ? value : .none
    }
    public var showsNotice: Bool {
        let value = notice
        return value != .none && value != .later && !quiet
    }
    public var hasOffer: Bool { offer != nil }
    public func dismissNotice() { quiet = true }
    public func showNotice() { quiet = false }

    // A turn can temporarily hide the question without replacing the offer.
    // Keep the action identity independent of file and passage data.
    fileprivate enum Decision: Hashable {
        case available(UUID)
        case deferred(UUID)
        case question(UUID)
    }
    private var presentation = UUID()
    fileprivate var decision: Decision? {
        guard hasOffer else { return nil }
        switch notice {
        case .available where !quiet: return .available(presentation)
        case .later: return .deferred(presentation)
        case .choose where !quiet: return .question(presentation)
        default: return nil
        }
    }

    public var isChecking: Bool { checking && session.canPresentMetadata }
    public var isMonitoring: Bool { monitor?.isActive == true && session.canPresentMetadata }
    var offer: LocalReplacement? {
        guard let replacement, replacement.isCurrent, session.canPresentMetadata else { return nil }
        return replacement
    }

    // A notification can arrive after a fresh Check. Clear only the retired
    // offer, and leave a deferred or dismissed notice quiet.
    func withdrawChangedAccess(for document: UUID) -> Bool {
        guard let replacement, replacement.document == document, !replacement.isCurrent else { return false }
        let visible = !quiet && (status == .available || (atReviewedPassage && review?.match != nil))
        self.replacement = nil
        status = .none
        return visible
    }

    // The alarm may still be pending. Coordinate checks using the actual work.
    private var checking = false
    private var monitor: LocalMonitor?
    private var replacement: LocalReplacement? {
        didSet {
            presentation = UUID()
            review = nil
        }
    }
    private let files: LocalFiles
    private let session: WindowSession
    @ObservationIgnored private var current = UUID()
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var debounce: Task<Void, Never>?

    init(session: WindowSession, files: LocalFiles) {
        self.session = session
        self.files = files
    }

    func attach() async {
        clearReading()
        // A failed binding has no lock callback to clear a warning on the next unlock.
        guard let reading = try? session.perform(.read), reading.origin == .local,
            (try? session.bind(self, to: reading.revision)) != nil
        else { return }
        let id = current
        do {
            let token = try await session.monitorLocal(using: files) { [weak self] in self?.receive($0) }
            guard current == id else {
                token.clearReading()
                return
            }
            monitor = token
        } catch {
            if current == id && !Task.isCancelled { status = .unavailable }
        }
    }

    private func receive(_ event: LocalFileEvent) {
        debounce?.cancel()
        switch event {
        case .moved:
            stopCheck()
            replacement = nil
            status = .moved
        case .changed, .removed:
            guard status != .moved else { return }
            // A coordinated replacement can first signal deletion. Confirm a
            // missing file only by reading again after the writer finishes.
            let prior = work
            debounce = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                await prior?.value
                guard !Task.isCancelled else { return }
                self?.check()
            }
        }
    }

    @discardableResult
    public func check() -> Task<Void, Never>? {
        guard monitor?.isActive == true, status != .moved, let grant = try? session.permit() else {
            return nil
        }
        stopCheck()
        let id = current
        checking = true
        let check = Task { [weak self] in
            guard let self, self.current == id else { return }
            defer {
                if self.current == id {
                    self.work = nil
                    self.checking = false
                }
            }
            do {
                let latest = try await self.session.replacement(using: self.files)
                guard self.current == id, (try? self.session.validate(grant)) != nil else { return }
                if let latest, let previous = self.replacement, latest.matches(previous) { return }
                self.replacement = latest
                self.status = latest == nil ? .none : .available
            } catch {
                guard self.current == id, (try? self.session.validate(grant)) != nil, !Task.isCancelled else {
                    return
                }
                self.replacement = nil
                self.status = (error as? LocalFailure) == .missing ? .removed : .unavailable
            }
        }
        work = check
        return check
    }

    @discardableResult
    public func checkOnReturn() -> Task<Bool, Never>? {
        guard let monitor, monitor.isActive, status != .moved, !checking else { return nil }
        let id = current
        return Task { [weak self] in
            guard await monitor.hasChanged(), let self, self.current == id,
                let review = self.check()
            else { return false }
            await review.value
            return monitor.isActive
        }
    }

    public func later() {
        guard offer != nil else { return }
        presentation = UUID()
        review = nil
        status = .later
    }

    func request(_ resolution: RevisionResolution, in display: ReadingPresentation) -> ReaderRequest? {
        guard let offer, let anchor = display.reading?.anchor, let focus = display.reviewFocus else {
            return nil
        }
        switch (resolution, notice) {
        case (.automatic, _), (.beginning, .choose): break
        case (.beginning, .available) where review == nil: break
        case (.match(let point), .choose(.ambiguous(let points))) where points.contains(point): break
        case (.match(let point), .choose(.missing(let section))) where section == point: break
        default: return nil
        }
        if display.hasPendingOriginalPosition {
            guard case .automatic = resolution, let page = display.visiblePage else { return nil }
            review = (display, .turningTo(page), focus, nil)
        } else if !atReviewedPassage {
            review = (display, .settled(anchor), focus, nil)
        }
        presentation = UUID()
        return .replacement(offer, resolution)
    }

    // View Update is available as soon as PDFKit turns the page. Capture
    // its actual anchor before saving progress or mapping the replacement.
    func finishPageTurn(for change: LocalReplacement) async throws {
        guard let review, case .turningTo(let page) = review.position else { return }
        await review.display.waitForOriginalPosition()
        try Task.checkCancellation()
        guard offer?.matches(change) == true, self.review?.position == review.position,
            let latest = review.display.reviewFocus, latest.id == review.focus.id,
            let anchor = review.display.reading?.anchor,
            anchor.page == page
        else { throw ReadingError.stale }
        self.review?.position = .settled(anchor)
        self.review?.focus = latest
    }

    func isCurrent(_ change: LocalReplacement) -> Bool {
        atReviewedPassage && offer?.matches(change) == true
    }

    func choose(_ match: PassageMatch, for change: LocalReplacement) {
        guard isCurrent(change) else { return }
        presentation = UUID()
        review?.match = match
        quiet = false
    }

    private func stopCheck() {
        current = UUID()
        checking = false
        work?.cancel()
        work = nil
        debounce?.cancel()
        debounce = nil
    }

    public func clearReading() {
        stopCheck()
        monitor?.clearReading()
        monitor = nil
        replacement = nil
        status = .none
    }
}

extension ReaderWindow {
    public var localUpdateActions: LocalUpdateActions {
        let decision = isOpening || problem != nil ? nil : changes.decision
        let grant = decision == nil ? nil : session.presentationPermit
        return LocalUpdateActions(owner: self, decision: decision, grant: grant)
    }

    @MainActor public struct LocalUpdateActions {
        fileprivate weak var owner: ReaderWindow?
        fileprivate let decision: LocalReview.Decision?
        fileprivate let grant: SessionPermit?

        /// A retained accessibility button must not inherit the next action.
        public var decisionID: some Hashable { grant == nil ? nil : decision }

        private var current: ReaderWindow? {
            guard let owner, let decision, let grant, owner.libraryID == nil, owner.linkDraft == nil,
                owner.bookmarks.id == nil, owner.versions.previousID == nil, owner.savedChange == nil
            else { return nil }
            let actions = owner.localUpdateActions
            guard actions.decision == decision, actions.grant === grant else { return nil }
            return owner
        }

        public func later() {
            guard let current, current.changes.showsNotice else { return }
            current.changes.later()
        }

        // Direct commands can start at the beginning without a question.
        // A displayed button can submit only what this presentation offered.
        @discardableResult
        public func accept(_ resolution: RevisionResolution = .automatic) -> Task<Void, Never>? {
            guard let current else { return nil }
            switch (current.changes.notice, resolution) {
            case (.available, .automatic), (.later, .automatic), (.choose(.exact), .automatic),
                (.choose, .beginning), (.choose, .match):
                return current.acceptChange(resolution)
            default: return nil
            }
        }
    }
}
