import Foundation
import Observation

package struct UnsavedBookmark: Error {
    package init() {}
}

@MainActor @Observable public final class WindowBookmarks: ReadingSurface {
    public enum State: Equatable, Sendable {
        case idle, permission, remembering, loading, ready, saving, removing, locating
        case confirmRemoval(UUID)
        case choose(PassageMatch)
        case failed(Failure)
    }
    public enum Failure: Equatable, Sendable {
        case load, remember, save, remove, locate, restricted, stale
    }
    public private(set) var id: UUID?
    public private(set) var state = State.idle
    public private(set) var entries: [PersonalBookmark] = []
    public private(set) var target: PersonalBookmark?
    public private(set) var feedback: UUID?
    public var hasPendingWrites: Bool {
        pending != nil || consent != nil || state == .remembering || state == .failed(.remember)
    }

    private let display: ReadingPresentation
    private let store: LibraryStore?
    private var session: WindowSession { display.session }
    private var pending: BookmarkEdit?
    private var consent: (passage: Passage, warning: CatalogDatabase.SealedWarning?)?
    private var excerpts: [UUID: BookmarkExcerpt] = [:]
    @ObservationIgnored private var reloadOnBack = false
    @ObservationIgnored private var request: UUID?
    @ObservationIgnored private var worker: Task<Void, Never>?

    package init(display: ReadingPresentation, store: LibraryStore?) {
        self.display = display
        self.store = store
    }

    /// The shortcut can save without covering the page. A temporary file
    /// always gets the read-access explanation before anything is retained.
    package func begin(adding: Bool) -> Task<Void, Never>? {
        guard id == nil, !hasPendingWrites, request == nil, store != nil,
            let reading = display.reading, reading.origin != .onlineOnly,
            (try? session.bind(self, to: reading.revision)) != nil
        else { return nil }
        feedback = nil
        if reading.origin == .local && display.progress.document == nil {
            id = UUID()
            state = .permission
            return Task {}
        }
        if adding { return prepare() }
        id = UUID()
        return load()
    }

    package func remember(from token: UUID, _ action: () -> Task<Void, Never>?) -> Task<Void, Never>? {
        guard isCurrent(token), state == .permission || state == .failed(.remember)
        else { return nil }
        // File registration can suspend or fail. Capture the passage once
        // while authorized, before allowing a page turn or lock to intervene.
        if consent == nil {
            do {
                guard let store else { throw StorageFailure.unavailable }
                let reading = try session.perform(.read)
                let warning =
                    session.scope == .protected
                    ? try store.identity.warning(for: reading.document, permit: session.permit()) : nil
                consent = (try reading.page.passage(at: reading.anchor), warning)
            } catch {
                state = .failed(.remember)
                return nil
            }
        }
        state = .remembering
        guard let registration = action() else {
            state = .failed(.remember)
            return nil
        }
        return run { panel, ticket in
            await registration.value
            guard panel.request == ticket else { return }
            guard panel.display.progress.document != nil else {
                panel.state = .failed(.remember)
                return
            }
            if panel.capture() { await panel.write(ticket) }
        }
    }

    @discardableResult public func add(from token: UUID) -> Task<Void, Never>? {
        guard isCurrent(token), state == .ready else { return nil }
        return prepare()
    }

    @discardableResult public func requestRemoval(_ entry: PersonalBookmark, from token: UUID) -> Bool {
        guard isCurrent(token), state == .ready, contains(entry) else { return false }
        target = entry
        state = .confirmRemoval(UUID())
        return true
    }

    // Cancel and a later removal share the same panel, even for the same row.
    @discardableResult public func confirmRemoval(_ question: UUID, from token: UUID) -> Task<Void, Never>? {
        guard isCurrent(token), state == .confirmRemoval(question), let target else { return nil }
        return prepare(removing: target)
    }

    @discardableResult public func visit(
        _ entry: PersonalBookmark, from token: UUID, resolution: RevisionResolution = .automatic
    ) -> Task<Void, Never>? {
        guard isCurrent(token), let store, contains(entry) else { return nil }
        switch (state, resolution) {
        case (.ready, .automatic): break
        case (.choose, _) where target?.id == entry.id: break
        default: return nil
        }
        let input = display.captureNavigationInput()
        target = entry
        state = .locating
        return run { panel, ticket in
            do {
                let result = try await panel.display.visit(
                    entry, in: store, resolution: resolution, input: input)
                guard panel.request == ticket else { return }
                switch result {
                case .displayed: panel.clearReading()
                case .needsChoice(let match): panel.state = .choose(match)
                }
            } catch {
                guard panel.request == ticket else { return }
                panel.failed(error, fallback: .locate)
            }
        }
    }

    @discardableResult public func back(from token: UUID) -> Bool {
        guard isCurrent(token) else { return false }
        switch state {
        case .confirmRemoval, .choose:
            target = nil
            if reloadOnBack {
                _ = load()
            } else {
                state = .ready
            }
            return true
        default: return false
        }
    }

    @discardableResult public func dismiss(_ token: UUID, discardFailedEdit: Bool = false) -> Bool {
        guard id == token, (try? session.permit()) != nil else { return false }
        if hasPendingWrites {
            guard discardFailedEdit, case .failed = state else { return false }
        }
        clearReading()
        return true
    }

    public func excerpt(for entry: PersonalBookmark) -> String? {
        guard id != nil, entry.opening == session.installedOpening, entry.position != nil else { return nil }
        return excerpts[entry.id]?.visible
    }

    public func clearFeedback(_ token: UUID) {
        if feedback == token { feedback = nil }
    }

    @discardableResult public func retry(from token: UUID) -> Task<Void, Never>? {
        guard isCurrent(token), case .failed(let reason) = state else { return nil }
        switch reason {
        case .save, .remove:
            if pending == nil { return prepare(removing: target) }
            state = target == nil ? .saving : .removing
            return run { panel, ticket in await panel.write(ticket) }
        case .locate, .load, .stale: return load()
        case .remember, .restricted: return nil
        }
    }

    package func changed(_ document: UUID) {
        guard id != nil, document == display.reading?.document else { return }
        // A newly restricted response can revoke the quote while the window
        // is showing a removal confirmation or an unresolved match.
        excerpts = [:]
        // Preserve the question the reader is answering, but don't restore
        // a stale snapshot when they return from a confirmation or a match.
        guard state == .ready || state == .loading else {
            reloadOnBack = true
            return
        }
        // A second reader may have committed between our list read and its
        // delivery. The earlier request can no longer publish its snapshot.
        worker?.cancel()
        _ = load()
    }

    package func finish() async -> Bool {
        if hasPendingWrites { await worker?.value }
        return !hasPendingWrites
    }

    public func clearReading() {
        if let warning = consent?.warning, let store, session.isLocked {
            store.changes.warnings.enqueue(warning, in: store)
        }
        consent = nil
        reloadOnBack = false
        request = nil
        worker?.cancel()
        worker = nil
        id = nil
        target = nil
        feedback = nil
        state = .idle
        entries = []
        excerpts = [:]
        pending = nil
    }

    private func isCurrent(_ token: UUID) -> Bool {
        id == token && request == nil && (try? session.permit()) != nil
    }

    private func contains(_ entry: PersonalBookmark) -> Bool {
        entry.opening == session.installedOpening && entry.position != nil
            && entries.contains { $0.id == entry.id }
    }

    private func run(
        _ operation: @escaping @MainActor (WindowBookmarks, UUID) async -> Void
    ) -> Task<Void, Never> {
        let ticket = UUID()
        request = ticket
        let work = Task { [weak self] in
            guard let self, self.request == ticket else { return }
            await operation(self, ticket)
            if self.request == ticket {
                self.request = nil
                self.worker = nil
            }
        }
        worker = work
        return work
    }

    private func load() -> Task<Void, Never> {
        state = .loading
        return run { panel, ticket in await panel.reload(ticket) }
    }

    private func reload(_ ticket: UUID) async {
        guard let store else { return }
        reloadOnBack = false
        target = nil
        do {
            let access = try session.bookmarkAccess(in: store)
            let result = try await store.bookmarkRows(access)
            try session.requireOpening(access.opening)
            guard request == ticket else { return }
            entries = result.rows
            excerpts = result.excerpts
            state = .ready
        } catch {
            if request == ticket { failed(error, fallback: .load) }
        }
    }

    private func prepare(removing entry: PersonalBookmark? = nil) -> Task<Void, Never>? {
        target = entry
        guard capture() else { return nil }
        return run { panel, ticket in await panel.write(ticket) }
    }

    private func capture() -> Bool {
        guard let store else { return false }
        do {
            pending = try session.prepareBookmark(in: store, removing: target, registered: consent?.passage)
            consent = nil
            state = target == nil ? .saving : .removing
            return true
        } catch {
            failed(error, fallback: target == nil ? .save : .remove)
            return false
        }
    }

    private func write(_ ticket: UUID) async {
        guard let edit = pending else { return }
        do {
            _ = try await session.commitBookmark(edit)
        } catch {
            if request == ticket { failed(error, fallback: target == nil ? .save : .remove) }
            return
        }
        guard request == ticket else { return }
        pending = nil
        if id == nil {
            feedback = UUID()
            state = .idle
        } else {
            state = .loading
            await reload(ticket)
        }
    }

    private func failed(_ error: any Error, fallback: Failure) {
        if id == nil { id = UUID() }
        switch error {
        case ReadingError.stale, StorageFailure.notFound:
            pending = nil
            state = .failed(.stale)
        case ReadingError.restricted:
            pending = nil
            state = .failed(.restricted)
        default: state = .failed(fallback)
        }
    }
}
