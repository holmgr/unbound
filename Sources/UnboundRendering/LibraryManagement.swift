import Foundation
import Observation
import UnboundCore

/// Selections and destructive confirmations belong to one presentation
/// of the library, even when the same link is inspected twice.
@MainActor @Observable
public final class LibraryManagement {
    public enum Problem: Equatable {
        case inUse, busy, changed, unavailable, cleanupPending
    }
    public private(set) var id: UUID?
    public private(set) var prompt: LinkRemoval?
    public private(set) var problem: Problem?
    public private(set) var isReviewing = false
    public private(set) var isRemoving = false
    public var entry: RememberedLink? {
        guard let document else { return nil }
        return library.linkedItems.first { $0.id == document }
    }

    private let library: WindowLibrary
    private var document: UUID?
    @ObservationIgnored private var work: Task<Void, Never>?

    init(library: WindowLibrary) { self.library = library }

    func begin(_ entry: RememberedLink) -> UUID? {
        guard id == nil, library.contains(entry), (try? library.session.permit()) != nil else { return nil }
        let selection = UUID()
        id = selection
        document = entry.id
        return selection
    }

    @discardableResult
    public func back(_ token: UUID) -> Bool {
        guard id == token, !isRemoving, prompt == nil else { return false }
        clear()
        return true
    }

    @discardableResult
    public func cancel(_ token: UUID) -> Bool {
        guard prompt?.id == token, !isRemoving else { return false }
        prompt = nil
        return true
    }

    @discardableResult
    public func review(_ action: LinkRemoval.Action, from token: UUID) -> Task<Void, Never>? {
        let session = library.session
        guard id == token, !isRemoving, !isReviewing, prompt == nil,
            problem != .cleanupPending, let entry, action == .link || entry.hasDownloads,
            let store = library.store, let grant = try? session.permit()
        else { return nil }
        problem = nil
        isReviewing = true
        let task = Task { [weak self] in
            do {
                let question = try await session.reviewRemoval(action, of: entry, in: store)
                guard !Task.isCancelled, let self, self.id == token else { return }
                self.prompt = question
            } catch {
                guard !Task.isCancelled, let self, self.id == token,
                    (try? session.validate(grant)) != nil
                else { return }
                self.report(error)
            }
            self?.work = nil
            self?.isReviewing = false
        }
        work = task
        return task
    }

    @discardableResult
    public func confirm(_ token: UUID) -> Task<Void, Never>? {
        let session = library.session
        guard !isRemoving, let prompt, prompt.id == token, let grant = try? session.permit() else {
            return nil
        }
        isRemoving = true
        let task = Task { [weak self] in
            do {
                try await session.confirmRemoval(prompt)
                guard let self, self.prompt?.id == token else { return }
                await self.library.reloadLinks()?.value
                guard self.prompt?.id == token else { return }
                self.reset()
            } catch {
                guard let self, self.prompt?.id == token, (try? session.validate(grant)) != nil else {
                    return
                }
                self.work = nil
                self.isRemoving = false
                self.prompt = nil
                self.report(error)
            }
        }
        work = task
        return task
    }

    private func report(_ error: Error) {
        switch error {
        case LinkRemovalFailure.inUse: problem = .inUse
        case StorageFailure.conflict: problem = .busy
        case LinkRemovalFailure.cleanupPending: problem = .cleanupPending
        case ReadingError.stale, LinkRemovalFailure.noDownload, StorageFailure.notFound:
            problem = .changed
            library.reloadLinks()
        default: problem = .unavailable
        }
    }

    func changed(_ link: UUID, removed: LinkRemoval.Action?) {
        guard document == link, !isRemoving else { return }
        if removed == .link {
            clear()
        } else if prompt != nil || isReviewing {
            work?.cancel()
            work = nil
            prompt = nil
            isReviewing = false
            problem = .changed
        }
    }

    func finish() async {
        if isRemoving { await work?.value }
    }

    func clear() {
        work?.cancel()
        reset()
    }

    private func reset() {
        work = nil
        id = nil
        document = nil
        prompt = nil
        problem = nil
        isReviewing = false
        isRemoving = false
    }
}
