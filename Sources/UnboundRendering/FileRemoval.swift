import Foundation
import Observation
import UnboundCore

@MainActor @Observable
public final class FileRemoval {
    public struct Prompt: Identifiable {
        public let id = UUID()
        public let document: UUID
        public let name: String?
    }
    public private(set) var prompt: Prompt?
    public private(set) var failed = false
    public private(set) var isRemoving = false
    private let session: WindowSession
    private let store: LibraryStore?
    @ObservationIgnored private var grant: SessionPermit?
    @ObservationIgnored private var work: Task<Void, Never>?

    init(session: WindowSession, store: LibraryStore?) {
        self.session = session
        self.store = store
    }

    func request(_ document: UUID, name: String?) -> UUID? {
        guard prompt == nil, !isRemoving, let store, session.scope == store.scope,
            let permit = try? session.permit()
        else { return nil }
        grant = permit
        let question = Prompt(document: document, name: name)
        prompt = question
        return question.id
    }

    public func cancel() {
        guard !isRemoving else { return }
        reset()
    }

    @discardableResult
    public func confirm(_ token: UUID) -> Task<Void, Never>? {
        guard !isRemoving, let document = prompt?.document, prompt?.id == token, let store,
            let grant, (try? session.validate(grant)) != nil
        else { return nil }
        isRemoving = true
        failed = false
        let task = Task { [weak self, session] in
            guard let self, self.prompt?.id == token else { return }
            do {
                try session.validate(grant)
                try await session.forgetLocal(document, in: store)
                if self.prompt?.id == token { self.reset() }
            } catch {
                guard self.prompt?.id == token, (try? session.validate(grant)) != nil else { return }
                self.work = nil
                self.isRemoving = false
                self.failed = true
            }
        }
        work = task
        return task
    }

    func finish() async -> Bool {
        guard let work else { return true }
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
        grant = nil
        work = nil
        prompt = nil
        isRemoving = false
        failed = false
    }
}
