import Foundation
import Observation
import UnboundCore

@MainActor @Observable
public final class LibraryStorage {
    public enum Problem: Equatable { case insufficient, changed, unavailable, cleanupPending }

    public struct Prompt: Identifiable {
        public let id = UUID()
        fileprivate let desired: DownloadLimit
        fileprivate let usage: DownloadUsage
        // A retained view gets the public default once the reviewed usage is inaccessible.
        public var limit: DownloadLimit { usage.limit == nil ? .standard : desired }
        public var willReclaim: Bool { (usage.bytes ?? 0) > desired.bytes }
    }

    private let library: WindowLibrary
    private var grant: SessionPermit?
    private var panelID: UUID?
    private var measurement: DownloadUsage?
    private var failure: Problem?
    private var question: Prompt?
    private var checking = false
    private(set) var hasPendingWrites = false

    // Manage measures downloads without opening the storage panel. Bind both
    // presentations to the original grant, even if a view outlives its reader.
    private var authorized: Bool {
        guard let grant else { return false }
        return (try? grant.check()) != nil
    }

    public var id: UUID? { authorized ? panelID : nil }
    public var usage: DownloadUsage? { authorized ? measurement : nil }
    public var problem: Problem? { authorized ? failure : nil }
    public var prompt: Prompt? { authorized ? question : nil }
    public var isChecking: Bool { checking && authorized }
    public var isSaving: Bool { hasPendingWrites && authorized }

    fileprivate private(set) var generation = UUID()
    @ObservationIgnored private var work: Task<Void, Never>?

    init(library: WindowLibrary) { self.library = library }

    func open() -> UUID? {
        guard panelID == nil, (try? library.session.permit()) != nil else { return nil }
        let ticket = UUID()
        panelID = ticket
        appear()
        return ticket
    }

    func appear() {
        guard let grant = try? library.session.permit() else { return }
        self.grant = grant
        measurement = nil
        failure = nil
        refresh()
    }

    @discardableResult
    private func refresh() -> Task<Void, Never>? {
        let session = library.session
        guard !hasPendingWrites, let store = library.store, let grant, (try? grant.check()) != nil else {
            return nil
        }
        work?.cancel()
        let token = UUID()
        generation = token
        checking = true
        let query = Task { [weak self] in
            let result = try? await store.downloadUsage(permit: grant)
            guard !Task.isCancelled, let self, self.generation == token, (try? session.validate(grant)) != nil
            else { return }
            self.measurement = result
            if result == nil { self.failure = .unavailable }
            self.checking = false
            self.work = nil
        }
        work = query
        return query
    }

    @discardableResult
    public func back(_ token: UUID) -> Bool {
        guard id == token, question == nil, !hasPendingWrites else { return false }
        panelID = nil
        if measurement != nil { failure = nil }
        return true
    }

    @discardableResult
    public func cancel(_ token: UUID) -> Bool {
        guard prompt?.id == token, !hasPendingWrites else { return false }
        question = nil
        return true
    }

    @discardableResult
    public func review(_ desired: DownloadLimit, from token: UUID) -> UUID? {
        guard id == token, !hasPendingWrites, !checking, question == nil, let usage,
            let original = usage.limit, original != desired
        else { return nil }
        let choice = Prompt(desired: desired, usage: usage)
        failure = nil
        question = choice
        return choice.id
    }

    @discardableResult
    public func confirm(_ token: UUID) -> Task<Void, Never>? {
        let session = library.session
        guard let prompt, prompt.id == token, !hasPendingWrites, let store = library.store,
            let grant, (try? session.validate(grant)) != nil
        else { return nil }
        hasPendingWrites = true
        let update = Task { [weak self] in
            var failure: Problem?
            do {
                try Task.checkCancellation()
                try await session.setDownloadLimit(prompt.desired, reviewing: prompt.usage)
            } catch StorageFailure.downloadLimit { failure = .insufficient } catch ReadingError.stale {
                failure = .changed
            } catch DownloadMaintenanceFailure.cleanupPending { failure = .cleanupPending } catch {
                failure = .unavailable
            }

            guard let self, self.question?.id == token else { return }
            var result: DownloadUsage?
            repeat {
                self.changedDuringSave = false
                result = try? await store.downloadUsage(permit: grant)
                guard !Task.isCancelled, self.question?.id == token, (try? session.validate(grant)) != nil
                else { return }
            } while self.changedDuringSave
            self.measurement = result
            self.failure = result == nil ? .unavailable : failure
            self.question = nil
            self.hasPendingWrites = false
            self.work = nil
        }
        work = update
        return update
    }

    @discardableResult
    public func retry(_ token: UUID) -> Task<Void, Never>? {
        guard id == token, !hasPendingWrites, question == nil else { return nil }
        failure = nil
        return refresh()
    }

    @ObservationIgnored private var changedDuringSave = false

    func changed() {
        if hasPendingWrites {
            changedDuringSave = true
            return
        }
        if question != nil {
            question = nil
            failure = .changed
        }
        refresh()
    }

    func finish() async {
        if hasPendingWrites { await work?.value }
    }

    func clear() {
        work?.cancel()
        work = nil
        generation = UUID()
        grant = nil
        panelID = nil
        measurement = nil
        failure = nil
        question = nil
        changedDuringSave = false
        hasPendingWrites = false
        checking = false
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

    // Lock clears storage and retires its ticket. Bind retained actions to that
    // ticket without invoking permit() during a view update.
    private func storageAction(while applies: @escaping @MainActor (ReaderWindow) -> Bool)
        -> (@MainActor () -> Void)?
    {
        guard session.canPresentMetadata, applies(self) else { return nil }
        let ticket = storage.generation
        return { [weak self] in
            guard let self, self.libraryID == nil, self.storage.generation == ticket,
                self.session.canPresentMetadata, applies(self)
            else { return }
            self.showLibrary()
            if let token = self.libraryID { self.manageStorage(from: token) }
        }
    }
}
