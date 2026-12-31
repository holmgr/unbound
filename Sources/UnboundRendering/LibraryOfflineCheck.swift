import Foundation
import Observation
import UnboundCore

/// One explicit pass over the requested pins in a window's linked listing.
/// The store checks one default body at a time. The report holds metadata only.
@MainActor @Observable
public final class LibraryOfflineCheck {
    public enum Phase: Equatable {
        case idle, listingPending
        case checking(checked: Int, total: Int)
        case finished, noPins, listingUnavailable, outdated
    }

    public struct Result: Identifiable {
        public let entry: RememberedLink
        fileprivate let checked: LibraryItem?
        public var id: UUID { entry.id }
        public var item: LibraryItem? { checked.flatMap(entry.visibleStatus) }
        fileprivate var isCurrent: Bool {
            guard entry.pinRequested else { return false }
            guard let checked else { return true }
            guard let item else { return false }
            return item.freshUntil == checked.freshUntil
        }
    }

    private var state = Phase.idle
    private var grant: SessionPermit?
    private var findings: [Result] = []
    @ObservationIgnored private var request = UUID()
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var expiry: Task<Void, Never>?

    public var phase: Phase {
        guard let grant, (try? grant.check()) != nil else { return .idle }
        if state == .finished, !findings.allSatisfy(\.isCurrent) { return .outdated }
        return state
    }

    public var results: [Result] { phase == .finished ? findings : [] }
    public var presentationID: UUID? { phase == .idle ? nil : request }

    @discardableResult
    func start(
        in library: WindowLibrary, beforeInspection: (@MainActor (Int) async -> Void)? = nil
    ) -> Task<Void, Never>? {
        clear()
        guard let grant = try? library.session.permit() else { return nil }
        self.grant = grant
        return scan(in: library, grant: grant, beforeInspection: beforeInspection)
    }

    @discardableResult
    private func scan(
        in library: WindowLibrary, grant: SessionPermit,
        beforeInspection: (@MainActor (Int) async -> Void)? = nil
    ) -> Task<Void, Never>? {
        let pins: [RememberedLink]
        switch library.offlinePins {
        case .pending:
            state = .listingPending
            return nil
        case .unavailable:
            state = .listingUnavailable
            return nil
        case .listed(let entries):
            pins = entries
        }
        guard let store = library.store else { return nil }
        guard !pins.isEmpty else {
            state = .noPins
            return nil
        }

        let token = request
        state = .checking(checked: 0, total: pins.count)
        let task = Task { [weak self, weak library] in
            var results = [Result]()
            results.reserveCapacity(pins.count)
            for entry in pins {
                await beforeInspection?(results.count)
                guard let self, let library, self.accepts(token, in: library, grant: grant) else { return }
                guard entry.pinRequested else {
                    self.invalidate()
                    return
                }
                let item: LibraryItem?
                do {
                    item = try await library.inspectListed(entry, grant: grant, in: store)
                } catch ReadingError.stale {
                    if self.accepts(token, in: library, grant: grant) { self.invalidate() }
                    return
                } catch {
                    item = nil
                }
                guard self.accepts(token, in: library, grant: grant) else { return }
                guard entry.pinRequested, item?.pinRequested != false else {
                    self.invalidate()
                    return
                }
                results.append(Result(entry: entry, checked: item))
                self.state = .checking(checked: results.count, total: pins.count)
            }
            guard let self, let library, self.accepts(token, in: library, grant: grant) else { return }
            self.work = nil
            guard results.allSatisfy(\.isCurrent) else {
                self.invalidate()
                return
            }
            self.findings = results
            self.state = .finished
            if let deadline = results.compactMap({ $0.checked?.freshUntil }).min() {
                self.watch(deadline, in: store, request: token)
            }
        }
        work = task
        return task
    }

    private func accepts(_ token: UUID, in library: WindowLibrary, grant: SessionPermit) -> Bool {
        request == token && !Task.isCancelled && (try? library.session.validate(grant)) != nil
    }

    func listingFinished(in library: WindowLibrary) {
        guard state == .listingPending, let grant, (try? library.session.validate(grant)) != nil
        else { return }
        // A Cancel control mounted while the list loads still belongs to
        // this check after its first inspection begins.
        scan(in: library, grant: grant)
    }

    private func watch(_ deadline: Date, in store: LibraryStore, request token: UUID) {
        expiry = Task { [weak self] in
            // Bound the sleep even when publisher headers advertise a distant date.
            while !Task.isCancelled {
                let delay = store.delayUntilRefresh(deadline)
                guard delay > 0 else {
                    if self?.request == token { self?.invalidate() }
                    return
                }
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
        }
    }

    func invalidate() {
        switch state {
        case .checking, .finished, .noPins:
            reset()
            state = .outdated
        case .idle, .listingPending, .listingUnavailable, .outdated: break
        }
    }

    func clear() {
        reset()
        state = .idle
        grant = nil
    }

    private func reset() {
        request = UUID()
        work?.cancel()
        work = nil
        expiry?.cancel()
        expiry = nil
        findings = []
    }

    isolated deinit {
        work?.cancel()
        expiry?.cancel()
    }
}

extension ReaderWindow {
    @discardableResult
    public func startOfflineCheck(from token: UUID) -> Bool {
        guard libraryID == token, management.id == nil, storage.id == nil, removal.prompt == nil,
            (try? session.permit()) != nil
        else { return false }
        library.offlineCheck.start(in: library)
        return true
    }

    @discardableResult
    public func closeOfflineCheck(from token: UUID) -> Bool {
        guard libraryID == token, management.id == nil, storage.id == nil else { return false }
        library.offlineCheck.clear()
        return true
    }

    public func invalidateOfflineCheck(from token: UUID) {
        guard libraryID == token else { return }
        library.offlineCheck.invalidate()
    }
}
