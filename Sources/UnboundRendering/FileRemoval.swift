import Foundation
import Observation
import UnboundCore

@MainActor @Observable
public final class FileRemoval {
    public struct Prompt: Identifiable {
        public let id = UUID()
        public let document: UUID
        public var name: String? { review?.name }
        fileprivate var review: LocalRemoval?
    }
    public enum State { case checking, ready, unavailable, removing, failed, changed, unsaved }
    public private(set) var prompt: Prompt?
    public private(set) var state: State?
    public var failed: Bool { state == .failed || state == .changed || state == .unsaved }
    public var isRemoving: Bool { state == .removing }
    private let session: WindowSession
    private let store: LibraryStore?
    @ObservationIgnored private var work: Task<Void, Never>?

    init(session: WindowSession, store: LibraryStore?) {
        self.session = session
        self.store = store
    }

    func request(_ document: UUID) -> Task<Void, Never>? {
        guard prompt == nil, !isRemoving, let store, session.scope == store.scope,
            let permit = try? session.permit()
        else { return nil }
        let question = Prompt(document: document)
        prompt = question
        state = .checking
        let task = Task { [weak self, session] in
            do {
                try session.validate(permit)
                let review = try await session.reviewLocalRemoval(document, in: store)
                guard let self, self.prompt?.id == question.id else { return }
                self.prompt?.review = review
                self.state = .ready
            } catch {
                guard let self, self.prompt?.id == question.id,
                    (try? session.validate(permit)) != nil
                else { return }
                self.state = .unavailable
            }
            self?.work = nil
        }
        work = task
        return task
    }

    public func cancel() {
        guard !isRemoving else { return }
        clear()
    }

    @discardableResult
    public func confirm(_ token: UUID) -> Task<Void, Never>? {
        guard state == .ready || state == .failed, prompt?.id == token, let review = prompt?.review,
            let grant = try? session.permit()
        else { return nil }
        state = .removing
        let task = Task { [weak self, session] in
            guard let self, self.prompt?.id == token else { return }
            do {
                try await session.confirmRemoval(review)
                if self.prompt?.id == token { self.reset() }
            } catch {
                guard self.prompt?.id == token, (try? session.validate(grant)) != nil else { return }
                self.work = nil
                switch error {
                case is PendingLocalEdits: self.state = .unsaved
                case ReadingError.stale, StorageFailure.notFound: self.state = .changed
                default: self.state = .failed
                }
            }
        }
        work = task
        return task
    }

    func finish() async -> Bool {
        guard isRemoving, let work else { return true }
        await work.value
        return !failed
    }

    func forgot(_ document: UUID) {
        if prompt?.document == document { reset() }
    }

    func clear() {
        work?.cancel()
        reset()
    }

    private func reset() {
        work = nil
        prompt = nil
        state = nil
    }
}
