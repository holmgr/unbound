import Foundation
import Observation
import UnboundCore

@MainActor @Observable
public final class LinkReview: ReadingSurface {
    public enum Problem: Equatable { case superseded, unavailable }

    private var reportedProblem: Problem?
    public private(set) var problem: Problem? {
        get {
            guard let reportedProblem, session.canPresentMetadata else { return nil }
            return reportedProblem
        }
        set { reportedProblem = newValue }
    }
    public var isDeferring: Bool { deferral != nil && session.canPresentMetadata }
    private var deferral: UUID?
    private var unsaved: RevisionChoice?
    // A hidden Later operation still has to finish or be cancelled on lock.
    var hasPendingWrites: Bool { deferral != nil || unsaved != nil }
    @ObservationIgnored private var saving: Task<Void, Never>?
    public var update: RevisionChoice? { link.choices.first { $0.action == .viewUpdate } }

    private var review: (id: UUID, focus: ReviewFocus, anchor: SourcePosition, target: UUID?)?

    // PDFKit can show another page before extraction publishes its anchor.
    // A cancelled turn leaves the old question valid at the same focus.
    func isAt(_ position: SourcePosition, focus: ReviewFocus) -> Bool {
        !display.hasPendingOriginalPosition && display.reviewFocus == focus
            && display.reading?.anchor == position
    }

    public var previousID: UUID? {
        guard let review, isAt(review.anchor, focus: review.focus) else { return nil }
        return review.id
    }

    /// Keep a position question attached to one previous version, even if a
    /// background inspection changes the order or removes the chosen copy.
    public var previous: [RevisionChoice] {
        let target = previousID == nil ? nil : review?.target
        return link.choices.filter { $0.action == .rollback && (target == nil || target == $0.id) }
    }

    public var previousMatch: PassageMatch? {
        guard previousID != nil, let target = review?.target,
            previous.contains(where: { $0.id == target }), decision?.target == target
        else { return nil }
        return decision?.match
    }

    var canBeginPrevious: Bool {
        guard !display.hasPendingOriginalPosition, previousID == nil, !hasPendingWrites,
            let choice = previous.first
        else { return false }
        return isCurrent(choice)
    }

    func beginPrevious() -> UUID? {
        guard canBeginPrevious, let focus = display.reviewFocus, let page = display.reading,
            (try? session.bind(self, to: page.revision)) != nil
        else { return nil }
        decision = nil
        let token = UUID()
        review = (token, focus, page.anchor, nil)
        return token
    }

    public func dismissPrevious(_ token: UUID) {
        guard previousID == token else { return }
        review = nil
        decision = nil
    }

    public func canReturn(to choice: RevisionChoice) -> Bool {
        guard previousID != nil, isCurrent(choice), !hasPendingWrites,
            previous.contains(where: { $0.inspection == choice.inspection })
        else { return false }
        // A request to the latest publisher cannot validate a prior copy.
        switch choice.reuse {
        case .offline, .offlineUntil: return true
        case .connectionRequired, .onlineOnly: return false
        }
    }

    func returnRequest(_ choice: RevisionChoice, token: UUID, resolution: RevisionResolution)
        -> ReaderRequest?
    {
        guard previousID == token, let review, canReturn(to: choice) else { return nil }
        switch (resolution, previousMatch) {
        case (.automatic, nil), (.beginning, .some): break
        case (.previousPosition, _) where choice.hasPreviousPosition: break
        case (.match(let point), .ambiguous(let points)) where points.contains(point): break
        case (.match(let point), .missing(let section)) where section == point: break
        default: return nil
        }
        dismissPrevious(token)
        return .revision(choice, resolution, review.anchor, review.focus)
    }

    private var decision: (target: UUID, focus: ReviewFocus, position: SourcePosition, match: PassageMatch)?

    /// Validation may renew the inspection of the same revision. Navigation
    /// invalidates the question, even if the user later returns to that page.
    public var match: PassageMatch? {
        guard let decision, decision.target == update?.id, isAt(decision.position, focus: decision.focus)
        else { return nil }
        return decision.match
    }

    // A cached inspection can present several questions, even on one visit.
    // A pending Original turn can hide a question without retiring the visit.
    fileprivate struct Presentation: Hashable {
        let inspection: UUID
        let id: UUID
        let answering: Bool
    }

    private var presentationID = UUID()
    fileprivate func presentation(for choice: RevisionChoice) -> Presentation {
        Presentation(inspection: choice.inspection, id: presentationID, answering: match != nil)
    }

    func request(_ choice: RevisionChoice, resolution: RevisionResolution) -> ReaderRequest? {
        guard previousID == nil, choice.action == .viewUpdate, isCurrent(choice), !hasPendingWrites,
            let position = display.reading?.anchor, let focus = display.reviewFocus,
            let revision = display.reading?.revision, (try? session.bind(self, to: revision)) != nil
        else { return nil }
        switch (resolution, match) {
        case (.automatic, _), (.beginning, .some): break
        case (.match(let point), .ambiguous(let points)) where points.contains(point): break
        case (.match(let point), .missing(let section)) where section == point: break
        default: return nil
        }
        // Cancellation can bring the same choices back before the next redraw.
        presentationID = UUID()
        problem = nil
        return .revision(choice, resolution, position, focus)
    }

    // View Update is already available on the visible page while Original
    // is mapping it. Only a fresh request can wait for that new anchor.
    func pendingUpdate(for request: ReaderRequest?) -> (choice: RevisionChoice, page: Int, focus: UUID)? {
        guard case .revision(let choice, .automatic, _, let focus) = request, choice.action == .viewUpdate,
            display.hasPendingOriginalPosition, let page = display.visiblePage
        else { return nil }
        return (choice, page, focus.id)
    }

    func choose(
        _ match: PassageMatch, for choice: RevisionChoice, position: SourcePosition, focus: ReviewFocus
    ) {
        presentationID = UUID()
        decision = (choice.id, focus, position, match)
        if choice.action == .rollback { review = (UUID(), focus, position, choice.id) }
    }

    func superseded() {
        guard let revision = display.reading?.revision, (try? session.bind(self, to: revision)) != nil else {
            return
        }
        decision = nil
        problem = .superseded
    }

    private let link: WindowLink
    private let display: ReadingPresentation
    private let store: LibraryStore?
    private var session: WindowSession { display.session }

    init(link: WindowLink, display: ReadingPresentation, store: LibraryStore?) {
        self.link = link
        self.display = display
        self.store = store
    }

    func isCurrent(_ choice: RevisionChoice) -> Bool {
        // Previous Versions also asks during presentation. Leave revocation to commands.
        guard deferral == nil, !link.isChecking, !link.isSavingSetting, link.status == .ready,
            session.canPresentMetadata
        else { return false }
        return link.choices.contains { $0.inspection == choice.inspection }
    }

    @discardableResult public func later(_ choice: RevisionChoice) -> Task<Void, Never>? {
        guard previousID == nil, choice.action == .viewUpdate, !choice.isDeferred, isCurrent(choice) else {
            return nil
        }
        return saveDeferral(choice)
    }

    public func keepReading(_ choice: RevisionChoice) {
        guard isCurrent(choice), choice.id == update?.id, choice.isDeferred else { return }
        decision = nil
        problem = nil
    }

    private func saveDeferral(_ choice: RevisionChoice) -> Task<Void, Never>? {
        guard deferral == nil, let store,
            let grant = try? session.permit(), let revision = display.reading?.revision,
            (try? session.bind(self, to: revision)) != nil
        else { return nil }
        let id = UUID()
        decision = nil
        deferral = id
        problem = nil
        let work = Task { [weak self, session] in
            var failure: Problem?
            do {
                try Task.checkCancellation()
                try await session.later(choice, in: store)
            } catch {
                failure = (error as? ReadingError) == .stale ? .superseded : .unavailable
            }
            guard let self, self.deferral == id, (try? session.validate(grant)) != nil else { return }
            await self.link.inspect()?.value
            guard self.deferral == id, (try? session.validate(grant)) != nil else { return }
            self.unsaved = failure == .unavailable ? choice : nil
            self.problem = failure
            self.deferral = nil
            self.saving = nil
        }
        saving = work
        return work
    }

    func finish() async -> Bool {
        await saving?.value
        return !hasPendingWrites
    }

    func retry() {
        if let unsaved { _ = saveDeferral(unsaved) }
    }

    public func clearReading() {
        review = nil
        deferral = nil
        decision = nil
        unsaved = nil
        saving?.cancel()
        saving = nil
        problem = nil
    }
}

extension ReaderWindow {
    public func linkUpdateActions(for choice: RevisionChoice) -> LinkUpdateActions {
        let grant = isOpening || problem != nil ? nil : session.presentationPermit
        return LinkUpdateActions(
            owner: self, choice: choice, grant: grant, presentation: versions.presentation(for: choice))
    }

    @MainActor public struct LinkUpdateActions {
        fileprivate weak var owner: ReaderWindow?
        fileprivate let choice: RevisionChoice
        fileprivate let grant: SessionPermit?
        fileprivate let presentation: LinkReview.Presentation

        public var decisionID: some Hashable { grant == nil ? nil : presentation }

        private var current: ReaderWindow? {
            guard let owner, let grant, owner.libraryID == nil, owner.linkDraft == nil,
                owner.bookmarks.id == nil, owner.versions.previousID == nil, owner.savedChange == nil,
                !owner.isRemembering, !owner.needsLinkRetry, let update = owner.versions.update
            else { return nil }
            let actions = owner.linkUpdateActions(for: update)
            guard actions.grant === grant, actions.presentation == presentation else { return nil }
            return owner
        }

        public func later() { current?.versions.later(choice) }
        public func keepReading() { current?.versions.keepReading(choice) }

        // View Update is a direct command to review the current passage again.
        // A displayed button may submit only the answer it offered.
        @discardableResult
        public func accept(_ resolution: RevisionResolution = .automatic) -> Task<Void, Never>? {
            guard let current else { return nil }
            switch (current.versions.match, resolution) {
            case (nil, .automatic), (.exact, .automatic), (.some, .beginning), (.some, .match):
                return current.acceptUpdate(choice, resolution: resolution)
            default: return nil
            }
        }
    }
}
