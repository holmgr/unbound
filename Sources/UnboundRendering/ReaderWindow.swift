import Foundation
import Observation
import UnboundCore
import UniformTypeIdentifiers

public enum ReaderProblem: Equatable, Sendable {
    case missing, permission, invalid, tooLarge, password, changed, unavailable, display, drop
    case retention, progress, bookmark, linkSettings, differentFile, webLocation, paste, previousVersion
    case publisher(PublisherProblem)
}

@MainActor @Observable
public final class ReaderWindow: ReadingSurface {
    public let display: ReadingPresentation
    public let recovery: WindowRecovery
    public let removal: FileRemoval
    public let changes: LocalReview
    public let link: WindowLink
    public let versions: LinkReview
    public let finder: WindowFind
    public let pages: WindowContents
    public let bookmarks: WindowBookmarks
    public var session: WindowSession { display.session }
    public private(set) var linkDraft: LinkDraft?
    public private(set) var transfer: TransferProgress?
    public private(set) var openingHost: String?
    public private(set) var isOpening = false
    public var showsDropTarget = false
    public private(set) var problem: ReaderProblem?
    public private(set) var dimOriginal: Bool
    private var retrySource: ReaderRequest?
    public var canRetry: Bool { retrySource != nil && savedOnline == nil }

    @ObservationIgnored private let defaults: UserDefaults?

    public let library: WindowLibrary
    public let management: LibraryManagement
    public let storage: LibraryStorage
    public var localItems: [RememberedFile] { library.localItems }
    public private(set) var isRemembering = false
    public var confirmRemember = false
    public var filesUnavailable: Bool { library.filesUnavailable }
    public private(set) var removedDestination = false

    public var canPresentFilePanel: Bool {
        guard bookmarks.id == nil, versions.previousID == nil, (try? session.permit()) != nil else {
            return false
        }
        return session.scope == .ordinary || display.isFocused()
    }

    public func checkFocus(_ isFocused: @escaping @MainActor () -> Bool) {
        display.isFocused = isFocused
    }

    public private(set) var libraryID: UUID?

    @discardableResult
    public func manageLink(_ entry: RememberedLink, from token: UUID) -> UUID? {
        guard libraryID == token, storage.id == nil, removal.prompt == nil else { return nil }
        return management.begin(entry)
    }

    @discardableResult
    public func manageStorage(from token: UUID) -> UUID? {
        guard libraryID == token, management.id == nil, removal.prompt == nil else { return nil }
        return storage.open()
    }

    public func showLibrary() {
        guard store != nil, libraryID == nil, linkDraft == nil, versions.previousID == nil,
            bookmarks.id == nil, !bookmarks.hasPendingWrites, !isOpening,
            !isRemembering,
            savedChange == nil, removal.prompt == nil, !pages.isPresented,
            (try? session.permit()) != nil
        else { return }
        libraryID = UUID()
        storage.appear()
    }

    /// A button retained by AppKit from a previous presentation must not
    /// operate on the next unlocked view, even in the same window.
    @discardableResult
    public func dismissLibrary(_ token: UUID) -> Bool {
        guard libraryID == token, management.id == nil, storage.id == nil, removal.prompt == nil,
            (try? session.permit()) != nil
        else { return false }
        storage.clear()
        libraryID = nil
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

    public var canRemember: Bool {
        store != nil && linkDraft == nil && display.reading?.origin == .local
            && (bookmarks.id == nil || bookmarks.state == .remembering)
            && display.progress.status == .inactive
            && !isRemembering && !isOpening
    }
    @ObservationIgnored private let store: LibraryStore?
    @ObservationIgnored private var registration: Task<Void, Never>?

    @ObservationIgnored private let client: LinkedLibrary?

    public convenience init(session: WindowSession, defaults: UserDefaults? = nil, store: LibraryStore? = nil)
    {
        self.init(session: session, defaults: defaults, client: store.map { LinkedLibrary(store: $0) })
    }

    package init(session: WindowSession, defaults: UserDefaults? = nil, client: LinkedLibrary?) {
        self.client = client
        let store = client?.store
        self.store = store
        library = WindowLibrary(session: session, store: store)
        management = LibraryManagement(library: library)
        storage = LibraryStorage(library: library)
        recovery = WindowRecovery(session: session, store: store)
        removal = FileRemoval(session: session, store: store)
        display = ReadingPresentation(session: session)
        link = WindowLink(display: display, client: client)
        versions = LinkReview(link: link, display: display, store: store)
        changes = LocalReview(session: session, files: files)
        finder = WindowFind(display: display)
        pages = WindowContents(display: display)
        bookmarks = WindowBookmarks(display: display, store: store)
        // Never consult or mutate ordinary preferences for protected reading.
        self.defaults = session.scope == .ordinary ? defaults : nil
        dimOriginal = self.defaults?.bool(forKey: "dimOriginal") ?? false
        session.bindWindow(self)
        store?.changes.observe(self)
    }

    public func setStyle(_ style: ReaderStyle) throws {
        try display.setStyle(style)
        if let defaults { defaults.set(try JSONEncoder().encode(style), forKey: "readerStyle") }
    }

    public func setDimming(_ value: Bool) throws {
        try session.perform(.inspect)
        dimOriginal = value
        defaults?.set(value, forKey: "dimOriginal")
    }

    private func applyDefaults() throws {
        guard let data = defaults?.data(forKey: "readerStyle"), data.count <= 1024,
            let style = try? JSONDecoder().decode(ReaderStyle.self, from: data), style.isValid
        else { return }
        try session.perform(.style(style))
    }

    @ObservationIgnored private let files = LocalFiles()
    @ObservationIgnored private var request: UUID?
    @ObservationIgnored private var priorOpening: UUID?
    @ObservationIgnored private var deferred: (id: UUID, selection: ReaderRequest?)?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var provider: Progress?

    public var canReceiveDrop: Bool {
        bookmarks.id == nil && versions.previousID == nil && linkDraft == nil && libraryID == nil
            && savedChange == nil
            && removal.prompt == nil
            && !confirmRemember && !pages.isPresented && !session.isLocked && !session.isClosed
    }

    public func acceptFileDrop(_ providers: [NSItemProvider]) -> Bool {
        showsDropTarget = false
        guard canReceiveDrop, let grant = try? session.permit() else { return false }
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
            // A text-first source can offer a derived URL even for multiple
            // lines. A browser link can instead lead with its URL and supply
            // a human-readable title as the lower-fidelity text.
            if !expectsFile, let primary = item.registeredTypeIdentifiers.first,
                UTType(primary)?.conforms(to: .plainText) == true
            {
                return Self.readAddress(from: item, reply: reply)
            }
            return item.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL == expectsFile else { return reply(nil) }
                reply(expectsFile ? .file(url) : .address(url.absoluteString))
            }
        }
    }

    /// Called only by the welcome view's Paste command. A file representation
    /// on the clipboard never becomes permission to open a local document.
    @discardableResult
    public func pasteLink(_ providers: [NSItemProvider]) -> Bool {
        guard display.reading == nil, canEnterLink, let grant = try? session.permit() else { return false }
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
            // AppKit can infer public.url from plain text, even when the
            // original contains multiple lines. Validate the literal input.
            if !item.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                return item.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, !url.isFileURL else { return reply(nil) }
                    reply(.address(url.absoluteString))
                }
            }
            return Self.readAddress(from: item, reply: reply)
        }
    }

    private static func readAddress(
        from item: NSItemProvider, reply: @escaping @Sendable (OfferedSource?) -> Void
    ) -> Progress {
        return item.loadObject(ofClass: String.self) { value, _ in
            guard let value, value.utf8.prefix(16_385).count <= 16_384 else { return reply(nil) }
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let prefix = text.prefix(8).lowercased()
            guard prefix == "https://" || prefix.hasPrefix("http://"),
                text.rangeOfCharacter(from: .newlines) == nil
            else { return reply(nil) }
            reply(.address(text))
        }
    }

    private enum OfferedSource: Sendable {
        case file(URL)
        case address(String)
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
        libraryID = nil
        request = id
        priorOpening = session.installedOpening
        isOpening = true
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

    public var canEnterLink: Bool {
        client != nil && linkDraft == nil && versions.previousID == nil && bookmarks.id == nil
            && !bookmarks.hasPendingWrites && !isOpening && !isRemembering
            && !confirmRemember
            && libraryID == nil && savedChange == nil && removal.prompt == nil && !pages.isPresented
            && (try? session.permit()) != nil
    }

    @discardableResult
    public func enterLink(_ text: String = "") -> LinkDraft? {
        guard canEnterLink, let draft = try? LinkDraft(in: session, text: text) else { return nil }
        finder.dismiss()
        linkDraft = draft
        return draft
    }

    public func dismissLink(_ draft: LinkDraft) {
        guard linkDraft === draft else { return }
        linkDraft = nil
        draft.clearReading()
    }

    @discardableResult
    public func submitLink(_ draft: LinkDraft) -> Task<Void, Never>? {
        guard linkDraft === draft, let input = try? draft.submit() else { return nil }
        linkDraft = nil
        return open(.publisher(input))
    }

    public func refreshFiles() async throws {
        try await library.refreshFiles()
    }

    @discardableResult
    public func remember() -> Task<Void, Never>? {
        guard canRemember, let store, let reading = display.reading,
            let grant = try? session.permit()
        else { return nil }
        let before = (anchor: reading.anchor, mode: reading.mode, style: reading.style)
        if problem != .bookmark { dismissProblem() }
        isRemembering = true
        let work = Task { [weak self] in
            guard let self, (try? self.session.validate(grant)) != nil else { return }
            defer {
                if (try? self.session.validate(grant)) != nil {
                    self.isRemembering = false
                    self.registration = nil
                }
            }
            do {
                try await self.session.rememberLocal(in: store, using: self.files)
                try self.session.validate(grant)
                try self.display.progress.begin(in: store)
                // A long-running bookmark operation must not lose a page turn.
                if let current = self.display.reading,
                    before.anchor != current.anchor || before.mode != current.mode
                        || before.style != current.style
                {
                    self.display.progress.note(self.display.isFocused() ? .focusedNavigation : .restoreWindow)
                }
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
    public func requestRemoval(_ document: UUID) -> UUID? {
        guard !isOpening, !isRemembering, management.id == nil, storage.id == nil, bookmarks.id == nil,
            !bookmarks.hasPendingWrites
        else { return nil }
        let item = localItems.first { $0.id == document }
        guard item != nil || rememberedDocument == document || relinkTarget == document else { return nil }
        return removal.request(
            document, name: item?.name ?? (rememberedDocument == document ? display.fileName : nil))
    }

    @discardableResult
    public func reopenLocal(_ id: UUID, restoring: Bool = false) -> Task<Void, Never> {
        open(.remembered(id, restoring: restoring))
    }

    @discardableResult
    public func openEntry(_ entry: RememberedLink, from token: UUID? = nil) -> Task<Void, Never>? {
        guard token == libraryID, library.contains(entry), !isOpening, !isRemembering,
            linkDraft == nil, savedChange == nil, removal.prompt == nil,
            (try? session.permit()) != nil
        else { return nil }
        if let token {
            guard dismissLibrary(token) else { return nil }
        } else if display.reading != nil {
            return nil
        }
        return reopenLinked(entry.id)
    }

    public private(set) var reconnectHost: String?
    @discardableResult
    public func reopenLinked(_ id: UUID) -> Task<Void, Never>? {
        guard store != nil, !isOpening, !isRemembering, linkDraft == nil, savedChange == nil,
            removal.prompt == nil, (try? session.permit()) != nil
        else { return nil }
        return open(.linked(id, restoring: false, access: .selected))
    }

    public private(set) var savedLaterFailed = false
    public var isPostponing: Bool { postponement != nil }
    private var postponement: Task<Void, Never>?
    @discardableResult
    public func postponeSavedUpdate(_ update: SavedUpdate) -> Task<Void, Never>? {
        guard savedUpdate?.inspection == update.inspection, !update.isDeferred, !update.isPreviousVersion,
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
                self.retrySource = .linked(update.document, restoring: update.restoring)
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
            // The first page is usable before the integrity scan finishes.
            // Withdrawal also clears progress, so a rescan cannot re-enable it.
            guard let item = link.item else { return display.progress.document == reading.document }
            return item.revision == reading.revision && item.reuse != .onlineOnly
        }
    }

    private var acceptsBookmarkCommand: Bool {
        guard store != nil, allowsBookmarksOnDisplayedVersion,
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
            problem == nil, versions.previousID == nil,
            libraryID == nil, savedChange == nil, linkDraft == nil, !pages.isPresented,
            !confirmRemember, removal.prompt == nil, let choice = versions.previous.first
        else { return false }
        return versions.isCurrent(choice)
    }

    @discardableResult public func showPreviousVersions() -> UUID? {
        guard canShowPreviousVersions else { return nil }
        return versions.beginPrevious()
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

    public private(set) var savedOnline: OnlineUpdate?
    @discardableResult public func acceptOnline(_ offer: OnlineUpdate) -> Task<Void, Never>? {
        guard !isOpening, !isRemembering, !needsLinkRetry, linkDraft == nil, libraryID == nil,
            savedChange == nil || savedUpdate?.isPreviousVersion == true,
            versions.previousID == nil, offer.host != nil, (try? session.permit()) != nil
        else { return nil }
        if savedOnline?.id == offer.id, case .linked(_, let restoring, _) = retrySource {
            return open(.online(offer, restoring: restoring))
        }
        guard problem == nil, link.onlineUpdate?.id == offer.id, !link.isChecking,
            !link.isSavingSetting, !versions.isDeferring
        else { return nil }
        return open(.online(offer, restoring: nil))
    }

    public private(set) var savedUpdate: SavedUpdate?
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
        guard savedUpdate?.inspection == update.inspection, !isOpening, !isRemembering, !isPostponing,
            !savedLaterFailed,
            (try? session.permit()) != nil
        else { return nil }
        switch (savedChange, resolution) {
        case (.available, .automatic), (.superseded, .automatic), (.choose, .beginning): break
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

    public private(set) var savedChange: SavedChangeNotice?
    private var savedOffer: LocalReplacement?

    @discardableResult
    public func acceptSavedChange(_ resolution: RevisionResolution = .automatic) -> Task<Void, Never>? {
        guard let savedOffer, let retrySource, !isOpening, !isRemembering else { return nil }
        self.savedOffer = nil
        return open(.accepting(savedOffer, from: retrySource, resolution: resolution))
    }

    public var relinkTarget: UUID? {
        if let savedOffer { return savedOffer.document }
        if case .remembered(let id, _, _) = retrySource, let problem, problem != .progress,
            problem != .linkSettings, problem != .bookmark
        {
            return id
        }
        guard problem == nil, changes.notice == .moved || changes.notice == .removed else { return nil }
        return display.progress.document
    }

    @discardableResult
    public func relink(_ document: UUID, to file: URL) -> Task<Void, Never>? {
        guard document == relinkTarget else { return nil }
        if case .remembered(_, let restoring, _) = retrySource {
            return open(.remembered(document, restoring: restoring, relink: file))
        }
        return open(.remembered(document, restoring: true, relink: file))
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
        case .linked(let id): return .linked(id, restoring: true)
        case nil: return nil
        }
    }

    @discardableResult
    public func acceptChange(_ resolution: RevisionResolution = .automatic) -> Task<Void, Never>? {
        guard let offer = changes.offer, !isOpening, !isRemembering else { return nil }
        return open(.replacement(offer, resolution))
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

    private func load(_ source: ReaderRequest) async throws -> PassageMatch? {
        guard let id = request else { throw ReadingError.stale }
        let grant = try session.permit()
        if case .publisher(let input) = source { openingHost = input.host }
        if case .online(let offer, _) = source { openingHost = offer.host }
        if let document = source.linkToShow, let store {
            let host = try await store.publisherHost(document, permit: grant)
            try session.validate(grant)
            guard request == id else { throw ReadingError.stale }
            openingHost = host
        }
        if case .revision(let choice, _, _, let focus) = source {
            guard display.focus?.id == focus else { throw ReadingError.stale }
            if choice.reuse == .connectionRequired { openingHost = link.host }
        }
        let outcome = try await source.load(
            in: session, files: files, client: client, tracking: display.progress.document != nil
        ) { [weak self] value in
            await self?.receive(value, for: id, grant: grant)
        }
        switch outcome {
        case .choose(let match): return match
        case .displayed(let retention):
            if case .file = source { library.filesUnavailable = retention == .unavailable }
            if retention == .remembered, let store { try display.progress.begin(in: store) }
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
        if management.isRemoving || storage.isSaving, let grant = try? session.permit() {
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
        if let linkDraft { dismissLink(linkDraft) }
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
        dismissProblem()
        guard let grant = try? session.permit() else { return Task {} }
        let id = UUID()
        management.clear()
        storage.clear()
        libraryID = nil
        request = id
        priorOpening = session.installedOpening
        isOpening = true
        let work = Task { [weak self] in
            guard let self, self.request == id else { return }
            defer {
                if self.request == id {
                    self.job = nil
                    self.transfer = nil
                    self.openingHost = nil
                    self.request = nil
                    self.isOpening = false
                }
            }
            var source = selection
            do {
                if source == nil { source = try await self.previousSource() }
                guard let source, self.request == id else { return }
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
                    self.isOpening = false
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
                let saved = await self.display.progress.flush()
                guard self.request == id else { return }
                try self.session.validate(grant)
                if saved == .failed {
                    self.problem = .progress
                    self.retrySource = source.original
                    return
                }
                let match = try await self.load(source)
                guard self.request == id else { return }
                if let match {
                    switch source {
                    case .replacement(let offer, _): self.changes.choose(match, for: offer)
                    case .revision(let choice, _, let position, let focus):
                        self.versions.choose(match, for: choice, position: position, focus: focus)
                    case .savedRevision(let offer, _):
                        self.savedUpdate = offer
                        self.savedChange = .choose(match)
                        self.reconnectHost = self.openingHost
                        self.problem = .publisher(.changed)
                    case .accepting(let offer, let original, _):
                        self.showChange(offer, from: original, notice: .choose(match))
                    default: self.problem = .unavailable
                    }
                    return
                }
                self.isOpening = false
                self.removedDestination = false
                let monitoring = self.monitorOpened(source)
                do {
                    if case .file = source, self.display.progress.status == .inactive {
                        try self.applyDefaults()
                    }
                    try await self.display.presentCurrent()
                } catch {
                    await monitoring.value
                    throw error
                }
                await monitoring.value
            } catch {
                guard self.request == id, (try? self.session.validate(grant)) != nil,
                    !(error is CancellationError)
                else { return }
                await self.recover(error, from: source, request: id, grant: grant)
            }
        }
        job = work
        return work
    }

    /// A page turn or a newer request can end the opening job while it prepares
    /// nearby pages. The installed document still needs its monitoring.
    private func monitorOpened(_ source: ReaderRequest) -> Task<Void, Never> {
        link.attach(temporaryHost: openingHost, afterOpen: true)
        let changesLibrary =
            source.accepting || source.selection != nil && display.progress.document != nil
        return Task { [weak self] in
            await self?.changes.attach()
            if changesLibrary { await self?.loadRecentFiles() }
        }
    }

    private func showChange(_ offer: LocalReplacement, from source: ReaderRequest, notice: SavedChangeNotice)
    {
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
            retrySource = source?.original
            return
        }
        if source?.webLocation != nil {
            problem = .webLocation
            retrySource = source
            return
        }
        if case .savedRevision(let offer, .samePage) = source, isOpening,
            (failure as? ReadingError) == .invalidPosition
        {
            // The ticket remains valid. Do not send the reader through the
            // same page choice again or invent a nearest page.
            savedUpdate = offer
            savedPageUnavailable = true
            savedChange = .choose(.missing(section: nil))
            reconnectHost = openingHost
            problem = .publisher(.changed)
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
        if case .revision(let choice, _, _, _) = source, isOpening {
            await link.inspect()?.value
            guard request == id, (try? session.validate(grant)) != nil else { return }
            if choice.action == .rollback {
                problem = .previousVersion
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
        if isOpening,
            let recovery = await source?.linkRecovery(
                failure, session: session, store: store, permit: grant, openingHost: openingHost)
        {
            guard request == id, (try? session.validate(grant)) != nil else { return }
            reconnectHost = recovery.host
            problem = recovery.problem
            savedOnline = recovery.online
            savedUpdate = recovery.offer
            savedChange = recovery.notice
            retrySource =
                recovery.offer == nil || recovery.offer?.isPreviousVersion == true ? recovery.retry : nil
            return
        }
        let stale = (failure as? ReadingError) == .stale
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
        if case .remembered(_, _, .some) = original,
            changed || (failure as? StorageFailure) == .conflict
        {
            issue = .differentFile
        }
        if changed, let original, let store {
            do {
                let offer = try await original.reviewChange(in: session, files: files, store: store)
                guard request == id, (try? session.validate(grant)) != nil else { return }
                if let offer {
                    showChange(offer, from: original, notice: stale ? .superseded : .available)
                    return
                }
            } catch {
                guard request == id, (try? session.validate(grant)) != nil, !Task.isCancelled else { return }
                issue = ReaderProblem(opening: error)
            }
        }
        problem = issue
        retrySource = original
    }

    @discardableResult
    public func retry() -> Task<Void, Never>? {
        guard savedOnline == nil, let retrySource else { return nil }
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
            guard let current = versions.update, current.id == offer.id, current.reuse == offer.reuse,
                position == display.reading?.anchor, focus == display.focus?.id
            else {
                dismissProblem()
                versions.superseded()
                return nil
            }
            if problem == .progress { display.progress.retry() }
            return acceptUpdate(current, resolution: resolution)
        }
        if problem == .progress { display.progress.retry() }
        if problem == .linkSettings { retryWrite() }
        return open(retrySource)
    }

    public func dismissProblem() {
        guard !isPostponing else { return }
        savedLaterFailed = false
        if savedOffer != nil || savedUpdate != nil { session.cancelOpen() }
        savedOffer = nil
        savedUpdate = nil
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
        if request != nil {
            if let installed = session.installedOpening, installed != priorOpening { return false }
            guard session.cancelOpen() else { return false }
        }
        deferred = nil
        guard request != nil else { return true }
        request = nil
        transfer = nil
        openingHost = nil
        provider?.cancel()
        provider = nil
        job?.cancel()
        job = nil
        isOpening = false
        return true
    }

    public var needsLinkRetry: Bool {
        (link.hasPendingWrites && !link.isSavingSetting)
            || (versions.hasPendingWrites && !versions.isDeferring)
    }

    public var hasPendingWrites: Bool {
        bookmarks.hasPendingWrites || isPostponing || savedLaterFailed || link.hasPendingWrites
            || versions.hasPendingWrites
            || removal.isRemoving || management.isRemoving || storage.isSaving || registration != nil
            || display.progress.status == .saving
            || display.progress.status == .failed
    }

    private func finishLinkChoices() async -> Bool {
        guard await versions.finish() else { return false }
        return await link.finishSetting()
    }

    /// Wait only for explicit retention or captured edits. A close or redraw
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
        return await display.progress.flush() != .failed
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
        if let linkDraft { dismissLink(linkDraft) }
        openingHost = nil
        transfer = nil
        storage.clear()
        libraryID = nil
        showsDropTarget = false
        confirmRemember = false
        library.clear()
        removedDestination = false
        isRemembering = false
        registration?.cancel()
        registration = nil
        if session.scope == .protected { dimOriginal = false }
        cancelOpen()
        dismissProblem()
    }
}

extension ReaderProblem {
    init(opening error: any Error) {
        switch error {
        case LocalFailure.missing: self = .missing
        case LocalFailure.permission, LocalFailure.staleGrant: self = .permission
        case LocalFailure.tooLarge, PDFReadError.tooLarge: self = .tooLarge
        case LocalFailure.changed: self = .changed
        case PDFReadError.passwordRequired: self = .password
        case PDFReadError.invalid, LocalFailure.notRegular: self = .invalid
        default: self = .unavailable
        }
    }
}

extension ReaderWindow: LibraryObserver {
    package func bookmarksChanged(_ document: UUID) { bookmarks.changed(document) }

    package func readingOrderChanged(_ document: UUID) { library.readingOrderChanged(document) }

    package func downloadLimitChanged() { storage.changed() }

    package func linkedDocumentChanged(_ document: UUID, removed: LinkRemoval.Action?) {
        storage.changed()
        management.changed(document, removed: removed)
        if let removed {
            if removed == .link { library.forgotLink(document) }
            withdrawDecision(for: document, forgotten: removed == .link)
        }
        library.reloadLinks()
        if display.reading?.document == document {
            bookmarks.changed(document)
            link.publisherChanged()
        }
    }

    private func withdrawDecision(for document: UUID, forgotten: Bool) {
        let restored: Bool
        if let update = savedUpdate, update.document == document {
            restored = update.restoring
        } else if case .linked(let id, let restoring, _) = retrySource, id == document {
            restored = restoring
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
            Task { [weak self] in
                guard let self, (try? self.session.validate(grant)) != nil else { return }
                await self.loadRecentFiles()
            }
            return
        }
        library.forgotFile(document)
        removal.forgot(document)
        if display.reading?.document == document {
            removedDestination = true
            confirmRemember = false
        }
        if relinkTarget == document {
            if display.reading == nil { removedDestination = true }
            dismissProblem()
        }
    }
}

extension ReaderWindow {
    /// File menu items outlive their presenting views. Only ordinary rows
    /// belong here. Private readers use their own covered library instead.
    public var menuRecents: [RecentDocument] {
        guard session.scope == .ordinary, !session.isClosed else { return [] }
        return library.recentDocuments(limit: 10)
    }

    @discardableResult
    public func openRecent(_ item: RecentDocument) -> Task<Void, Never>? {
        guard session.scope == .ordinary, canEnterLink else { return nil }
        switch item {
        case .file(let saved):
            guard localItems.contains(where: { $0.id == saved.id && $0.name == saved.name }) else {
                return nil
            }
            return reopenLocal(saved.id)
        case .link(let entry):
            guard library.contains(entry) else { return nil }
            return reopenLinked(entry.id)
        }
    }
}
