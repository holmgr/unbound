import Foundation
import Observation
import UnboundCore

@MainActor @Observable
public final class FileRemoval {
    public struct Prompt: Identifiable {
        public let id = UUID()
        public let document: UUID
        public var name: String? { review?.name }
        fileprivate let grant: SessionPermit
        fileprivate var review: LocalRemoval?
    }
    public enum State { case checking, ready, unavailable, removing, failed, changed, unsaved }
    private var question: Prompt?
    private var phase: State?
    public var prompt: Prompt? {
        guard let question, (try? question.grant.check()) != nil else { return nil }
        return question
    }
    public var state: State? { prompt == nil ? nil : phase }
    public var failed: Bool { didFail && prompt != nil }
    public var isRemoving: Bool { hasPendingWrites && prompt != nil }

    // The queued command must still validate its grant and finish when the review is hidden.
    var hasPendingWrites: Bool { phase == .removing }
    private var didFail: Bool { phase == .failed || phase == .changed || phase == .unsaved }
    private let session: WindowSession
    private let store: LibraryStore?
    @ObservationIgnored private var work: Task<Void, Never>?

    init(session: WindowSession, store: LibraryStore?) {
        self.session = session
        self.store = store
    }

    func request(_ document: UUID) -> Task<Void, Never>? {
        guard question == nil, let store, session.scope == store.scope,
            let permit = try? session.permit()
        else { return nil }
        let question = Prompt(document: document, grant: permit)
        self.question = question
        phase = .checking
        let task = Task { [weak self, session] in
            do {
                try session.validate(permit)
                let review = try await session.reviewLocalRemoval(document, in: store)
                guard let self, self.prompt?.id == question.id else { return }
                self.question?.review = review
                self.phase = .ready
            } catch {
                guard let self, self.question?.id == question.id,
                    (try? session.validate(permit)) != nil
                else { return }
                self.phase = .unavailable
            }
            self?.work = nil
        }
        work = task
        return task
    }

    /// A retained control can outlive its question, even for the same PDF.
    public func cancel(_ token: UUID) {
        guard prompt?.id == token else { return }
        cancel()
    }

    public func cancel() {
        guard !hasPendingWrites else { return }
        clear()
    }

    @discardableResult
    public func confirm(_ token: UUID) -> Task<Void, Never>? {
        guard phase == .ready || phase == .failed, let prompt, prompt.id == token, let review = prompt.review
        else { return nil }
        phase = .removing
        let task = Task { [weak self, session, grant = prompt.grant] in
            guard let self, self.question?.id == token else { return }
            do {
                try await session.confirmRemoval(review)
                if self.question?.id == token { self.reset() }
            } catch {
                guard self.question?.id == token, (try? session.validate(grant)) != nil else { return }
                self.work = nil
                switch error {
                case is PendingLocalEdits: self.phase = .unsaved
                case ReadingError.stale, StorageFailure.notFound: self.phase = .changed
                default: self.phase = .failed
                }
            }
        }
        work = task
        return task
    }

    func finish() async -> Bool {
        guard hasPendingWrites, let work else { return true }
        await work.value
        return !didFail
    }

    func forgot(_ document: UUID) {
        if question?.document == document { reset() }
    }

    func clear() {
        work?.cancel()
        reset()
    }

    private func reset() {
        work = nil
        question = nil
        phase = nil
    }
}
