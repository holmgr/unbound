import Foundation
import Observation
import UnboundCore

@MainActor @Observable
public final class LibraryStorage {
    public enum Problem: Equatable { case insufficient, changed, unavailable, cleanupPending }

    public struct Prompt: Identifiable {
        public let id = UUID()
        public let limit: DownloadLimit
        fileprivate let usage: DownloadUsage
        public var willReclaim: Bool { (usage.bytes ?? 0) > limit.bytes }
    }

    private let library: WindowLibrary
    private var visible = false
    public private(set) var id: UUID?
    public private(set) var usage: DownloadUsage?
    public private(set) var problem: Problem?
    public private(set) var prompt: Prompt?
    public private(set) var isChecking = false
    public private(set) var isSaving = false

    @ObservationIgnored private var current = UUID()
    @ObservationIgnored private var work: Task<Void, Never>?

    init(library: WindowLibrary) { self.library = library }

    func open() -> UUID? {
        guard id == nil, visible, (try? library.session.permit()) != nil else { return nil }
        let ticket = UUID()
        id = ticket
        return ticket
    }

    func appear() {
        visible = true
        refresh()
    }

    @discardableResult
    private func refresh() -> Task<Void, Never>? {
        let session = library.session
        guard visible, !isSaving, let store = library.store, let grant = try? session.permit() else {
            return nil
        }
        work?.cancel()
        let token = UUID()
        current = token
        isChecking = true
        let query = Task { [weak self] in
            let result = try? await store.downloadUsage(permit: grant)
            guard !Task.isCancelled, let self, self.current == token, (try? session.validate(grant)) != nil
            else { return }
            self.usage = result
            if result == nil { self.problem = .unavailable }
            self.isChecking = false
            self.work = nil
        }
        work = query
        return query
    }

    @discardableResult
    public func back(_ token: UUID) -> Bool {
        guard id == token, prompt == nil, !isSaving else { return false }
        id = nil
        if usage != nil { problem = nil }
        return true
    }

    @discardableResult
    public func cancel(_ token: UUID) -> Bool {
        guard prompt?.id == token, !isSaving else { return false }
        prompt = nil
        return true
    }

    @discardableResult
    public func review(_ desired: DownloadLimit, from token: UUID) -> UUID? {
        guard id == token, !isSaving, !isChecking, prompt == nil, let usage,
            let original = usage.limit, original != desired
        else { return nil }
        let choice = Prompt(limit: desired, usage: usage)
        problem = nil
        prompt = choice
        return choice.id
    }

    @discardableResult
    public func confirm(_ token: UUID) -> Task<Void, Never>? {
        let session = library.session
        guard let prompt, prompt.id == token, !isSaving, let store = library.store,
            let grant = try? session.permit()
        else { return nil }
        isSaving = true
        let update = Task { [weak self] in
            var failure: Problem?
            do {
                try Task.checkCancellation()
                try await session.setDownloadLimit(prompt.limit, reviewing: prompt.usage)
            } catch StorageFailure.downloadLimit { failure = .insufficient } catch ReadingError.stale {
                failure = .changed
            } catch DownloadMaintenanceFailure.cleanupPending { failure = .cleanupPending } catch {
                failure = .unavailable
            }

            guard let self, self.prompt?.id == token else { return }
            var result: DownloadUsage?
            repeat {
                self.changedDuringSave = false
                result = try? await store.downloadUsage(permit: grant)
                guard !Task.isCancelled, self.prompt?.id == token, (try? session.validate(grant)) != nil
                else { return }
            } while self.changedDuringSave
            self.usage = result
            self.problem = result == nil ? .unavailable : failure
            self.prompt = nil
            self.isSaving = false
            self.work = nil
        }
        work = update
        return update
    }

    @discardableResult
    public func retry(_ token: UUID) -> Task<Void, Never>? {
        guard id == token, !isSaving, prompt == nil else { return nil }
        problem = nil
        return refresh()
    }

    @ObservationIgnored private var changedDuringSave = false

    func changed() {
        guard visible else { return }
        if isSaving {
            changedDuringSave = true
            return
        }
        if prompt != nil {
            prompt = nil
            problem = .changed
        }
        refresh()
    }

    func finish() async {
        if isSaving { await work?.value }
    }

    func clear() {
        work?.cancel()
        work = nil
        current = UUID()
        id = nil
        usage = nil
        problem = nil
        prompt = nil
        visible = false
        changedDuringSave = false
        isSaving = false
        isChecking = false
    }
}

extension ReaderWindow {
    public var openingStorageAction: (@MainActor () -> Void)? {
        guard let problem, problem == .publisher(.downloadLimit) || problem == .publisher(.outOfSpace)
        else { return nil }
        return storageAction { $0.problem == problem && $0.canRetry }
    }

    public var checkStorageAction: (@MainActor () -> Void)? {
        guard let failure = link.failure, failure == .downloadLimit || failure == .outOfSpace,
            let revision = link.item?.revision
        else { return nil }
        return storageAction {
            $0.link.item?.revision == revision && $0.link.failure == failure && $0.link.canCheck
                && $0.display.progress.status != .failed && !$0.needsLinkRetry
        }
    }

    // AppKit can retain an action after the original window has locked.
    private func storageAction(while applies: @escaping @MainActor (ReaderWindow) -> Bool)
        -> (@MainActor () -> Void)?
    {
        guard applies(self), let grant = try? session.permit() else { return nil }
        return { [weak self] in
            guard let self, self.libraryID == nil, (try? self.session.validate(grant)) != nil,
                applies(self)
            else { return }
            self.showLibrary()
            if let token = self.libraryID { self.manageStorage(from: token) }
        }
    }
}
