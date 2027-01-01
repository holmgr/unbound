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

    // A row or Manage view can retain this library after ReaderWindow's weak
    // session binding disappears. Keep cleanup tied to the library's lifetime.
    @MainActor private final class LockBinding: ReadingSurface {
        weak var library: WindowLibrary?
        func clearReading() { library?.clear() }
    }
    private let lockBinding = LockBinding()

    // Read the observed value even when an overdue alarm hides it. Getters
    // must not invoke permit(), which can synchronously tear down the window.
    private func presented<Value>(_ value: Value, or fallback: Value) -> Value {
        session.canPresentMetadata ? value : fallback
    }

    // Either source can be superseded independently during the first load.
    // A discarded read cannot make missing results look like an empty catalog.
    private var loadedFiles = false
    private var loadedLinks = false
    public var isLoading: Bool { presented(store != nil && (!loadedFiles || !loadedLinks), or: false) }
    var countsAvailable: Bool { !isLoading && recovery.state != .unavailable }

    private var searchText = ""
    private var filter = LibrarySource.all
    private var sortOrder = LibraryOrder.lastRead
    private var selectedRow: LibrarySelection?
    public internal(set) var query: String {
        get { presented(searchText, or: "") }
        set { searchText = newValue }
    }
    public internal(set) var source: LibrarySource {
        get { presented(filter, or: .all) }
        set { filter = newValue }
    }
    public internal(set) var order: LibraryOrder {
        get { presented(sortOrder, or: .lastRead) }
        set { sortOrder = newValue }
    }
    var selection: LibrarySelection? {
        get { presented(selectedRow, or: nil) }
        set { selectedRow = newValue }
    }

    // Mutate the backing arrays directly. A second presentation read can
    // cross the idle deadline between checking the first row and updating it.
    private var linkRows: [RememberedLink] = []
    private var fileRows: [RememberedFile] = []
    private var linkListingFailed = false
    private var fileListingFailed = false
    public var linkedItems: [RememberedLink] { presented(linkRows, or: []) }
    public var localItems: [RememberedFile] { presented(fileRows, or: []) }
    public var linksUnavailable: Bool { presented(linkListingFailed, or: false) }
    public internal(set) var filesUnavailable: Bool {
        get { presented(fileListingFailed, or: false) }
        set { fileListingFailed = newValue }
    }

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
    public let offlineCheck = LibraryOfflineCheck()

    enum OfflinePins {
        case pending, unavailable
        case listed([RememberedLink])
    }

    var offlinePins: OfflinePins {
        guard recovery.state != .unavailable else { return .unavailable }
        if linksTask != nil || pendingListings.contains(linksTicket)
            || !linkRows.allSatisfy(\.lifetime.isCurrent)
        {
            return .pending
        }
        guard loadedLinks, !linkListingFailed else { return .unavailable }
        return .listed(pinnedLinks)
    }

    func recentDocuments(limit: Int) -> [RecentDocument] {
        let local = listedFiles.prefix(limit).map(RecentDocument.file)
        let linked = listedLinks.prefix(limit).map(RecentDocument.link)
        let ordered = (local + linked).sorted(by: RecentDocument.mostRecent)
        return presented(Array(ordered.prefix(limit)), or: [])
    }

    @ObservationIgnored private var linksTask: Task<Void, Never>?
    @ObservationIgnored private var linksTicket = UUID()
    // A store notification can supersede an explicit reload. The winning
    // listing must still replace every inspection requested by that reload.
    @ObservationIgnored private var needsFreshInspections = false
    private var reusableLinks: [RememberedLink] { needsFreshInspections ? [] : listedLinks }

    private func publishLinks(_ items: [RememberedLink]?) {
        let oldPins = Set(linkRows.lazy.filter(\.pinRequested).map(\.inspection))
        let newPins = Set((items ?? []).lazy.filter(\.pinRequested).map(\.inspection))
        if items == nil || oldPins != newPins { offlineCheck.invalidate() }
        needsFreshInspections = false
        linkRows = items ?? []
        linkListingFailed = items == nil
        loadedLinks = true
    }

    @discardableResult
    func reloadLinks() -> Task<Void, Never>? {
        guard let store, let grant = try? session.permit() else { return nil }
        offlineCheck.invalidate()
        linksTask?.cancel()
        let ticket = UUID()
        linksTicket = ticket
        let previous = reusableLinks
        let work = Task { [weak self] in
            defer {
                if let self, self.linksTicket == ticket {
                    self.linksTask = nil
                    self.offlineCheck.listingFinished(in: self)
                }
            }
            do {
                let items = try await store.linkedItems(permit: grant, preservingInspectionsOf: previous)
                guard !Task.isCancelled, let self, self.linksTicket == ticket else { return }
                try self.session.validate(grant)
                self.publishLinks(items)
                self.reconcileSelection()
            } catch {
                guard !Task.isCancelled, let self, self.linksTicket == ticket,
                    (try? self.session.validate(grant)) != nil
                else { return }
                self.publishLinks(nil)
            }
        }
        linksTask = work
        return work
    }

    func contains(_ entry: RememberedLink) -> Bool {
        entry.lifetime.isCurrent && listedLinks.contains { $0.inspection == entry.inspection }
    }

    func contains(_ file: RememberedFile) -> Bool {
        // The lifetime identifies the catalog entry. It can be shared by two
        // windows, but the row's authority to open or inspect the file cannot.
        guard let grant = session.presentationPermit, file.isAuthorized(by: grant), file.lifetime.isCurrent
        else { return false }
        return listedFiles.contains {
            $0.lifetime === file.lifetime && $0.revision == file.revision && $0.name == file.name
        }
    }

    // Queue identities, never PDF buffers. Only one visible row per window
    // may hold a newly authenticated body while its first page renders.
    @ObservationIgnored private var previewTail: Task<Void, Never>?

    func schedulePreview(for document: RecentDocument, _ load: @escaping @MainActor () async -> Void)
        -> Task<Void, Never>
    {
        // A paused pin needs only its status. Never put that check behind a draw.
        if case .link(let entry) = document, !entry.mayNeedPreview { return Task { await load() } }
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
        let item = try await inspectListed(entry, grant: grant, in: store)
        guard contains(entry) else { throw ReadingError.stale }
        return item
    }

    // The batch already owns a snapshot of listed entries. Avoid searching
    // the whole catalog for each row, and still verify the default and lifetime.
    func inspectListed(_ entry: RememberedLink, grant: SessionPermit, in store: LibraryStore) async throws
        -> LibraryItem
    {
        guard entry.lifetime.isCurrent, recovery.state != .unavailable else { throw ReadingError.stale }
        let item = try await store.item(entry.id, permit: grant)
        try session.validate(grant)
        try Task.checkCancellation()
        guard item.revision == entry.revision, entry.lifetime.isCurrent, recovery.state != .unavailable
        else { throw ReadingError.stale }
        return item
    }

    @ObservationIgnored private var listing = UUID()

    private func publishFiles(_ items: [RememberedFile]?) {
        // Forget revokes only the affected lifetime. Keep the rest of an
        // in-flight listing, including rows this window has never seen.
        if let items { fileRows = items.filter(\.lifetime.isCurrent) }
        filesUnavailable = items == nil
        loadedFiles = true
    }

    init(session: WindowSession, store: LibraryStore?, recovery: WindowRecovery) {
        self.session = session
        self.store = store
        self.recovery = recovery
        if session.scope == .protected {
            lockBinding.library = self
            session.bindWindow(lockBinding)
        }
    }

    @ObservationIgnored private var recentWork: Task<Void, Never>?
    @ObservationIgnored private var moved = Set<UUID>()
    @ObservationIgnored private var pendingListings = Set<UUID>()

    // A one-row update cannot supersede a whole list without losing other
    // changes. Replace a pending read with a newer listing in that case.
    private func hasPendingListing(for document: RecentDocument) -> Bool {
        switch document {
        case .file: pendingListings.contains(listing)
        case .link: linksTask != nil || pendingListings.contains(linksTicket)
        }
    }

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
                if pending.count == 1, let first = self.recents.first, pending.contains(first.id),
                    !self.hasPendingListing(for: first)
                {
                    await self.refreshPosition(of: first)
                } else {
                    await self.loadRecentFiles(preservingInspections: true)
                }
            } while !self.moved.isEmpty
        }
    }

    private func refreshPosition(of first: RecentDocument) async {
        guard let store else { return }
        do {
            switch first {
            case .link(let entry):
                let ticket = linksTicket
                let updated = try await store.updatingPosition(of: entry)
                guard !Task.isCancelled, linksTicket == ticket, entry.lifetime.isCurrent,
                    linkedItems.first?.inspection == entry.inspection
                else { return }
                linkRows[0] = updated
            case .file(let entry):
                let ticket = listing
                let updated = try await store.updatingPosition(of: entry)
                guard !Task.isCancelled, listing == ticket, entry.lifetime.isCurrent,
                    localItems.first?.id == entry.id
                else { return }
                fileRows[0] = updated
            }
        } catch {
            if !Task.isCancelled { await loadRecentFiles(preservingInspections: true) }
        }
    }

    func loadRecentFiles(
        preservingInspections: Bool = false,
        beforePublication: (@MainActor () async throws -> Void)? = nil
    ) async rethrows {
        guard let grant = try? session.permit(), let store else { return }
        let ticket = UUID()
        pendingListings.insert(ticket)
        defer {
            pendingListings.remove(ticket)
            if linksTicket == ticket { offlineCheck.listingFinished(in: self) }
        }
        listing = ticket
        if !preservingInspections {
            offlineCheck.invalidate()
            needsFreshInspections = true
        }
        linksTask?.cancel()
        linksTask = nil
        linksTicket = ticket
        let files = try? await store.localItems(permit: grant)
        guard !Task.isCancelled, (try? session.validate(grant)) != nil else { return }
        let links = try? await store.linkedItems(permit: grant, preservingInspectionsOf: reusableLinks)
        // A suspension here can race with removal or reauthorization.
        // The observer receives no metadata and cannot skip validation.
        try await beforePublication?()
        guard !Task.isCancelled, (try? session.validate(grant)) != nil else { return }
        // Publish the completed listings in the same main-actor turn.
        // A newer catalog read or publisher event owns its own list.
        if linksTicket == ticket { publishLinks(links) }
        if listing == ticket { publishFiles(files) }
        reconcileSelection()
    }

    func refreshFiles() async throws {
        let grant = try session.permit()
        guard let store else { return }
        let ticket = UUID()
        pendingListings.insert(ticket)
        defer { pendingListings.remove(ticket) }
        listing = ticket
        let items: [RememberedFile]
        do {
            items = try await store.localItems(permit: grant)
        } catch {
            if listing == ticket, !Task.isCancelled, (try? session.validate(grant)) != nil {
                publishFiles(nil)
            }
            throw error
        }
        try session.validate(grant)
        try Task.checkCancellation()
        if listing == ticket {
            publishFiles(items)
            reconcileSelection()
        }
    }

    func forgotLink(_ document: UUID) {
        offlineCheck.invalidate()
        linksTask?.cancel()
        linksTask = nil
        linksTicket = UUID()
        linkRows.removeAll { $0.id == document }
        reconcileSelection()
    }

    func forgotFile(_ document: UUID) {
        fileRows.removeAll { $0.id == document }
        reconcileSelection()
    }

    func clear() {
        offlineCheck.clear()
        loadedFiles = false
        loadedLinks = false
        query = ""
        source = .all
        order = .lastRead
        selection = nil
        previewTail?.cancel()
        previewTail = nil
        recentWork?.cancel()
        recentWork = nil
        moved.removeAll()
        pendingListings.removeAll()
        linksTask?.cancel()
        linksTask = nil
        linksTicket = UUID()
        needsFreshInspections = false
        linkRows = []
        linkListingFailed = false
        filesUnavailable = false
        listing = UUID()
        fileRows = []
    }
}
