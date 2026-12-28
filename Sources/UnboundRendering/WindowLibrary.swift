import Foundation
import Observation
import UnboundCore

public enum RecentDocument: Identifiable, Sendable {
    case file(RememberedFile)
    case link(RememberedLink)

    public var id: UUID {
        switch self {
        case .file(let entry): entry.id
        case .link(let entry): entry.id
        }
    }

    public var inspection: UUID {
        switch self {
        case .file(let entry): entry.lifetime.id
        case .link(let entry): entry.inspection
        }
    }

    var lifetime: ListingLifetime {
        switch self {
        case .file(let entry): entry.lifetime
        case .link(let entry): entry.lifetime
        }
    }

    public var lastRead: Date {
        switch self {
        case .file(let entry): entry.lastRead
        case .link(let entry): entry.lastRead
        }
    }
}

/// The rows belong to one window and its current authorization. Never
/// publish an older read after a committed removal or a lock.
@MainActor @Observable
public final class WindowLibrary {
    let session: WindowSession
    let store: LibraryStore?
    private let recovery: WindowRecovery
    public private(set) var isLoading: Bool
    var countsAvailable: Bool { !isLoading && recovery.state != .unavailable }
    public internal(set) var query = ""
    public internal(set) var source = LibrarySource.all
    public internal(set) var order = LibraryOrder.lastRead
    var selection: LibrarySelection?
    public private(set) var linkedItems: [RememberedLink] = []
    public private(set) var linksUnavailable = false
    // Keep the last local snapshot for an existing reader's recovery controls.
    // Only a successful listing may offer a new opening or inspection.
    var listedFiles: [RememberedFile] {
        filesUnavailable || recovery.state == .unavailable ? [] : localItems
    }
    var listedLinks: [RememberedLink] {
        linksUnavailable || recovery.state == .unavailable ? [] : linkedItems
    }
    public var pinnedLinks: [RememberedLink] { listedLinks.filter(\.pinRequested) }
    public var otherLinks: [RememberedLink] { listedLinks.filter { !$0.pinRequested } }
    public var recents: [RecentDocument] { recentDocuments(limit: 4) }

    func recentDocuments(limit: Int) -> [RecentDocument] {
        let local = listedFiles.prefix(limit).map(RecentDocument.file)
        let linked = listedLinks.prefix(limit).map(RecentDocument.link)
        let ordered = (local + linked).sorted(by: RecentDocument.mostRecent)
        return Array(ordered.prefix(limit))
    }

    @ObservationIgnored private var linksTask: Task<Void, Never>?
    @ObservationIgnored private var linksTicket = UUID()

    @discardableResult
    func reloadLinks() -> Task<Void, Never>? {
        guard let store, let grant = try? session.permit() else { return nil }
        linksTask?.cancel()
        let ticket = UUID()
        linksTicket = ticket
        let work = Task { [weak self] in
            defer { if self?.linksTicket == ticket { self?.linksTask = nil } }
            do {
                let items = try await store.linkedItems(permit: grant)
                guard !Task.isCancelled, let self, self.linksTicket == ticket else { return }
                try self.session.validate(grant)
                self.linkedItems = items
                self.linksUnavailable = false
                self.reconcileSelection()
            } catch {
                guard !Task.isCancelled, let self, self.linksTicket == ticket,
                    (try? self.session.validate(grant)) != nil
                else { return }
                self.linkedItems = []
                self.linksUnavailable = true
            }
        }
        linksTask = work
        return work
    }

    func contains(_ entry: RememberedLink) -> Bool {
        entry.lifetime.isCurrent && listedLinks.contains { $0.inspection == entry.inspection }
    }

    func contains(_ file: RememberedFile) -> Bool {
        file.lifetime.isCurrent
            && listedFiles.contains {
                $0.lifetime === file.lifetime && $0.revision == file.revision && $0.name == file.name
            }
    }

    // Queue identities, never PDF buffers. Only one visible row per window
    // may hold a newly authenticated body while its first page renders.
    @ObservationIgnored private var previewTail: Task<Void, Never>?

    func schedulePreview(_ load: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = previewTail
        let work = Task {
            await previous?.value
            if !Task.isCancelled { await load() }
        }
        previewTail = work
        return work
    }

    public func inspect(_ entry: RememberedLink) async throws -> LibraryItem {
        let grant = try session.permit()
        guard let store, contains(entry) else { throw ReadingError.stale }
        let item = try await store.item(entry.id, permit: grant)
        try session.validate(grant)
        try Task.checkCancellation()
        guard item.revision == entry.revision, contains(entry) else { throw ReadingError.stale }
        return item
    }

    public private(set) var localItems: [RememberedFile] = []
    public internal(set) var filesUnavailable = false
    @ObservationIgnored private var listing = UUID()

    init(session: WindowSession, store: LibraryStore?, recovery: WindowRecovery) {
        self.session = session
        self.store = store
        self.recovery = recovery
        isLoading = store != nil
    }

    @ObservationIgnored private var recentWork: Task<Void, Never>?
    @ObservationIgnored private var moved = Set<UUID>()

    /// A focused move can change the order across files and links. Keep
    /// scrolling in the leading document from invalidating every row.
    func readingOrderChanged(_ document: UUID) {
        guard let grant = try? session.permit() else { return }
        moved.insert(document)
        guard recentWork == nil else { return }
        recentWork = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { self.recentWork = nil } }
            repeat {
                guard !Task.isCancelled, (try? self.session.validate(grant)) != nil else { return }
                let pending = self.moved
                self.moved.removeAll()
                if pending.count == 1, let first = self.recents.first, pending.contains(first.id) {
                    await self.refreshPosition(of: first)
                } else {
                    await self.loadRecentFiles()
                }
            } while !self.moved.isEmpty
        }
    }

    private func refreshPosition(of first: RecentDocument) async {
        guard let store else { return }
        do {
            switch first {
            case .link(let entry):
                let updated = try await store.updatingPosition(of: entry)
                guard !Task.isCancelled, linkedItems.first?.inspection == entry.inspection else { return }
                linkedItems[0] = updated
            case .file(let entry):
                let ticket = listing
                let updated = try await store.updatingPosition(of: entry)
                guard !Task.isCancelled, listing == ticket, localItems.first?.id == entry.id else { return }
                localItems[0] = updated
            }
        } catch {
            if !Task.isCancelled { await loadRecentFiles() }
        }
    }

    func loadRecentFiles(beforePublication: (@MainActor () async throws -> Void)? = nil) async rethrows {
        guard let grant = try? session.permit(), let store else { return }
        let ticket = UUID()
        listing = ticket
        linksTask?.cancel()
        linksTask = nil
        linksTicket = ticket
        let files = try? await store.localItems(permit: grant)
        guard !Task.isCancelled, (try? session.validate(grant)) != nil else { return }
        let links = try? await store.linkedItems(permit: grant)
        // A suspension here can race with removal or reauthorization.
        // The observer receives no metadata and cannot skip validation.
        try await beforePublication?()
        guard !Task.isCancelled, (try? session.validate(grant)) != nil else { return }
        // Publish the completed listings in the same main-actor turn.
        // A more recent removal or publisher event owns its own list.
        if linksTicket == ticket {
            linkedItems = links ?? []
            linksUnavailable = links == nil
        }
        if listing == ticket {
            if let files { localItems = files }
            filesUnavailable = files == nil
        }
        isLoading = false
        reconcileSelection()
    }

    func refreshFiles() async throws {
        let grant = try session.permit()
        guard let store else { return }
        let ticket = UUID()
        listing = ticket
        let items = try await store.localItems(permit: grant)
        try session.validate(grant)
        try Task.checkCancellation()
        if listing == ticket {
            localItems = items
            filesUnavailable = false
            reconcileSelection()
        }
    }

    func forgotLink(_ document: UUID) {
        linksTask?.cancel()
        linksTask = nil
        linksTicket = UUID()
        linkedItems.removeAll { $0.id == document }
        reconcileSelection()
    }

    func forgotFile(_ document: UUID) {
        listing = UUID()
        localItems.removeAll { $0.id == document }
        reconcileSelection()
    }

    func clear() {
        isLoading = store != nil
        query = ""
        source = .all
        order = .lastRead
        selection = nil
        previewTail?.cancel()
        previewTail = nil
        recentWork?.cancel()
        recentWork = nil
        moved.removeAll()
        linksTask?.cancel()
        linksTask = nil
        linksTicket = UUID()
        linkedItems = []
        linksUnavailable = false
        filesUnavailable = false
        listing = UUID()
        localItems = []
    }
}
