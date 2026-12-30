import Foundation
import Observation

/// A window cannot replace a revision while its progress still needs a retry.
package struct UnsavedProgress: Error {
    // Retry a position write without replaying a committed file selection.
    package let renewedAccess: UUID?

    init(renewedAccess: UUID? = nil) { self.renewedAccess = renewedAccess }
}

/// One queue per displayed opening. Capture the input order and anchor before
/// handing work to storage. A passive update can never displace a pending jump.
@MainActor @Observable
public final class WindowProgress: ReadingSurface {
    public enum Status: Equatable, Sendable { case inactive, saving, saved, failed }
    public private(set) var status = Status.inactive
    public private(set) var document: UUID?

    private let session: WindowSession
    @ObservationIgnored private var store: LibraryStore?
    @ObservationIgnored private var warning: CatalogDatabase.SealedWarning?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var registration: (id: UUID, document: UUID, receipt: RegistrationReceipt)?
    @ObservationIgnored private var focused: ProgressEdit?
    @ObservationIgnored private var preferredPosition: SourcePosition?
    @ObservationIgnored private var preferredOrder: InputOrder?
    @ObservationIgnored private var preferredStyle: ProgressEdit?
    @ObservationIgnored private var preferences: ProgressEdit?
    @ObservationIgnored private var passive: ProgressEdit?
    @ObservationIgnored private var rejected: ProgressEdit?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored package var refreshRelinkedFile: (@MainActor () async -> Void)?

    public init(session: WindowSession) { self.session = session }

    // Collect edits from consent onward without acknowledging a document
    // or starting a save before the registration transaction commits.
    var trackingDocument: UUID? { document ?? registration?.document }
    private var hasQueuedEdits: Bool {
        focused != nil || preferredStyle != nil || preferences != nil || passive != nil
    }

    func stage(_ request: LocalRegistration) throws {
        try session.validate(request.edit.permit)
        try session.requireOpening(request.opening)
        let reading = try bind(to: request.store)
        preferredOrder = request.edit.record.order
        registration = (request.edit.id, reading.document, request.receipt)
    }

    func registered(_ edit: ProgressEdit) {
        guard registration?.id == edit.id else { return }
        registration = nil
        document = edit.document
        if hasQueuedEdits {
            start()
        } else {
            status = .saved
        }
    }

    func discardRegistration(_ request: LocalRegistration) -> Bool {
        guard registration?.id == request.edit.id else { return false }
        clearReading()
        return true
    }

    private func bind(to store: LibraryStore) throws -> ReadingSnapshot {
        let reading = try session.perform(.inspect)
        guard reading.origin != .onlineOnly else { throw ReadingError.restricted }
        let grant = try session.permit()
        try grant.require(store.scope)
        guard trackingDocument == nil else { throw ReadingError.stale }
        let warning =
            store.scope == .protected
            ? try store.identity.warning(for: reading.document, permit: grant) : nil
        try session.bind(self, to: reading.revision)
        self.warning = warning
        self.store = store
        preferredPosition = reading.anchor
        return reading
    }

    /// Called only following an acknowledged registration or stored open.
    package func begin(in store: LibraryStore) throws {
        let reading = try bind(to: store)
        document = reading.document
        if reading.origin == .linked {
            // A user can close this scene without navigating. Save its initial
            // position and destination without claiming focused navigation.
            note(.restoreWindow)
        } else {
            // Local registration and reopen already committed the destination.
            status = .saved
        }
    }

    public func note(_ intent: ProgressIntent) {
        note(intent, order: nil)
    }

    func note(_ intent: ProgressIntent, order: InputOrder?) {
        guard let document = trackingDocument, !session.isForgettingLocal else { return }
        // Checking the grant during capture can synchronously lock the
        // window and clear this queue. Never fail or revive its successor.
        let reading = generation
        let edit = try? session.captureProgress(intent, order: order)
        guard reading == generation else { return }
        guard let edit, edit.document == document else {
            status = .failed
            return
        }
        enqueue(edit)
        if registration == nil, status != .failed { start() }
    }

    // Keep a bounded set of edits for one opening. Completion order controls
    // this window, but a delayed mapping cannot evict a newer user choice.
    private func enqueue(_ edit: ProgressEdit) {
        let position = edit.record.passage.position
        switch edit.intent {
        case .focusedNavigation:
            if !edit.record.order.follows(preferredOrder, by: \.focusedOrder) {
                passive = edit
                return
            }
            let matching = position == preferredPosition ? preferredStyle : preferences
            preferredPosition = position
            preferredOrder = edit.record.order
            preferredStyle =
                matching?.record.passage.position == position && !edit.hasNewerPreferences(than: matching)
                ? matching : nil
            focused = edit
            preferences = nil
        case .focusedPreferences:
            // A style chosen after a passive scroll may apply only to this
            // window. Save the choice at the focused passage separately.
            let preferred = position == preferredPosition
            if !edit.hasNewerPreferences(than: preferred ? preferredStyle : preferences) {
                passive = edit
                return
            }
            if preferred {
                preferredStyle = edit
            } else {
                preferences = edit
            }
        case .restoreWindow:
            passive = edit
            return
        }
        passive = nil
    }

    public func retry() {
        guard status == .failed, registration == nil else { return }
        if rejected != nil || hasQueuedEdits { start() }
    }

    public func flush() async -> Status {
        let reading = generation
        while let worker, reading == generation { await worker.value }
        return reading == generation ? status : .inactive
    }

    private func start() {
        guard worker == nil, let store else { return }
        status = .saving
        let reading = generation
        worker = Task { [weak self] in
            defer { if self?.generation == reading { self?.worker = nil } }
            while !Task.isCancelled, self?.generation == reading, let edit = self?.take() {
                do {
                    if try await !store.saveWhilePermitted(edit) {
                        guard self?.generation == reading else { return }
                        self?.clearReading()
                        return
                    }
                    if self?.generation == reading, let refresh = self?.refreshRelinkedFile {
                        self?.refreshRelinkedFile = nil
                        await refresh()
                    }
                    if edit.intent == .focusedNavigation {
                        store.changes.moved(in: edit.document, store: store)
                    }
                } catch {
                    guard self?.generation == reading else { return }
                    // Retry the same marker first. A failed final commit might
                    // already have left its encrypted notice on disk.
                    self?.rejected = edit
                    self?.status = .failed
                    return
                }
            }
            if self?.generation == reading, self?.status == .saving { self?.status = .saved }
        }
    }

    private func take() -> ProgressEdit? {
        if let edit = rejected {
            rejected = nil
            return edit
        }
        if let edit = focused {
            focused = nil
            return edit
        }
        if let edit = preferredStyle {
            preferredStyle = nil
            return edit
        }
        if let edit = preferences {
            preferences = nil
            return edit
        }
        defer { passive = nil }
        return passive
    }

    public func clearReading() {
        // A post-commit grant check may report expiry before the idle
        // alarm has locked the window. Keep the sealed warning either way.
        if let warning, let store, !session.canPresentMetadata {
            if let registration, hasQueuedEdits {
                registration.receipt.interrupt(warning, in: store)
            } else if status == .saving || status == .failed {
                store.changes.warnings.enqueue(warning, in: store)
            }
        }
        registration = nil
        warning = nil
        generation = UUID()
        worker?.cancel()
        worker = nil
        refreshRelinkedFile = nil
        rejected = nil
        focused = nil
        preferredPosition = nil
        preferredOrder = nil
        preferredStyle = nil
        preferences = nil
        passive = nil
        store = nil
        document = nil
        status = .inactive
    }
}

extension ProgressEdit {
    fileprivate func hasNewerPreferences(than previous: ProgressEdit?) -> Bool {
        guard let previous else { return true }
        return (preferenceOrder ?? record.order).follows(
            previous.preferenceOrder ?? previous.record.order, by: \.windowOrder)
    }
}

extension LibraryStore {
    /// An already displayed response can lose permission to save while a
    /// navigation edit is queued. Only a confirmed policy change ends tracking.
    fileprivate func saveWhilePermitted(_ edit: ProgressEdit) throws -> Bool {
        do {
            try save(edit)
            return true
        } catch ReadingError.restricted where edit.file == nil {
            let revision = try CatalogDatabase.transaction(files, .read, permit: edit.permit) { db in
                try db.document(edit.document).revision(edit.record.revision)
            }
            guard !revision.response.policy.allowsStorage else { throw ReadingError.restricted }
            return false
        }
    }
}
