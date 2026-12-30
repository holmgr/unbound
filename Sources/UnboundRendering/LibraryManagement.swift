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
    private struct Panel {
        let id = UUID()
        let document: UUID
        let grant: SessionPermit
    }

    // Hide the entire panel as soon as its original grant expires. Keep
    // tracking work independently so a hidden removal can still be drained.
    private var panel: Panel?
    private var question: LinkRemoval?
    private var failure: Problem?
    private var reviewing = false
    private var removing = false
    public var id: UUID? {
        guard let panel, (try? panel.grant.check()) != nil else { return nil }
        return panel.id
    }
    public var prompt: LinkRemoval? { id == nil ? nil : question }
    public var problem: Problem? { id == nil ? nil : failure }
    public var isReviewing: Bool { reviewing && id != nil }
    public var isRemoving: Bool { removing && id != nil }
    var hasPendingWrites: Bool { removing }
    public var entry: RememberedLink? {
        guard id != nil, let document = panel?.document else { return nil }
        return library.linkedItems.first { $0.id == document }
    }

    private let library: WindowLibrary
    @ObservationIgnored private var work: Task<Void, Never>?

    init(library: WindowLibrary) { self.library = library }

    func begin(_ entry: RememberedLink) -> UUID? {
        guard panel == nil, library.contains(entry), let grant = try? library.session.permit() else {
            return nil
        }
        let selection = Panel(document: entry.id, grant: grant)
        panel = selection
        return selection.id
    }

    @discardableResult
    public func back(_ token: UUID) -> Bool {
        guard id == token, !removing, question == nil else { return false }
        clear()
        return true
    }

    @discardableResult
    public func cancel(_ token: UUID) -> Bool {
        guard prompt?.id == token, !removing else { return false }
        question = nil
        return true
    }

    @discardableResult
    public func review(_ action: LinkRemoval.Action, from token: UUID) -> Task<Void, Never>? {
        let session = library.session
        guard id == token, !removing, !reviewing, question == nil,
            failure != .cleanupPending, let entry, action == .link || entry.hasDownloads,
            let store = library.store, let grant = try? session.permit()
        else { return nil }
        failure = nil
        reviewing = true
        let task = Task { [weak self] in
            do {
                let question = try await session.reviewRemoval(action, of: entry, in: store)
                guard !Task.isCancelled, let self, self.id == token else { return }
                self.question = question
            } catch {
                guard !Task.isCancelled, let self, self.panel?.id == token,
                    (try? session.validate(grant)) != nil
                else { return }
                self.report(error)
            }
            self?.work = nil
            self?.reviewing = false
        }
        work = task
        return task
    }

    @discardableResult
    public func confirm(_ token: UUID) -> Task<Void, Never>? {
        let session = library.session
        guard !removing, let prompt, prompt.id == token, let grant = try? session.permit() else {
            return nil
        }
        removing = true
        let task = Task { [weak self] in
            do {
                try await session.confirmRemoval(prompt)
                guard let self, self.question?.id == token else { return }
                await self.library.reloadLinks()?.value
                guard self.question?.id == token else { return }
                self.reset()
            } catch {
                guard let self, self.question?.id == token, (try? session.validate(grant)) != nil else {
                    return
                }
                self.work = nil
                self.removing = false
                self.question = nil
                self.report(error)
            }
        }
        work = task
        return task
    }

    private func report(_ error: Error) {
        switch error {
        case LinkRemovalFailure.inUse: failure = .inUse
        case StorageFailure.conflict: failure = .busy
        case LinkRemovalFailure.cleanupPending: failure = .cleanupPending
        case ReadingError.stale, LinkRemovalFailure.noDownload, StorageFailure.notFound:
            failure = .changed
            library.reloadLinks()
        default: failure = .unavailable
        }
    }

    func changed(_ link: UUID, removed: LinkRemoval.Action?) {
        guard panel?.document == link, !removing else { return }
        if removed == .link {
            clear()
        } else if question != nil || reviewing {
            work?.cancel()
            work = nil
            question = nil
            reviewing = false
            failure = .changed
        }
    }

    func finish() async {
        if removing { await work?.value }
    }

    func clear() {
        work?.cancel()
        reset()
    }

    private func reset() {
        work = nil
        panel = nil
        question = nil
        failure = nil
        reviewing = false
        removing = false
    }
}
