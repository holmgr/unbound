import Foundation
import Observation
import UnboundCore

@MainActor @Observable
public final class LinkReview: ReadingSurface {
    public enum Problem: Equatable { case superseded, unavailable }

    public private(set) var problem: Problem?
    public var isDeferring: Bool { deferral != nil }
    private var deferral: UUID?
    private var unsaved: RevisionChoice?
    var hasPendingWrites: Bool { isDeferring || unsaved != nil }
    @ObservationIgnored private var saving: Task<Void, Never>?
    public var update: RevisionChoice? { link.choices.first { $0.action == .viewUpdate } }

    private var decision: (target: UUID, focus: UUID, position: SourcePosition, match: PassageMatch)?

    /// Validation may renew the inspection of the same revision. Navigation
    /// invalidates the question, even if the user later returns to that page.
    public var match: PassageMatch? {
        guard let decision, decision.target == update?.id,
            decision.position == display.reading?.anchor, decision.focus == display.focus?.id
        else { return nil }
        return decision.match
    }

    func request(_ choice: RevisionChoice, resolution: RevisionResolution) -> ReaderRequest? {
        guard choice.action == .viewUpdate, isCurrent(choice), !hasPendingWrites,
            let position = display.reading?.anchor, let focus = display.focus?.id,
            let revision = display.reading?.revision, (try? session.bind(self, to: revision)) != nil
        else { return nil }
        switch (resolution, match) {
        case (.automatic, _), (.beginning, .some): break
        case (.match(let point), .ambiguous(let points)) where points.contains(point): break
        case (.match(let point), .missing(let section)) where section == point: break
        default: return nil
        }
        problem = nil
        return .revision(choice, resolution, position, focus)
    }

    func choose(_ match: PassageMatch, for choice: RevisionChoice, position: SourcePosition, focus: UUID) {
        decision = (choice.id, focus, position, match)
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
        guard !isDeferring, !link.isChecking, !link.isSavingSetting, link.status == .ready,
            (try? session.permit()) != nil
        else { return false }
        return link.choices.contains { $0.inspection == choice.inspection }
    }

    @discardableResult public func later(_ choice: RevisionChoice) -> Task<Void, Never>? {
        guard choice.action == .viewUpdate, !choice.isDeferred, isCurrent(choice) else { return nil }
        return saveDeferral(choice)
    }

    public func keepReading(_ choice: RevisionChoice) {
        guard isCurrent(choice), choice.id == update?.id, choice.isDeferred else { return }
        decision = nil
        problem = nil
    }

    private func saveDeferral(_ choice: RevisionChoice) -> Task<Void, Never>? {
        guard !isDeferring, let store,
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
        deferral = nil
        decision = nil
        unsaved = nil
        saving?.cancel()
        saving = nil
        problem = nil
    }
}
