import Foundation
import Observation
import UnboundCore
import UniformTypeIdentifiers

@MainActor @Observable
public final class ReaderWindow: ReadingSurface {
    public let display: ReadingPresentation
    public let recovery: WindowRecovery
    public let removal: FileRemoval
    public let changes: LocalReview
    public let link: WindowLink
    public let versions: LinkReview
    public let finder: WindowFind
    public let zoom: WindowZoom
    public let pages: WindowContents
    public let bookmarks: WindowBookmarks
    public var session: WindowSession { display.session }
    // The alarm can be late. Keep the actual draft for revocation and cleanup,
    // even after its panel has stopped participating in presentation.
    private var addressEntry: LinkDraft?
    public var linkDraft: LinkDraft? {
        guard let addressEntry, session.canPresentMetadata else { return nil }
        return addressEntry
    }
    private var openingProgress: TransferProgress?
    private var openingPublisher: String?
    public private(set) var transfer: TransferProgress? {
        get { session.canPresentMetadata ? openingProgress : nil }
        set { openingProgress = newValue }
    }
    public private(set) var openingHost: String? {
        get { session.canPresentMetadata ? openingPublisher : nil }
        set { openingPublisher = newValue }
    }
    // The request can outlive its progress bar while the installed page is prepared.
    private var openingGrant: SessionPermit?
    public var isOpening: Bool { openingGrant != nil && session.canPresentMetadata }
    public var openingDecisionID: some Hashable { isOpening ? request : nil }

    public var openingCancellation: (@MainActor () -> Void)? {
        guard isOpening, let id = request, let grant = openingGrant else { return nil }
        return { [weak self] in
            // A retained button must not even run the idle check on a later request.
            guard let self, self.request == id, self.openingGrant === grant,
                (try? self.session.validate(grant)) != nil
            else { return }
            self.cancelOpen()
        }
    }

    private var dropTargeted = false
    public var showsDropTarget: Bool {
        get { dropTargeted && session.canPresentMetadata }
        set { dropTargeted = newValue && session.canPresentMetadata }
    }
    private struct ReportedProblem {
        var id = UUID()
        let problem: ReaderProblem
        var download: ListingLifetime?
        var restoreGrant: SessionPermit?
    }

    private var reportedProblem: ReportedProblem?
    public private(set) var problem: ReaderProblem? {
        get { withholdingReview ? nil : reportedProblem?.problem }
        set { reportedProblem = newValue.map { ReportedProblem(problem: $0) } }
    }
    public var dimOriginal: Bool { preferences.dimOriginal }
    private var retrySource: ReaderRequest?
    private var blockedOnSave: Bool {
        problem == .progress || problem == .bookmark || problem == .linkSettings
    }
    private var canRetryLookup: Bool {
        guard let grant = reportedProblem?.restoreGrant else { return false }
        return session.installedOpening == nil && session.presentationPermit === grant
    }
    public var canRetry: Bool {
        !withholdingReview && !recoveryCovered && savedOnline == nil
            && (retrySource != nil || blockedOnSave || canRetryLookup)
    }
    private var recoveryCovered: Bool { libraryID != nil || linkDraft != nil }
    public var bookmarkDestinationForgotten: Bool { problem == .bookmark && retrySource == nil }

    private let preferences: ReaderPreferences

    public let library: WindowLibrary
    public let management: LibraryManagement
    public let storage: LibraryStorage
    public var localItems: [RememberedFile] { library.localItems }
    // Hide activity at expiry. Opening and shutdown still await the registration itself.
    public var isRemembering: Bool { registration != nil && session.canPresentMetadata }
    private var pendingRemember: (id: UUID, opening: UUID, grant: SessionPermit)?
    private var confirmRemember: Bool { rememberPrompt != nil }
    public var filesUnavailable: Bool { library.filesUnavailable }
    public private(set) var removedDestination = false

    public var canPresentFilePanel: Bool {
        guard session.canPresentMetadata, openingGrant == nil, bookmarks.id == nil, versions.previousID == nil
        else {
            return false
        }
        return session.scope == .ordinary || display.isFocused()
    }

    public func checkFocus(_ isFocused: @escaping @MainActor () -> Bool) {
        display.isFocused = isFocused
    }

    private var libraryPanel: UUID? {
        didSet { if libraryPanel == nil { library.offlineCheck.clear() } }
    }
    public var libraryID: UUID? {
        guard let libraryPanel, session.canPresentMetadata else { return nil }
        return libraryPanel
    }

    private var reviewingBehindLibrary: Bool { libraryID != nil && reviewingLink != nil }

    @discardableResult
    public func manageLink(_ entry: RememberedLink, from token: UUID) -> UUID? {
        guard libraryID == token, storage.id == nil, removal.prompt == nil else { return nil }
        guard let selection = management.begin(entry) else { return nil }
        storage.appear()
        return selection
    }

    @discardableResult
    public func manageStorage(from token: UUID) -> UUID? {
        guard libraryID == token, management.id == nil, removal.prompt == nil else { return nil }
        return storage.open()
    }

    public var canShowLibrary: Bool {
        session.canPresentMetadata && store != nil && libraryID == nil && linkDraft == nil
            && versions.previousID == nil && bookmarks.id == nil && !bookmarks.hasPendingWrites
            && openingGrant == nil && registration == nil && savedChange == nil
            && removal.prompt == nil && !pages.isPresented
    }

    public func showLibrary() {
        guard (try? session.permit()) != nil, canShowLibrary else { return }
        finder.dismiss()
        reportedProblem?.id = UUID()
        libraryPanel = UUID()
    }

    /// A button retained by AppKit from a previous presentation must not
    /// operate on the next unlocked view, even in the same window.
    @discardableResult
    public func dismissLibrary(_ token: UUID) -> Bool {
        guard libraryID == token, management.id == nil, storage.id == nil, removal.prompt == nil,
            (try? session.permit()) != nil
        else { return false }
        storage.clear()
        // A peer can offer an update while the Library covers the reader.
        // Its availability timer starts only when the review becomes visible.
        if reviewedUpdate?.offlineLifetime == 0 { reinspectSavedAvailability() }
        libraryPanel = nil
        return true
    }

    public func checkLibrary() async {
        guard let grant = try? session.permit() else { return }
        await recovery.check()
        guard !Task.isCancelled, (try? session.validate(grant)) != nil else { return }
        await loadRecentFiles()
    }

    public func loadRecentFiles() async {
        await library.loadRecentFiles()
    }

    // Reopening the same file also replaces the actions offered by the toolbar.
    public var fileControlsID: some Hashable {
        display.reading?.origin == .local ? session.installedOpening : nil
    }

    public var canRemember: Bool {
        store != nil && linkDraft == nil && display.reading?.origin == .local
            && (bookmarks.id == nil || bookmarks.state == .remembering)
            && display.progress.status == .inactive
            && registration == nil && !isOpening && !confirmRemember
    }

    /// Original can already show a new passage while progress still describes
    /// the previous save. Keep failures actionable even during that mapping.
    public var filePositionStatus: WindowProgress.Status {
        let status = display.progress.status
        return status == .saved && display.hasPendingOriginalPosition ? .saving : status
    }

    @ObservationIgnored private let store: LibraryStore?
    private var registration: Task<Void, Never>?

    @ObservationIgnored private let client: LinkedLibrary?

    public convenience init(session: WindowSession, defaults: UserDefaults? = nil, store: LibraryStore? = nil)
    {
        self.init(session: session, defaults: defaults, client: store.map { LinkedLibrary(store: $0) })
    }

    package init(session: WindowSession, defaults: UserDefaults? = nil, client: LinkedLibrary?) {
        self.client = client
        let store = client?.store
        self.store = store
        recovery = WindowRecovery(session: session, store: store)
        library = WindowLibrary(session: session, store: store, recovery: recovery)
        management = LibraryManagement(library: library)
        storage = LibraryStorage(library: library)
        removal = FileRemoval(session: session, store: store)
        display = ReadingPresentation(session: session)
        link = WindowLink(display: display, client: client)
        versions = LinkReview(link: link, display: display, store: store)
        changes = LocalReview(session: session, files: files)
        finder = WindowFind(display: display)
        zoom = WindowZoom(session: session)
        pages = WindowContents(display: display, finder: finder)
        bookmarks = WindowBookmarks(display: display, store: store)
        preferences = ReaderPreferences(display: display, defaults: defaults)
        session.bindWindow(self)
        store?.changes.observe(self)
    }

    public func historyAction(_ direction: HistoryDirection) -> (@MainActor () async throws -> Void)? {
        guard let opening = session.installedOpening, display.canNavigate(direction) else { return nil }
        return { [weak self] in
            guard let self, self.session.installedOpening == opening,
                self.display.canNavigate(direction), !self.pages.isPresented
            else { throw ReadingError.stale }
            self.finder.dismiss()
            do {
                try await self.display.navigate(direction)
            } catch ReadingError.invalidPosition {
                // An outstanding PDFKit turn can land on the last available entry.
                throw ReadingError.stale
            }
        }
    }

    public func setStyle(_ style: ReaderStyle) throws {
        try preferences.setStyle(style)
    }

    public func setDimming(_ value: Bool) throws {
        try preferences.setDimming(value)
    }

    @ObservationIgnored private let files = LocalFiles()
    @ObservationIgnored private var filePanel: UUID?
    @ObservationIgnored private var request: UUID?
    @ObservationIgnored private var pendingLocalDocument: UUID?
    @ObservationIgnored private var priorOpening: UUID?
    @ObservationIgnored private var deferred: (id: UUID, selection: ReaderRequest?)?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var provider: Progress?

    public var canReceiveDrop: Bool {
        session.canPresentMetadata && bookmarks.id == nil && versions.previousID == nil
            && linkDraft == nil && libraryID == nil && savedChange == nil && removal.prompt == nil
            && !confirmRemember && !pages.isPresented
    }

    public func acceptFileDrop(_ providers: [NSItemProvider]) -> Bool {
        showsDropTarget = false
        // A drop can arrive after the deadline, before the idle alarm or a redraw.
        guard let grant = try? session.permit(), canReceiveDrop else { return false }
        guard providers.count == 1, let item = providers.first,
            item.hasItemConformingToTypeIdentifier(UTType.url.identifier)
        else {
            dismissProblem()
            problem = .drop
            return false
        }
        // Finder supplies both types. Keep its file grant, and never turn a
        // browser's public.url representation into a request to read a file.
        let expectsFile = item.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        return receive(grant: grant, failure: .drop) { reply in
            OfferedSource.readDrop(from: item, expectsFile: expectsFile, reply: reply)
        }
    }

    /// Called only by the welcome view's Paste command. A file representation
    /// on the clipboard never becomes permission to open a local document.
    @discardableResult
    public func pasteLink(_ providers: [NSItemProvider]) -> Bool {
        guard display.reading == nil, allowsLinkEntry, let grant = try? session.permit() else { return false }
        guard providers.count == 1, let item = providers.first,
            !item.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
            item.hasItemConformingToTypeIdentifier(UTType.url.identifier)
                || item.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
        else {
            dismissProblem()
            problem = .paste
            return false
        }
        return receive(grant: grant, failure: .paste) { reply in
            OfferedSource.readPaste(from: item, reply: reply)
        }
    }

    private func receive(
        grant: SessionPermit, failure: ReaderProblem,
        load: (@escaping @Sendable (OfferedSource?) -> Void) -> Progress
    ) -> Bool {
        guard interruptOpen() else { return false }
        dismissProblem()
        let id = UUID()
        management.clear()
        storage.clear()
        libraryPanel = nil
        request = id
        priorOpening = session.installedOpening
        openingGrant = grant
        provider = load { [weak self] value in
            Task { @MainActor in
                guard let self, self.request == id else { return }
                self.provider = nil
                self.cancelOpen()
                guard (try? self.session.validate(grant)) != nil, self.canReceiveDrop else { return }
                switch value {
                case .file(let url): self.openFile(url)
                case .address(let text):
                    if self.enterLink(text) == nil { self.problem = failure }
                case nil: self.problem = failure
                }
            }
        }
        job = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self, self.request == id else { return }
            self.cancelOpen()
            if (try? self.session.validate(grant)) != nil { self.problem = failure }
        }
        return true
    }

    @discardableResult
    public func openFile(_ file: URL) -> Task<Void, Never> {
        open(.file(file))
    }

    // The sheet can outlive a recovery question or a newer open that was
    // itself cancelled. One selection belongs to this visit and location.
    public func filePanelSelection(relinking document: UUID?, authorizedBy permit: SessionPermit)
        -> @MainActor (URL?) -> Task<Void, Never>?
    {
        let panel = UUID()
        filePanel = panel
        let opening = session.installedOpening
        let decision = reportedProblem?.id
        let target = document == nil ? nil : locateRequest
        return { [weak self] url in
            guard let self, self.filePanel == panel else { return nil }
            self.filePanel = nil
            guard let url, self.session.installedOpening == opening, self.openingGrant == nil,
                self.reportedProblem?.id == decision, (try? self.session.validate(permit)) != nil
            else { return nil }
            if let document {
                guard let target, target.document == document, let active = self.locateRequest,
                    target == active
                else { return nil }
                return self.relink(document, to: url)
            }
            return self.openFile(url)
        }
    }

    public var canEnterLink: Bool { session.canPresentMetadata && allowsLinkEntry }

    private var allowsLinkEntry: Bool {
        client != nil && linkDraft == nil && versions.previousID == nil && bookmarks.id == nil
            && !bookmarks.hasPendingWrites && !isOpening && !isRemembering
            && !confirmRemember
            && libraryID == nil && savedChange == nil && removal.prompt == nil && !pages.isPresented
    }

    @discardableResult
    public func enterLink(_ text: String = "") -> LinkDraft? {
        // LinkDraft acquires the command's permit even if the idle alarm is late.
        guard allowsLinkEntry, let draft = try? LinkDraft(in: session, text: text) else { return nil }
        finder.dismiss()
        // Keep the explanation for Cancel, but retire the buttons underneath the editor.
        reportedProblem?.id = UUID()
        addressEntry = draft
        return draft
    }

    public func dismissLink(_ draft: LinkDraft) {
        guard addressEntry === draft else { return }
        addressEntry = nil
        draft.clearReading()
    }

    @discardableResult
    public func submitLink(_ draft: LinkDraft) -> Task<Void, Never>? {
        guard addressEntry === draft, let input = try? draft.submit() else { return nil }
        addressEntry = nil
        return open(.publisher(input))
    }

    public func refreshFiles() async throws {
        try await library.refreshFiles()
    }

    // Both the toolbar and the File menu can outlive the displayed opening.
    // Acquire the permit on activation, never while building the controls.
    public var rememberAction: (@MainActor () -> Void)? {
        guard canRemember, let opening = session.installedOpening else { return nil }
        return { [weak self] in
            guard let self, self.session.installedOpening == opening, self.canRemember,
                let grant = try? self.session.permit()
            else { return }
            self.pendingRemember = (UUID(), opening, grant)
        }
    }

    public var rememberPrompt: UUID? {
        guard let pendingRemember, pendingRemember.opening == session.installedOpening,
            (try? pendingRemember.grant.check()) != nil
        else { return nil }
        return pendingRemember.id
    }

    public func dismissRemember(_ token: UUID) {
        guard rememberPrompt == token else { return }
        pendingRemember = nil
    }

    @discardableResult
    public func remember(from token: UUID) -> Task<Void, Never>? {
        guard rememberPrompt == token, let consent = pendingRemember,
            (try? session.validate(consent.grant)) != nil
        else { return nil }
        pendingRemember = nil
        return remember()
    }

    @discardableResult
    public func remember() -> Task<Void, Never>? {
        guard canRemember, let store, let grant = try? session.permit() else { return nil }
        if problem != .bookmark { dismissProblem() }
        let request: LocalRegistration
        do {
            request = try display.prepareRegistration(in: store)
        } catch {
            if (try? session.validate(grant)) != nil, problem != .bookmark { problem = .retention }
            return nil
        }
        let work = Task { [weak self] in
            guard let self, (try? self.session.validate(grant)) != nil else { return }
            defer {
                if (try? self.session.validate(grant)) != nil { self.registration = nil }
            }
            do {
                try await self.display.register(request, using: self.files)
                try self.session.validate(grant)
                try await self.refreshFiles()
                if self.changes.offer != nil { self.changes.check() }
            } catch {
                if (try? self.session.validate(grant)) != nil, self.problem != .bookmark {
                    self.problem = .retention
                }
            }
        }
        registration = work
        return work
    }

    public var rememberedDocument: UUID? {
        display.reading?.origin == .local ? display.progress.document : nil
    }

    @discardableResult
    public func requestRemoval(_ document: UUID) -> Task<Void, Never>? {
        guard !isOpening || reviewingBehindLibrary, !isRemembering, management.id == nil,
            storage.id == nil, bookmarks.id == nil, !bookmarks.hasPendingWrites
        else { return nil }
        let item = localItems.first { $0.id == document }
        guard item != nil || rememberedDocument == document || relinkTarget == document else { return nil }
        return removal.request(document)
    }

    @discardableResult
    public func reopenLocal(_ id: UUID, restoring: Bool = false) -> Task<Void, Never> {
        open(.remembered(id, restoring: restoring))
    }

    func reopenLocal(_ row: RememberedFile) -> Task<Void, Never> {
        open(.selectedFile(row))
    }

    @discardableResult
    public func openEntry(_ entry: RememberedLink, from token: UUID? = nil) -> Task<Void, Never>? {
        openDocument(.link(entry), from: token)
    }

    @discardableResult
    public func openDocument(_ document: RecentDocument, from token: UUID? = nil) -> Task<Void, Never>? {
        // Continue Reading stays visible during an open. Let open(_:) supersede
        // a pending read or defer the choice until a committed view is installed.
        guard token == libraryID, !isRemembering, linkDraft == nil, removal.prompt == nil,
            token != nil || (savedChange == nil && display.reading == nil),
            (try? session.permit()) != nil
        else { return nil }
        let request: ReaderRequest
        switch document {
        case .file(let saved):
            guard library.contains(saved) else { return nil }
            request = .selectedFile(saved)
        case .link(let entry):
            guard library.contains(entry) else { return nil }
            // Resume the default passage locally. If validation is required,
            // show the host and wait for an explicit Reconnect.
            request = .linked(SavedTarget(entry))
        }
        if let token {
            // A local reinspection behind the Library yields to an explicit selection.
            guard !isOpening || reviewingBehindLibrary,
                browse(.select(document.id), from: token), dismissLibrary(token)
            else { return nil }
        }
        return open(request)
    }

    private var recoveryPublisher: String?
    public private(set) var reconnectHost: String? {
        get { withholdingReview ? nil : recoveryPublisher }
        set { recoveryPublisher = newValue }
    }

    /// Identify the exact publisher decision in the recovery bar. Several
    /// saved documents can have the same title, host or both.
    public var publisherRecoveryDocument: UUID? {
        guard reconnectHost != nil, problem != nil, savedChange == nil else { return nil }
        if let savedOnline { return savedOnline.document }
        switch retrySource {
        case .linked(let target, .reconnect): return target.document
        case .online(let offer, _): return offer.document
        default: return nil
        }
    }

    public func manageRecovery(_ entry: RememberedLink) {
        guard libraryID == nil, display.reading == nil, entry.id == publisherRecoveryDocument,
            library.contains(entry)
        else { return }
        showLibrary()
        if let libraryID { manageLink(entry, from: libraryID) }
    }

    @discardableResult
    public func reopenLinked(_ id: UUID) -> Task<Void, Never>? {
        reopenLinked(SavedTarget(id, restoring: false))
    }

    func reopenLinked(_ target: SavedTarget) -> Task<Void, Never>? {
        guard store != nil, !isOpening, !isRemembering, linkDraft == nil, savedChange == nil,
            removal.prompt == nil, (try? session.permit()) != nil
        else { return nil }
        return open(.linked(target, access: .selected))
    }

    public private(set) var savedLaterFailed = false
    public var isPostponing: Bool { postponement != nil }
    private var postponement: Task<Void, Never>?
    @discardableResult
    public func postponeSavedUpdate(_ update: SavedUpdate) -> Task<Void, Never>? {
        guard libraryID == nil, savedUpdate?.inspection == update.inspection,
            !update.isDeferred, !update.isPreviousVersion,
            !isPostponing, !isOpening, let grant = try? session.permit()
        else { return nil }
        savedLaterFailed = false
        let work = Task { [weak self, session] in
            var failure: Error?
            do {
                try Task.checkCancellation()
                try await session.later(update)
            } catch {
                failure = error
            }
            guard let self, (try? session.validate(grant)) != nil,
                self.savedUpdate?.inspection == update.inspection
            else { return }
            self.postponement = nil
            if (failure as? ReadingError) == .stale {
                self.dismissProblem()
                self.problem = .publisher(.changed)
                self.retrySource = .linked(SavedTarget(update))
            } else if failure != nil {
                self.savedLaterFailed = true
            } else {
                self.dismissProblem()
            }
        }
        postponement = work
        return work
    }

    public func cancelSavedUpdate(_ update: SavedUpdate) {
        guard savedUpdate?.inspection == update.inspection, !isPostponing else { return }
        dismissProblem()
    }

    // A publisher can withdraw storage permission while the panel is open.
    // The active revision can also remain eligible when a newer one is online only.
    public var allowsBookmarksOnDisplayedVersion: Bool {
        guard let reading = display.reading else { return false }
        switch reading.origin {
        case .local: return true
        case .onlineOnly: return false
        case .linked:
            // A withdrawn inspection is not the same as the first page
            // becoming usable before the integrity scan has finished.
            guard link.allowsBookmarkStorage else { return false }
            guard let item = link.item else { return display.progress.document == reading.document }
            return item.revision == reading.revision && item.reuse != .onlineOnly
        }
    }

    private var acceptsBookmarkCommand: Bool {
        // Both the shortcut and the panel can capture the current anchor.
        guard store != nil, allowsBookmarksOnDisplayedVersion, !display.hasPendingOriginalPosition,
            bookmarks.id == nil, !bookmarks.hasPendingWrites, !isRemembering,
            !needsLinkRetry, problem == nil, versions.previousID == nil, libraryID == nil,
            savedChange == nil, linkDraft == nil, !pages.isPresented, !confirmRemember,
            removal.prompt == nil, session.canEditBookmarks
        else { return false }
        return true
    }

    public var canShowBookmarks: Bool { !isOpening && acceptsBookmarkCommand }

    // Only quick edits on the displayed, already remembered version can
    // proceed during inspection. Never bring up a consent sheet over an open.
    public var canAddBookmark: Bool {
        acceptsBookmarkCommand
            && (!isOpening || (display.progress.document != nil && session.installedOpening == priorOpening))
    }

    @discardableResult public func showBookmarks() -> Task<Void, Never>? {
        guard canShowBookmarks else { return nil }
        finder.dismiss()
        return bookmarks.begin(adding: false)
    }

    @discardableResult public func addBookmark() -> Task<Void, Never>? {
        guard canAddBookmark else { return nil }
        // A pending Find must not move the page under the consent prompt.
        // Quick adds on a remembered document capture synchronously.
        let work = bookmarks.begin(adding: true)
        if bookmarks.id != nil { finder.dismiss() }
        return work
    }

    @discardableResult public func rememberAndBookmark(from token: UUID) -> Task<Void, Never>? {
        bookmarks.remember(from: token) { remember() }
    }

    private func retryBookmark(_ token: UUID) -> Task<Void, Never>? {
        if bookmarks.state == .failed(.remember) { return rememberAndBookmark(from: token) }
        return bookmarks.retry(from: token)
    }

    public var canShowPreviousVersions: Bool {
        guard bookmarks.id == nil, !bookmarks.hasPendingWrites, !isOpening, !isRemembering, !needsLinkRetry,
            problem == nil, libraryID == nil, savedChange == nil, linkDraft == nil, !pages.isPresented,
            !confirmRemember, removal.prompt == nil
        else { return false }
        return versions.canBeginPrevious
    }

    @discardableResult public func showPreviousVersions() -> UUID? {
        guard canShowPreviousVersions, let token = versions.beginPrevious() else { return nil }
        finder.dismiss()
        return token
    }

    @discardableResult public func returnToVersion(
        _ choice: RevisionChoice, from token: UUID, resolution: RevisionResolution = .automatic
    ) -> Task<Void, Never>? {
        guard !isOpening, !isRemembering, !needsLinkRetry, problem == nil, libraryID == nil,
            linkDraft == nil, savedChange == nil,
            let source = versions.returnRequest(choice, token: token, resolution: resolution)
        else { return nil }
        return open(source)
    }

    private var reviewedOnline: OnlineUpdate?
    public private(set) var savedOnline: OnlineUpdate? {
        get { withholdingReview ? nil : reviewedOnline }
        set { reviewedOnline = newValue }
    }
    @discardableResult public func acceptOnline(_ offer: OnlineUpdate) -> Task<Void, Never>? {
        guard !isOpening, !isRemembering, !needsLinkRetry, linkDraft == nil, libraryID == nil,
            savedChange == nil || savedUpdate?.isPreviousVersion == true,
            versions.previousID == nil, offer.host != nil, (try? session.permit()) != nil
        else { return nil }
        if savedOnline?.id == offer.id, case .linked(let target, _) = retrySource {
            return open(.online(offer, restoring: target.restoring))
        }
        guard problem == nil, link.onlineUpdate?.id == offer.id, !link.isChecking,
            !link.isSavingSetting, !versions.isDeferring
        else { return nil }
        return open(.online(offer, restoring: nil))
    }

    // Keep the ticket for cancellation and reinspection, but withdraw the
    // entire prompt and its actions as soon as either copy is restricted.
    // A pending Later write owns its own completion and recovery controls.
    private var reviewedUpdate: SavedUpdate?
    private var withholdingReview: Bool {
        !session.canPresentMetadata
            || savedOffer?.isCurrent == false
            || reportedProblem?.download?.isCurrent == false
            || (!isPostponing && !savedLaterFailed && reviewedUpdate?.isCurrent == false)
    }
    public private(set) var savedUpdate: SavedUpdate? {
        get { withholdingReview ? nil : reviewedUpdate }
        set { reviewedUpdate = newValue }
    }
    private struct SavedReview {
        let target: SavedTarget
        var validating = false
        var failedReconnect: LinkRecovery.FailedReconnect?
    }

    @ObservationIgnored private var failedReconnect: LinkRecovery.FailedReconnect?
    @ObservationIgnored private var reviewingLink: SavedReview?

    private var savedReviewTarget: SavedReview? {
        if let savedUpdate = reviewedUpdate {
            return SavedReview(target: SavedTarget(savedUpdate), failedReconnect: failedReconnect)
        }
        // A peer may restore offline access without creating an update.
        // Recheck the saved target locally, keeping other publisher errors
        // and any unfinished write attached to their original retry.
        if case .linked(let target, let access) = retrySource,
            savedOnline != nil || problem == .savedAccessChanged
                || (access == .reconnect && problem == .publisher(.restricted))
        {
            return SavedReview(target: target)
        }
        return reviewingLink
    }

    /// An opaque trigger for the scene. The panel can disappear at the deadline
    /// while this inspection still needs to discover the next eligible choice.
    public var savedAvailabilityID: UUID? {
        guard libraryID == nil, !isPostponing, !savedLaterFailed, session.canPresentMetadata else {
            return nil
        }
        return reviewedUpdate?.inspection
    }

    public func monitorSavedAvailability() async {
        await monitorSavedAvailability { try await Task.sleep(for: .seconds($0)) }
    }

    package func monitorSavedAvailability(wait: @Sendable (TimeInterval) async throws -> Void) async {
        // Inspect the retained ticket even when the expired action is hidden.
        // Recheck the latest inspection and its clock after each wake.
        while !Task.isCancelled, savedAvailabilityID != nil, let update = reviewedUpdate,
            let remaining = update.offlineLifetime
        {
            if remaining > 0 {
                do { try await wait(min(86_400, remaining)) } catch { return }
                continue
            }
            await reinspectSavedAvailability()?.value
            return
        }
    }

    /// Withdraw the old actions before inspecting the catalog. An expiring
    /// update or previous version can uncover a different offline copy.
    @discardableResult
    public func reinspectSavedAvailability() -> Task<Void, Never>? {
        guard let review = savedReviewTarget, !review.validating, !isPostponing, !savedLaterFailed,
            (try? session.permit()) != nil, interruptOpen()
        else { return nil }
        // Keep the identity through the asynchronous lookup. Another policy
        // change can restart it, and removal must still cancel it.
        reviewingLink = review
        return startOpening(.linked(review.target), reviewOnly: true)
    }

    @discardableResult public func reconnectInstead(of update: SavedUpdate) -> Task<Void, Never>? {
        guard savedUpdate?.inspection == update.inspection, update.isPreviousVersion, !isOpening,
            case .available = savedChange, (try? session.permit()) != nil
        else { return nil }
        return retry()
    }

    public private(set) var savedPageUnavailable = false
    @discardableResult
    public func acceptSavedUpdate(
        _ update: SavedUpdate, resolution: RevisionResolution = .automatic
    ) -> Task<Void, Never>? {
        guard libraryID == nil, let review = reviewedUpdate, !isOpening, !isRemembering,
            !isPostponing, !savedLaterFailed, (try? session.permit()) != nil
        else { return nil }
        guard review.isCurrent else {
            // A click can already be in flight when the rollback expires.
            // Explain that loss without opening or authorizing a request.
            if review.inspection == update.inspection, review.isPreviousVersion,
                review.isListed, review.offlineLifetime == 0
            {
                dismissProblem()
                problem = .previousVersion
                retrySource = .linked(SavedTarget(review))
            }
            return nil
        }
        if review.inspection != update.inspection {
            guard review.previousVersion?.inspection == update.inspection,
                savedChange == .available || savedChange == .superseded
            else { return nil }
        }
        switch (savedChange, resolution) {
        case (.available, .automatic), (.superseded, .automatic), (.choose, .beginning): break
        case (.some, .previousPosition):
            guard update.isPreviousVersion, update.hasPreviousPosition else { return nil }
        case (.choose, .samePage)
        where !update.hasTextContext && update.savedPage != nil && !savedPageUnavailable: break
        case (.choose(.ambiguous(let points)), .match(let point)) where points.contains(point): break
        case (.choose(.missing(let section)), .match(let point)) where point == section: break
        default: return nil
        }
        // Transfer this open ticket to the request before dismissing the panel.
        savedUpdate = nil
        return open(.savedRevision(update, resolution))
    }

    private var reviewNotice: SavedChangeNotice?
    public private(set) var savedChange: SavedChangeNotice? {
        get { withholdingReview ? nil : reviewNotice }
        set { reviewNotice = newValue }
    }
    private var savedOffer: LocalReplacement?

    @discardableResult
    public func acceptSavedChange(_ resolution: RevisionResolution = .automatic) -> Task<Void, Never>? {
        guard let savedOffer, savedOffer.isCurrent, session.canPresentMetadata, let retrySource,
            !isOpening, !isRemembering
        else { return nil }
        self.savedOffer = nil
        return open(.accepting(savedOffer, from: retrySource, resolution: resolution))
    }

    // A selected copy may replace only the access that led to this recovery.
    // Never adopt a peer's newer grant while the picker is open or on correction.
    private var locateRequest: (document: UUID, restoring: Bool, generation: UUID)? {
        guard session.canPresentMetadata, savedOffer?.isCurrent != false else { return nil }
        if let savedOffer, let location = savedOffer.savedLocation {
            return (savedOffer.document, location.restoring, location.generation)
        }
        if case .remembered(let id, let restoring, let access) = retrySource,
            let generation = access.generation, problem != nil, !blockedOnSave
        {
            return (id, restoring, generation)
        }
        guard problem == nil, changes.notice == .moved || changes.notice == .removed,
            let document = display.progress.document, let generation = session.installedFileGeneration
        else { return nil }
        return (document, true, generation)
    }

    public var relinkTarget: UUID? { locateRequest?.document }

    @discardableResult
    public func relink(_ document: UUID, to file: URL) -> Task<Void, Never>? {
        guard let target = locateRequest, target.document == document else { return nil }
        return open(
            .remembered(
                document, restoring: target.restoring, access: .locate(file, expecting: target.generation)))
    }

    @discardableResult
    public func restoreWindow(_ id: UUID) -> Task<Void, Never>? {
        guard session.id == id, (try? session.permit()) != nil, store != nil,
            !isOpening, display.reading == nil
        else { return nil }
        return open(nil)
    }

    private func previousSource() async throws -> ReaderRequest? {
        guard let store else { return nil }
        switch try await session.destination(in: store) {
        case .local(let id): return .remembered(id, restoring: true)
        case .linked(let id): return .linked(SavedTarget(id, restoring: true))
        case nil: return nil
        }
    }

    @discardableResult
    public func acceptChange(_ resolution: RevisionResolution = .automatic) -> Task<Void, Never>? {
        guard !isOpening, !isRemembering, let source = changes.request(resolution, in: display) else {
            return nil
        }
        return open(source)
    }

    @discardableResult
    public func acceptUpdate(
        _ choice: RevisionChoice, resolution: RevisionResolution = .automatic
    ) -> Task<Void, Never>? {
        guard !isOpening, !isRemembering, !needsLinkRetry, linkDraft == nil, libraryID == nil,
            savedChange == nil, let source = versions.request(choice, resolution: resolution)
        else { return nil }
        return open(source)
    }

    private func load(_ selection: ReaderRequest, identified: @escaping @MainActor (ReaderRequest) -> Void)
        async throws -> PassageMatch?
    {
        guard let id = request else { throw ReadingError.stale }
        let grant = try session.permit()
        var source = selection
        if case .publisher(let input) = source { openingHost = input.host }
        if case .online(let offer, _) = source { openingHost = offer.host }
        if case .linked(var target, let access) = source, let store {
            let current = try await store.publisherTarget(
                target.document, permit: grant, restoring: target.restoring ? session.id : nil)
            try session.validate(grant)
            guard request == id else { throw ReadingError.stale }
            if let generation = target.generation, generation != current.generation {
                throw ReadingError.stale
            }
            if let revision = target.revision, revision != current.revision { throw ReadingError.stale }
            target.generation = current.generation
            target.revision = current.revision
            source = .linked(target, access: access)
            identified(source)
            if access != .restore { openingHost = current.host }
        }
        if case .savedRevision(let offer, _) = source, let store {
            let host = try await store.publisherTarget(offer.document, permit: grant).host
            try session.validate(grant)
            guard request == id else { throw ReadingError.stale }
            openingHost = host
        }
        if case .replacement(let offer, _) = source, !changes.isCurrent(offer) {
            throw CancellationError()
        }
        if case .revision(let choice, _, let position, let focus) = source {
            // Navigation can cancel a queued answer without changing the publisher's offer.
            guard versions.isAt(position, focus: focus) else { throw CancellationError() }
            if choice.reuse == .connectionRequired { openingHost = link.host }
        }
        let outcome = try await source.load(
            in: session, files: files, client: client, tracking: display.progress.document != nil,
            identified: identified
        ) { [weak self] value in
            await self?.receive(value, for: id, grant: grant)
        }
        switch outcome {
        case .choose(let match): return match
        case .displayed(let retention):
            // A direct open can discover a storage failure. Only a fresh
            // listing can restore the other files and clear their retry.
            if case .file = source, retention == .unavailable { library.filesUnavailable = true }
            if retention == .remembered, let store {
                do {
                    try display.progress.begin(in: store)
                } catch is CancellationError {
                    // The new reading already replaced the old surfaces. Finish
                    // binding its progress even if the opening task was cancelled
                    // while preparing the private recovery marker.
                    guard let opening = session.installedOpening, opening != priorOpening else {
                        throw CancellationError()
                    }
                    try await Task { @MainActor in
                        try session.validate(grant)
                        guard request == id, session.installedOpening == opening else {
                            throw ReadingError.stale
                        }
                        try display.progress.begin(in: store)
                    }.value
                    try session.validate(grant)
                    guard session.installedOpening == opening else { throw ReadingError.stale }
                }
            }
            return nil
        }
    }

    private func receive(_ value: TransferProgress, for id: UUID, grant: SessionPermit) {
        guard request == id, (try? session.validate(grant)) != nil else { return }
        if case .receiving(let received, let total) = value,
            case .receiving(let prior, let known) = transfer, known == total,
            prior > 0, received > prior, received != total,
            received - prior < (total.map { max(1, $0 / 100) } ?? 256 * 1024)
        {
            return
        }
        transfer = value
    }

    /// With no explicit selection, resolve the saved destination only after
    /// reserving the request. New input supersedes a slow lookup.
    private func open(_ selection: ReaderRequest?) -> Task<Void, Never> {
        if bookmarks.id != nil {
            if bookmarks.hasPendingWrites, case .failed = bookmarks.state, let selection {
                problem = .bookmark
                retrySource = selection.original
            }
            return Task {}
        }
        if management.hasPendingWrites || storage.hasPendingWrites, let grant = try? session.permit() {
            return Task { [weak self, management, storage] in
                await management.finish()
                await storage.finish()
                guard let self, !Task.isCancelled, (try? self.session.validate(grant)) != nil else { return }
                await self.open(selection).value
            }
        }
        if let postponement, let grant = try? session.permit() {
            return Task { [weak self] in
                await postponement.value
                guard let self, !Task.isCancelled, (try? self.session.validate(grant)) != nil else { return }
                await self.open(selection).value
            }
        }
        guard !savedLaterFailed else { return Task {} }
        if let addressEntry { dismissLink(addressEntry) }
        if let review = versions.previousID { versions.dismissPrevious(review) }
        guard interruptOpen() else {
            // Complete the already committed view before replacing it. Keep
            // only the latest request and discard it immediately on lock.
            let id = UUID()
            deferred = (id, selection)
            return Task { [weak self, job] in
                await job?.value
                guard let self, let next = self.deferred, next.id == id else { return }
                self.deferred = nil
                guard !Task.isCancelled else { return }
                await self.open(next.selection).value
            }
        }
        return startOpening(selection)
    }

    private func startOpening(_ selection: ReaderRequest?, reviewOnly: Bool = false) -> Task<Void, Never> {
        dismissProblem()
        guard let grant = try? session.permit() else { return Task {} }
        let id = UUID()
        if !reviewOnly {
            management.clear()
            storage.clear()
            libraryPanel = nil
        }
        request = id
        pendingLocalDocument = selection?.localDocument
        if case .savedRevision(let offer, _) = selection {
            // Removal can race passage mapping after the bytes leave the store.
            // A foreground validation also announces its own publisher result.
            reviewingLink = SavedReview(
                target: SavedTarget(offer), validating: offer.reuse == .connectionRequired)
        }
        priorOpening = session.installedOpening
        openingGrant = grant
        let pendingUpdate = versions.pendingUpdate(for: selection)
        let work = Task { [weak self] in
            guard let self, self.request == id else { return }
            defer {
                if self.request == id {
                    self.job = nil
                    self.transfer = nil
                    self.openingHost = nil
                    self.request = nil
                    self.reviewingLink = nil
                    self.pendingLocalDocument = nil
                    self.openingGrant = nil
                }
            }
            if reviewOnly {
                // Reuse the local recovery path and its cancellation checks.
                // Neither a readable default nor an online update may open here.
                await self.recover(ReadingError.stale, from: selection, request: id, grant: grant)
                return
            }
            var destination = selection
            do {
                if let turn = pendingUpdate {
                    await self.display.waitForOriginalPosition()
                    guard self.request == id, !Task.isCancelled, let latest = self.display.reviewFocus,
                        latest.id == turn.focus,
                        let anchor = self.display.reading?.anchor, anchor.page == turn.page
                    else { return }
                    destination = .revision(turn.choice, .automatic, anchor, latest)
                }
                if destination == nil { destination = try await self.previousSource() }
                guard let source = destination, self.request == id else { return }
                self.pendingLocalDocument = source.localDocument
                if case .linked(let target, _) = source {
                    self.reviewingLink = SavedReview(target: target, validating: true)
                }
                await self.registration?.value
                guard self.request == id else { return }
                guard await self.bookmarks.finish() else { throw UnsavedBookmark() }
                guard self.request == id, self.bookmarks.id == nil else { return }
                if let file = source.webLocation {
                    // This grants access to the selected file. Contacting its
                    // publisher still requires confirmation in this window.
                    let link = try await self.files.webLocation(at: file, permit: grant)
                    guard self.request == id else { return }
                    try Task.checkCancellation()
                    try self.session.validate(grant)
                    self.openingGrant = nil
                    if self.enterLink(link.url.absoluteString) == nil {
                        self.problem = .webLocation
                        self.retrySource = source
                    }
                    return
                }
                try Task.checkCancellation()
                let settingsSaved = await self.finishLinkChoices()
                guard self.request == id else { return }
                if !settingsSaved {
                    self.problem = .linkSettings
                    self.retrySource = source.original
                    return
                }
                if case .replacement(let offer, .automatic) = source {
                    try await self.changes.finishPageTurn(for: offer)
                    guard self.request == id else { return }
                }
                let saved = await self.display.progress.flush()
                guard self.request == id else { return }
                try self.session.validate(grant)
                if saved == .failed {
                    self.problem = .progress
                    self.retrySource = source.original
                    return
                }
                let match = try await self.load(source) { identified in
                    guard self.request == id, (try? self.session.validate(grant)) != nil else { return }
                    if let target = identified.savedTarget {
                        self.reviewingLink = SavedReview(target: target, validating: true)
                    }
                    self.pendingLocalDocument = identified.localDocument
                    destination = identified
                }
                guard self.request == id else { return }
                if let match {
                    switch source {
                    case .replacement(let offer, _): self.changes.choose(match, for: offer)
                    case .revision(let choice, _, let position, let focus):
                        self.versions.choose(match, for: choice, position: position, focus: focus)
                    case .savedRevision(let offer, let resolution):
                        let current = try await self.session.savedPassageOffer(offer)
                        guard self.request == id else { return }
                        self.savedUpdate = current
                        if case .samePage = resolution { self.savedPageUnavailable = true }
                        self.savedChange = .choose(match)
                        self.reconnectHost = self.openingHost
                        self.problem = .publisher(.changed)
                    case .accepting(let offer, let original, _):
                        self.showChange(offer, from: original, notice: .choose(match))
                    default: self.problem = .unavailable
                    }
                    return
                }
                self.openingGrant = nil
                self.removedDestination = false
                let monitoring = self.monitorOpened(source)
                do {
                    if case .file = source, self.display.progress.status == .inactive {
                        try self.preferences.applyDefaults()
                    }
                    try await self.display.presentCurrent()
                } catch {
                    await monitoring.value
                    throw error
                }
                await monitoring.value
            } catch {
                guard self.request == id, self.pendingLocalDocument == destination?.localDocument,
                    (try? self.session.validate(grant)) != nil,
                    !(error is CancellationError)
                else { return }
                await self.recover(error, from: destination, request: id, grant: grant)
            }
        }
        job = work
        return work
    }

    /// A page turn or a newer request can end the opening job while it prepares
    /// nearby pages. The installed document still needs its monitoring.
    private func monitorOpened(_ source: ReaderRequest) -> Task<Void, Never> {
        link.attach(temporaryHost: openingHost, afterOpen: true)
        // The writer is excluded from retained-file notifications. Refresh
        // its row after either an open-time review or a live replacement.
        let changesFile =
            switch source {
            case .accepting, .replacement: true
            // A retry can finish an already committed Locate. Its original
            // menu item was retired before the outgoing position save failed.
            case .remembered(_, _, .saved(let expected)): expected != nil
            default: source.selection != nil
            }
        let changesLibrary = changesFile && display.progress.document != nil
        return Task { [weak self] in
            await self?.changes.attach()
            if changesLibrary { await self?.loadRecentFiles() }
        }
    }

    private func showChange(_ offer: LocalReplacement, from source: ReaderRequest, notice: SavedChangeNotice)
    {
        guard offer.isCurrent else {
            session.cancelOpen()
            problem = .savedAccessChanged
            return
        }
        savedOffer = offer
        savedChange = notice
        retrySource = source
        problem = .changed
    }

    private func recover(
        _ failure: Error, from source: ReaderRequest?, request id: UUID, grant: SessionPermit
    ) async {
        if failure is UnsavedProgress || failure is UnsavedBookmark {
            problem = failure is UnsavedBookmark ? .bookmark : .progress
            if let renewed = (failure as? UnsavedProgress)?.renewedAccess,
                case .remembered(let document, let restoring, _) = source
            {
                // Locate committed before the outgoing save failed. The reader
                // can dismiss this problem and retry just the position. Reload
                // the retired row when storage works, without replaying Locate.
                display.progress.refreshRelinkedFile = { [weak library] in
                    guard let library, (try? library.session.validate(grant)) != nil else { return }
                    try? await library.refreshFiles()
                }
                retrySource = .remembered(document, restoring: restoring, access: .saved(expecting: renewed))
            } else {
                retrySource = source?.original
            }
            return
        }
        if source?.webLocation != nil {
            problem = .webLocation
            retrySource = source
            return
        }
        if case .savedRevision(let offer, _) = source, offer.isPreviousVersion, isOpening {
            // Recover from the saved identity. A failed offline choice never
            // authorizes a request or substitution of a different version.
            session.cancelOpen()
            problem = .previousVersion
            retrySource = source?.original
            return
        }
        if case .online(_, nil) = source, isOpening, (failure as? ReadingError) == .stale {
            // A newly reusable response follows the normal update workflow.
            // Keep the old view in place, even when the new copy is ready.
            await link.inspect()?.value
            guard request == id, (try? session.validate(grant)) != nil else { return }
            if versions.update != nil { versions.superseded() }
            return
        }
        if case .revision(let choice, _, let position, let focus) = source, isOpening {
            await link.inspect()?.value
            guard request == id, (try? session.validate(grant)) != nil else { return }
            if choice.action == .rollback {
                problem = .previousVersion
                return
            }
            // Moving while the passage is being mapped withdraws the answer.
            // Report a changed offer only if the publisher or its reuse policy changed.
            if case ReadingError.stale = failure, let current = versions.update,
                current.id == choice.id, current.reuse == choice.reuse,
                !versions.isAt(position, focus: focus)
            {
                return
            }
            switch failure {
            case ReadingError.stale, ReadingError.restricted, ReadingError.invalidPosition:
                versions.superseded()
            default:
                problem = .publisher(PublisherProblem(failure))
                retrySource = source
            }
            return
        }
        if isOpening, let target = source?.savedTarget {
            reviewingLink = SavedReview(target: target, failedReconnect: reviewingLink?.failedReconnect)
        }
        if isOpening,
            let recovery = await source?.linkRecovery(
                failure, session: session, store: store, permit: grant, openingHost: openingHost,
                failedReconnect: reviewingLink?.failedReconnect)
        {
            // Forget can commit before a submitted address gets an identity,
            // or during recovery. Keep the saved edit and retire only the
            // superseded destination, even if the URL was registered again.
            if case .publisher(let input) = source, let store,
                !(await store.accepts(input, permit: grant))
            {
                if request == id { session.cancelOpen() }
                return
            }
            var download: ListingLifetime?
            if let target = recovery.retry.savedTarget, let generation = target.generation, let store {
                // Standalone prompts have no saved update ticket. Observe
                // removal before the final generation check so a commit
                // during that check also withdraws the prompt immediately.
                if recovery.offer == nil {
                    download = store.changes.downloadLifetime(for: target.document)
                }
                // A second store can remove a link without notifying this window.
                if await store.removed(target.document, since: generation, permit: grant) {
                    if request == id { session.cancelOpen() }
                    return
                }
            }
            guard request == id, (try? session.validate(grant)) != nil else { return }
            reconnectHost = recovery.host
            reportedProblem = ReportedProblem(problem: recovery.problem, download: download)
            failedReconnect = recovery.failedReconnect
            savedOnline = recovery.online
            savedUpdate = recovery.offer
            savedChange = recovery.notice
            retrySource =
                recovery.offer == nil || recovery.offer?.isPreviousVersion == true ? recovery.retry : nil
            return
        }
        let stale = (failure as? ReadingError) == .stale
        if stale, case .file(_, .some) = source {
            problem = .savedAccessChanged
            return
        }
        if stale, case .remembered(_, _, let access) = source, access.expectedGeneration != nil {
            problem = .savedAccessChanged
            return
        }
        if stale, !isOpening || source?.accepting != true {
            if case .replacement = source { changes.check() }
            return
        }
        guard isOpening else {
            problem = .display
            return
        }
        let original = source?.original
        let changed = stale || (failure as? LocalFailure) == .changed
        var issue: ReaderProblem = changed ? .changed : ReaderProblem(opening: failure)
        if case .remembered(_, _, .locate) = original,
            changed || (failure as? StorageFailure) == .conflict
        {
            issue = .differentFile
        }
        var retry = original
        if changed, let original, let store {
            do {
                let offer = try await original.reviewChange(in: session, files: files, store: store) {
                    match in
                    guard request == id else { return }
                    pendingLocalDocument = match.document
                    retry = original.reviewed(as: match)
                }
                guard request == id, (try? session.validate(grant)) != nil else { return }
                if let offer, let retry {
                    showChange(offer, from: retry, notice: stale ? .superseded : .available)
                    return
                }
            } catch ReadingError.stale {
                guard request == id, (try? session.validate(grant)) != nil, !Task.isCancelled else { return }
                problem = .savedAccessChanged
                return
            } catch {
                guard request == id, (try? session.validate(grant)) != nil, !Task.isCancelled else { return }
                issue = ReaderProblem(opening: error)
            }
        }
        problem = issue
        retrySource = retry
        // A failed destination lookup has no document request yet. Retry
        // the same window, never a guess based on the latest Library row.
        if source == nil, issue == .unavailable { reportedProblem?.restoreGrant = grant }
    }

    /// Capture the decision when the control is built. Even the same failure
    /// on the same document can be a new request for publisher access.
    public var recoveryActions: RecoveryActions {
        let grant = recoveryCovered || problem == nil ? nil : session.presentationPermit
        return RecoveryActions(owner: self, id: reportedProblem?.id, grant: grant)
    }

    @MainActor public struct RecoveryActions {
        fileprivate weak var owner: ReaderWindow?
        fileprivate let id: UUID?
        fileprivate let grant: SessionPermit?

        /// Distinguish repeated offers without exposing the source or its grant.
        public var decisionID: some Hashable { grant == nil ? nil : id }

        private var presentingWindow: ReaderWindow? {
            guard let owner, let grant, owner.reportedProblem?.id == id,
                owner.problem != nil, !owner.recoveryCovered,
                (try? owner.session.validate(grant)) != nil
            else { return nil }
            return owner
        }

        public var current: ReaderWindow? {
            guard owner?.savedChange == nil else { return nil }
            return presentingWindow
        }

        public var currentSavedFile: ReaderWindow? {
            guard owner?.savedOffer != nil, owner?.savedChange != nil else { return nil }
            return presentingWindow
        }

        /// A replacement can offer the same coordinates as the file just reviewed.
        /// A button can answer only its own question with one of its visible choices.
        @discardableResult
        public func acceptSavedChange(_ resolution: RevisionResolution = .automatic) -> Task<Void, Never>? {
            guard let reader = currentSavedFile else { return nil }
            switch (reader.savedChange, resolution) {
            case (.available, .automatic), (.superseded, .automatic),
                (.choose(.exact), .automatic), (.choose, .beginning):
                break
            case (.choose(.ambiguous(let points)), .match(let point)) where points.contains(point): break
            case (.choose(.missing(let section)), .match(let point)) where section == point: break
            default: return nil
            }
            return reader.acceptSavedChange(resolution)
        }

        @discardableResult public func retry() -> Task<Void, Never>? { current?.retry() }
    }

    @discardableResult
    public func retry() -> Task<Void, Never>? {
        guard canRetry else { return nil }
        if canRetryLookup { return restoreWindow(session.id) }
        if problem == .bookmark, let token = bookmarks.id {
            guard let saving = retryBookmark(token) else { return nil }
            return Task { [weak self] in
                await saving.value
                guard let self, !Task.isCancelled, self.problem == .bookmark,
                    self.bookmarks.state == .ready, self.bookmarks.dismiss(token)
                else { return }
                // Validate the requested version and focus again after saving.
                await self.retry()?.value
            }
        }
        if case .revision(let offer, let resolution, let position, let focus) = retrySource {
            if offer.action == .rollback {
                if problem == .progress { display.progress.retry() }
                dismissProblem()
                showPreviousVersions()
                return nil
            }
            guard let current = versions.update, current.id == offer.id, current.reuse == offer.reuse else {
                dismissProblem()
                versions.superseded()
                return nil
            }
            // Retry belongs to the old passage. Only View Update can review a new page.
            guard versions.isAt(position, focus: focus) else {
                dismissProblem()
                return nil
            }
            if problem == .progress { display.progress.retry() }
            return acceptUpdate(current, resolution: resolution)
        }
        // After saving or discarding a bookmark, a forgotten destination
        // leaves no open request to surface a failed page turn.
        if retrySource == nil, problem == .bookmark, display.progress.status == .failed {
            problem = .progress
        }
        if problem == .progress { display.progress.retry() }
        if problem == .linkSettings { retryWrite() }
        if let retrySource { return open(retrySource) }
        // The destination was forgotten. Finish only the displayed edit and
        // leave its retry available if storage is still unavailable.
        return Task { [weak self, problem, opening = session.installedOpening] in
            guard let self, await self.finishWrites(), self.session.installedOpening == opening,
                self.problem == problem, self.retrySource == nil
            else { return }
            self.dismissProblem()
        }
    }

    public func dismissProblem() {
        guard !isPostponing else { return }
        savedLaterFailed = false
        if savedOffer != nil || reviewedUpdate != nil { session.cancelOpen() }
        savedOffer = nil
        savedUpdate = nil
        failedReconnect = nil
        savedOnline = nil
        savedPageUnavailable = false
        savedChange = nil
        reconnectHost = nil
        problem = nil
        retrySource = nil
    }

    public func failedToRender() {
        guard !session.isClosed, !session.isLocked else { return }
        dismissProblem()
        problem = .display
    }

    public func cancelOpen() {
        deferred = nil
        _ = interruptOpen()
    }

    private func interruptOpen() -> Bool {
        filePanel = nil
        if request != nil {
            if let installed = session.installedOpening, installed != priorOpening { return false }
            guard session.cancelOpen() else { return false }
        }
        deferred = nil
        guard request != nil else { return true }
        request = nil
        reviewingLink = nil
        pendingLocalDocument = nil
        transfer = nil
        openingHost = nil
        provider?.cancel()
        provider = nil
        job?.cancel()
        job = nil
        openingGrant = nil
        return true
    }

    public var needsLinkRetry: Bool {
        // Expiry can hide the saving indicator while the write is still
        // pending. Check the grant after reading both kinds of activity.
        let retry =
            (link.hasPendingWrites && !link.isSavingSetting)
            || (versions.hasPendingWrites && !versions.isDeferring)
        return retry && session.canPresentMetadata
    }

    private var hasPendingOriginalWrite: Bool {
        session.scope == .ordinary && display.progress.document != nil && display.hasPendingOriginalPosition
    }

    public var hasPendingWrites: Bool {
        bookmarks.hasPendingWrites || isPostponing || savedLaterFailed || link.hasPendingWrites
            || versions.hasPendingWrites
            || removal.hasPendingWrites || management.hasPendingWrites || storage.hasPendingWrites
            || registration != nil
            || hasPendingOriginalWrite || display.progress.status == .saving
            || display.progress.status == .failed
    }

    private func finishLinkChoices() async -> Bool {
        guard await versions.finish() else { return false }
        return await link.finishSetting()
    }

    /// Wait only for explicit retention or pending edits. A close or redraw
    /// never manufactures new input or promotes a background reader.
    public func finishWrites() async -> Bool {
        await postponement?.value
        await management.finish()
        await storage.finish()
        guard !savedLaterFailed, await removal.finish(), await finishLinkChoices(), await bookmarks.finish()
        else { return false }
        if let registration {
            await registration.value
            if problem == .retention { return false }
        }
        repeat {
            if hasPendingOriginalWrite { await display.waitForOriginalPosition() }
            guard await display.progress.flush() != .failed else { return false }
        } while hasPendingOriginalWrite
        return true
    }

    public func retryWrite() {
        if bookmarks.hasPendingWrites, let token = bookmarks.id {
            _ = retryBookmark(token)
        } else if savedLaterFailed, let savedUpdate {
            postponeSavedUpdate(savedUpdate)
        } else if link.hasPendingWrites {
            link.retrySetting()
        } else if versions.hasPendingWrites {
            versions.retry()
        } else if problem == .retention && canRemember {
            remember()
        } else {
            display.progress.retry()
        }
    }

    public func close() {
        session.close()
    }

    public func clearReading() {
        postponement?.cancel()
        postponement = nil
        removal.clear()
        management.clear()
        if let addressEntry { dismissLink(addressEntry) }
        openingHost = nil
        transfer = nil
        storage.clear()
        libraryPanel = nil
        showsDropTarget = false
        pendingRemember = nil
        library.clear()
        removedDestination = false
        registration?.cancel()
        registration = nil
        preferences.clearPrivateDimming()
        cancelOpen()
        dismissProblem()
    }
}

extension ReaderWindow: LibraryObserver {
    package func bookmarksChanged(_ document: UUID) { bookmarks.changed(document) }

    package func readingOrderChanged(_ document: UUID) {
        renewRecoveryActions(for: document)
        library.readingOrderChanged(document)
    }

    // A move or a settings change can leave the same publisher error on
    // screen. Preserve its explanation, but retire callbacks from before it.
    private func renewRecoveryActions(for document: UUID) {
        // An update to the displayed PDF has no restoration target. It can
        // still contact the publisher, including to revalidate a saved copy.
        switch retrySource {
        case .revision(let choice, _, _, _):
            guard choice.document == document else { return }
        case .online(let offer, _):
            guard offer.document == document else { return }
        default:
            guard retrySource?.savedTarget?.document == document, reconnectHost != nil else { return }
        }
        reportedProblem?.id = UUID()
    }

    package func downloadLimitChanged() {
        if management.id != nil || storage.id != nil { storage.changed() }
    }

    package func linkedDocumentChanged(_ document: UUID, removed: LinkRemoval.Action?) {
        downloadLimitChanged()
        management.changed(document, removed: removed)
        if let removed {
            if removed == .link { library.forgotLink(document) }
            withdrawDecision(for: document, forgotten: removed == .link)
        } else if savedReviewTarget?.target.document == document {
            reinspectSavedAvailability()
        } else {
            renewRecoveryActions(for: document)
        }
        library.reloadLinks()
        if display.reading?.document == document {
            bookmarks.changed(document)
            link.publisherChanged()
        }
    }

    private func withdrawDecision(for document: UUID, forgotten: Bool) {
        let restored: Bool
        if let review = savedReviewTarget, review.target.document == document {
            restored = review.target.restoring
            if reviewingLink != nil { cancelOpen() }
        } else if case .linked(let target, _) = retrySource, target.document == document {
            restored = target.restoring
        } else if case .online(let offer, let restoring) = retrySource, offer.document == document {
            restored = restoring == true
        } else {
            return
        }
        postponement?.cancel()
        postponement = nil
        if restored && forgotten && display.reading == nil { removedDestination = true }
        dismissProblem()
    }

    package func localFileChanged(_ document: UUID, removed: Bool) {
        guard let grant = try? session.permit() else { return }
        if !removed {
            if let savedOffer, savedOffer.document == document, !savedOffer.isCurrent {
                dismissProblem()
                problem = .savedAccessChanged
            }
            if changes.withdrawChangedAccess(for: document), !isOpening, problem == nil {
                problem = .savedAccessChanged
            }
            Task { [weak self] in
                guard let self, (try? self.session.validate(grant)) != nil else { return }
                await self.library.loadRecentFiles(preservingInspections: true)
            }
            return
        }
        library.forgotFile(document)
        removal.forgot(document)
        if deferred?.selection?.localDocument == document { deferred = nil }
        if pendingLocalDocument == document {
            if display.reading == nil { removedDestination = true }
            // A commit already in progress cannot be interrupted. Withdraw
            // its recovery actions even if the session has to finish first.
            if !interruptOpen() { pendingLocalDocument = nil }
        }
        if display.reading?.document == document {
            removedDestination = true
            pendingRemember = nil
        }
        if retrySource?.localDocument == document {
            if display.reading == nil { removedDestination = true }
            if blockedOnSave, display.reading?.document != document {
                retrySource = nil
            } else {
                dismissProblem()
            }
        }
    }
}
