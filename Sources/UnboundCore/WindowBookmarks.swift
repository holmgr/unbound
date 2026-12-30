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

    private var panelID: UUID?
    private var phase = State.idle
    private var rows: [PersonalBookmark] = []
    private var selection: PersonalBookmark?
    private var feedbackID: UUID?

    public var id: UUID? { session.canPresentMetadata ? panelID : nil }
    public var state: State { session.canPresentMetadata ? phase : .idle }
    public var entries: [PersonalBookmark] { session.canPresentMetadata ? rows : [] }
    public var target: PersonalBookmark? { session.canPresentMetadata ? selection : nil }
    public var feedback: UUID? { session.canPresentMetadata ? feedbackID : nil }

    // Closing and replacement still need to account for edits while the idle alarm is pending.
    public var hasPendingWrites: Bool {
        pending != nil || consent != nil || phase == .remembering || phase == .failed(.remember)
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
        guard panelID == nil, !hasPendingWrites, request == nil, store != nil,
            let reading = display.reading, reading.origin != .onlineOnly,
            (try? session.bind(self, to: reading.revision)) != nil
        else { return nil }
        feedbackID = nil
        if reading.origin == .local && display.progress.document == nil {
            panelID = UUID()
            phase = .permission
            return Task {}
        }
        if adding { return prepare() }
        panelID = UUID()
        return load()
    }

    package func remember(from token: UUID, _ action: () -> Task<Void, Never>?) -> Task<Void, Never>? {
        guard isCurrent(token), phase == .permission || phase == .failed(.remember)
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
                phase = .failed(.remember)
                return nil
            }
        }
        phase = .remembering
        guard let registration = action() else {
            phase = .failed(.remember)
            return nil
        }
        return run { panel, ticket in
            await registration.value
            guard panel.request == ticket else { return }
            guard panel.display.progress.document != nil else {
                panel.phase = .failed(.remember)
                return
            }
            if panel.capture() { await panel.write(ticket) }
        }
    }

    @discardableResult public func add(from token: UUID) -> Task<Void, Never>? {
        guard isCurrent(token), phase == .ready else { return nil }
        return prepare()
    }

    @discardableResult public func requestRemoval(_ entry: PersonalBookmark, from token: UUID) -> Bool {
        guard isCurrent(token), phase == .ready, contains(entry) else { return false }
        selection = entry
        phase = .confirmRemoval(UUID())
        return true
    }

    // Cancel and a later removal share the same panel, even for the same row.
    @discardableResult public func confirmRemoval(_ question: UUID, from token: UUID) -> Task<Void, Never>? {
        guard isCurrent(token), phase == .confirmRemoval(question), let selection else { return nil }
        return prepare(removing: selection)
    }

    @discardableResult public func visit(
        _ entry: PersonalBookmark, from token: UUID, resolution: RevisionResolution = .automatic
    ) -> Task<Void, Never>? {
        guard isCurrent(token), let store, contains(entry) else { return nil }
        switch (phase, resolution) {
        case (.ready, .automatic): break
        case (.choose, _) where selection?.id == entry.id: break
        default: return nil
        }
        // Sampling window focus can synchronously close the panel or change
        // the question. Never restart a visit after that panel was cleared.
        let question = phase
        let input = display.captureNavigationInput()
        guard isCurrent(token), phase == question, contains(entry) else { return nil }
        selection = entry
        phase = .locating
        return run { panel, ticket in
            do {
                let result = try await panel.display.visit(
                    entry, in: store, resolution: resolution, input: input)
                guard panel.request == ticket else { return }
                switch result {
                case .displayed: panel.clearReading()
                case .needsChoice(let match): panel.phase = .choose(match)
                }
            } catch {
                guard panel.request == ticket else { return }
                panel.failed(error, fallback: .locate)
            }
        }
    }

    @discardableResult public func back(from token: UUID) -> Bool {
        guard isCurrent(token) else { return false }
        switch phase {
        case .confirmRemoval, .choose:
            selection = nil
            if reloadOnBack {
                _ = load()
            } else {
                phase = .ready
            }
            return true
        default: return false
        }
    }

    @discardableResult public func dismiss(_ token: UUID, discardFailedEdit: Bool = false) -> Bool {
        guard panelID == token, (try? session.permit()) != nil else { return false }
        if hasPendingWrites {
            guard discardFailedEdit, case .failed = phase else { return false }
        }
        clearReading()
        return true
    }

    public func excerpt(for entry: PersonalBookmark) -> String? {
        guard id != nil, entry.opening == session.installedOpening, entry.position != nil else { return nil }
        return excerpts[entry.id]?.visible
    }

    public func clearFeedback(_ token: UUID) {
        if feedbackID == token { feedbackID = nil }
    }

    @discardableResult public func retry(from token: UUID) -> Task<Void, Never>? {
        guard isCurrent(token), case .failed(let reason) = phase else { return nil }
        switch reason {
        case .save, .remove:
            if pending == nil { return prepare(removing: selection) }
            phase = selection == nil ? .saving : .removing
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
        guard phase == .ready || phase == .loading else {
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
        panelID = nil
        selection = nil
        feedbackID = nil
        phase = .idle
        rows = []
        excerpts = [:]
        pending = nil
    }

    private func isCurrent(_ token: UUID) -> Bool {
        panelID == token && request == nil && (try? session.permit()) != nil
    }

    private func contains(_ entry: PersonalBookmark) -> Bool {
        entry.opening == session.installedOpening && entry.position != nil
            && rows.contains { $0.id == entry.id }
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
        phase = .loading
        return run { panel, ticket in await panel.reload(ticket) }
    }

    private func reload(_ ticket: UUID) async {
        guard let store else { return }
        reloadOnBack = false
        selection = nil
        do {
            let access = try session.bookmarkAccess(in: store)
            let result = try await store.bookmarkRows(access)
            try session.requireOpening(access.opening)
            guard request == ticket else { return }
            rows = result.rows
            excerpts = result.excerpts
            phase = .ready
        } catch {
            if request == ticket { failed(error, fallback: .load) }
        }
    }

    private func prepare(removing entry: PersonalBookmark? = nil) -> Task<Void, Never>? {
        selection = entry
        guard capture() else { return nil }
        return run { panel, ticket in await panel.write(ticket) }
    }

    private func capture() -> Bool {
        guard let store else { return false }
        do {
            pending = try session.prepareBookmark(
                in: store, removing: selection, registered: consent?.passage)
            consent = nil
            phase = selection == nil ? .saving : .removing
            return true
        } catch {
            failed(error, fallback: selection == nil ? .save : .remove)
            return false
        }
    }

    private func write(_ ticket: UUID) async {
        guard let edit = pending else { return }
        do {
            _ = try await session.commitBookmark(edit)
        } catch {
            if request == ticket { failed(error, fallback: selection == nil ? .save : .remove) }
            return
        }
        guard request == ticket else { return }
        pending = nil
        if panelID == nil {
            feedbackID = UUID()
            phase = .idle
        } else {
            phase = .loading
            await reload(ticket)
        }
    }

    private func failed(_ error: any Error, fallback: Failure) {
        if panelID == nil { panelID = UUID() }
        switch error {
        case ReadingError.stale, StorageFailure.notFound:
            pending = nil
            phase = .failed(.stale)
        case ReadingError.restricted:
            pending = nil
            phase = .failed(.restricted)
        default: phase = .failed(fallback)
        }
    }
}
