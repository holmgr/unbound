import Foundation

public enum Protection: String, Sendable, Codable {
    case ordinary, protected
}

public enum ReadingError: String, Error, Sendable, CaseIterable, Codable {
    case locked, closed, empty, stale, authenticationFailed, cancelled, restricted, invalidPosition,
        invalidPDF, invalidStyle
}

public enum ReadingCommand: Sendable {
    case read, copy, share, print, export, inspect
    case mode(ReadingMode)
    case appearance(Appearance)
    case style(ReaderStyle)
    case move(revision: UUID, to: SourcePosition)
}

@MainActor
public final class WindowSession {
    public let scope: Protection
    public let id: UUID
    public private(set) var isClosed = false
    public var isLocked: Bool { scope == .protected && current == nil }
    public var isAuthenticating: Bool { attempt != nil }
    private let authenticator: (any SessionAuthenticating)?
    private var current: SessionPermit?
    private weak var protection: WindowProtection?
    private var managed = false
    private var attempt: UUID?
    private var pendingOpen: UUID?
    private var stopPending: (@Sendable () -> Void)?
    private var installing: UUID?
    private struct OpenOrigin {
        let opening: UUID
        let positionVersion: UInt64
        let reviewVersion: UInt64
        let preferenceVersion: UInt64
        let focuses: Set<UUID>
    }
    private var openedFrom: OpenOrigin?
    // Explicit jumps and selections reserve navigation before the anchor changes.
    private(set) var navigation: UUID?
    // Accepted viewport changes also count, without superseding a pending Go.
    var positionVersion: UInt64? { canPresentMetadata ? content?.positionVersion : nil }
    var reviewVersion: UInt64? { canPresentMetadata ? content?.reviewVersion : nil }
    private var committingRevision = false
    private(set) var fileResume: FileResumeAttempt?
    private var installingLocal: (document: UUID, store: LibraryStore)?
    private var registering: (opening: UUID, store: LibraryStore)?
    private var content: WindowContent?
    private var linkedLease: RevisionLease?
    private let surfaces = ReadingSurfaces()
    private let windowSurfaces = ReadingSurfaces()

    public init(scope: Protection, id: UUID = UUID(), authenticator: (any SessionAuthenticating)? = nil) {
        self.scope = scope
        self.id = id
        self.authenticator = authenticator
        current = scope == .ordinary ? SessionPermit() : nil
        if scope == .protected, let device = authenticator as? DeviceAuthenticator {
            PrivateRemoval.register(device, window: self)
        }
    }

    deinit {
        current?.revoke()
    }

    func bindProtection(_ controller: WindowProtection) -> Bool {
        guard !managed, !isClosed, isLocked, !isAuthenticating else { return false }
        protection = controller
        managed = true
        return true
    }

    public func unlock() async throws(ReadingError) {
        try await authorize(request: nil, setup: false)
    }

    private func accepts(_ request: UUID?) -> Bool {
        guard managed else { return request == nil }
        guard let request else { return false }
        return protection?.accepts(request) == true
    }

    func authorize(request: UUID?, setup: Bool) async throws(ReadingError) {
        guard !isClosed else { throw .closed }
        guard accepts(request) else { throw .restricted }
        let device = authenticator as? DeviceAuthenticator
        if setup {
            guard isLocked, attempt == nil, let device else { throw .restricted }
            device.approveSetup()
        }
        defer { if setup { device?.withdrawSetup() } }
        guard isLocked else { return }
        guard attempt == nil, let authenticator else { throw .authenticationFailed }
        let id = UUID()
        attempt = id
        defer { if attempt == id { attempt = nil } }

        do {
            try Task.checkCancellation()
            let key = try await authenticator.authenticate()
            try Task.checkCancellation()
            guard attempt == id, !isClosed else { throw ReadingError.stale }
            guard key.bitCount == 256 else { throw ReadingError.authenticationFailed }
            guard accepts(request) else { throw CancellationError() }
            current = SessionPermit(key: key, deadline: protection?.startIdlePeriod())
        } catch {
            guard attempt == id, !isClosed else { throw .stale }
            if error is CancellationError { throw .cancelled }
            throw .authenticationFailed
        }
    }

    public func lock() {
        guard scope == .protected else { return }
        revoke()
    }

    public func permit() throws(ReadingError) -> SessionPermit {
        guard !isClosed else { throw .closed }
        if current != nil { protection?.checkIdle() }
        guard let current else { throw .locked }
        return current
    }

    /// A view can be read after the idle deadline but before the alarm runs.
    /// Inspect the grant without locking the window during a view update.
    /// Validate the captured identity again when an action is invoked.
    package var presentationPermit: SessionPermit? {
        guard let current, (try? current.check()) != nil else { return nil }
        return current
    }

    package var canPresentMetadata: Bool { presentationPermit != nil }

    public func validate(_ previous: SessionPermit) throws(ReadingError) {
        guard try permit() === previous else { throw .stale }
    }

    /// The library writer must commit the position and return destination together.
    /// A failed or superseded return leaves the current reader available for retry.
    func returnToLibrary(
        _ display: LibraryOpening, save: (ProgressEdit) async throws -> Void
    ) async throws {
        try Task.checkCancellation()
        let edit = try libraryProgress(.restoreWindow, for: display)
        guard canReturnToLibrary else { throw ReadingError.stale }
        let input = navigation
        let ticket = try beginOpen()
        defer { if pendingOpen == ticket.id { cancelOpen() } }
        try await save(edit)
        try validate(edit.permit)
        try Task.checkCancellation()
        try requirePending(ticket)
        guard let openedFrom, content?.id == openedFrom.opening,
            content?.reviewVersion == openedFrom.reviewVersion,
            content?.preferenceVersion == openedFrom.preferenceVersion,
            surfaces.focuses == openedFrom.focuses, navigation == input, canReturnToLibrary
        else { throw ReadingError.stale }
        cancelOpen()
        navigation = nil
        content = nil
        linkedLease = nil
        surfaces.clear()
    }

    private var canReturnToLibrary: Bool {
        !editingBlocked && registering == nil && surfaces.unfinishedBookmarks == nil
            && surfaces.unfinishedProgress == nil && !surfaces.hasPendingOriginalPosition
    }

    public func close() {
        isClosed = true
        revoke()
    }

    public func removePrivateLibrary(confirmed: Bool) async throws {
        try await removePrivateLibrary(confirmed: confirmed, drainTimeout: .seconds(3))
    }

    func removePrivateLibrary(confirmed: Bool, drainTimeout: Duration) async throws {
        guard confirmed else { throw ReadingError.cancelled }
        guard !isClosed else { throw ReadingError.closed }
        guard scope == .protected, let device = authenticator as? DeviceAuthenticator else {
            throw ReadingError.restricted
        }
        guard attempt == nil else { throw PrivateRemovalFailure.busy }
        try await PrivateRemoval.remove(using: device, drainTimeout: drainTimeout)
    }

    func lockForPrivateRemoval() {
        guard scope == .protected else { return }
        revoke(removing: true)
    }

    private func revoke(removing: Bool = false) {
        if !removing, let device = authenticator as? DeviceAuthenticator {
            PrivateRemoval.interrupt(device)
        }
        current?.revoke()
        current = nil
        protection?.willRevoke()
        registering = nil
        content = nil
        linkedLease = nil
        surfaces.clear()
        windowSurfaces.clear(keepingBindings: !isClosed)
        cancelOpen()
        let pending = attempt != nil
        attempt = nil
        if pending || authenticator is DeviceAuthenticator { authenticator?.cancel() }
    }

    func activeSource() throws(ReadingError) -> (opening: UUID, pdf: SourcePDF) {
        _ = try permit()
        guard let content else { throw .empty }
        return (content.id, content.source)
    }

    func requireOpening(_ opening: UUID) throws(ReadingError) {
        _ = try permit()
        guard content?.id == opening else { throw .stale }
    }

    private func usesLocal(_ document: UUID, in store: LibraryStore) -> Bool {
        guard let content, content.reading.document == document, content.local != nil else { return false }
        return content.localLibrary === store
            || registering?.opening == content.id && registering?.store === store
    }

    func hasUnfinishedEdits(for document: UUID, in store: LibraryStore) -> Bool {
        guard usesLocal(document, in: store) else { return false }
        // A native selection or turn can precede its progress edit. Check
        // synchronously before Forget reserves the document against edits.
        return registering != nil || surfaces.unfinishedBookmarks != nil || surfaces.unfinishedProgress != nil
            || surfaces.hasPendingOriginalPosition
    }

    func didForgetLocal(_ document: UUID, in store: LibraryStore) {
        if installingLocal?.document == document, installingLocal?.store === store {
            // A successful open can still be queued for publication when a
            // different window removes its catalog entry.
            installing = nil
        }
        guard usesLocal(document, in: store) else { return }
        self.content = nil
        surfaces.clear()
    }

    func registerLocal(
        _ request: LocalRegistration, bookmark: Data, tracking progress: WindowProgress?
    ) async throws {
        let (store, opening, edit) = (request.store, request.opening, request.edit)
        try requireOpening(opening)
        guard let file = content?.local, content?.localLibrary == nil, registering?.opening != opening
        else { throw StorageFailure.conflict }
        store.changes.watch(self)
        // Remember only the identity. Retaining WindowContent across this
        // suspension would keep the PDF alive after a private lock.
        registering = (opening, store)
        defer { if registering?.opening == opening { registering = nil } }
        let generation = try await store.remember(
            file, bookmark: bookmark, edit: edit, allowText: request.allowText, receipt: request.receipt)
        try validate(edit.permit)
        try attachLibrary(store, generation: generation, to: opening)
        progress?.registered(edit)
        store.changes.retainedLocal(edit.document, in: store, from: edit.permit)
    }

    private func attachLibrary(_ store: LibraryStore, generation: UUID, to opening: UUID) throws {
        try requireOpening(opening)
        guard let content, content.local != nil, content.localLibrary == nil else { throw ReadingError.stale }
        content.localGrant = (store, generation)
    }

    package var installedFileGeneration: UUID? {
        canPresentMetadata ? content?.localGrant?.generation : nil
    }

    func localOpening() throws -> (id: UUID, file: LocalSource, library: LibraryStore?) {
        _ = try permit()
        guard let content, let file = content.local else { throw ReadingError.stale }
        return (content.id, file, content.localLibrary)
    }

    var isForgettingLocal: Bool {
        guard let content, let store = content.localLibrary else { return false }
        return store.changes.isRemovingLocal(content.reading.document)
    }

    private var editingBlocked: Bool { committingRevision || isForgettingLocal }
    // Keep commands and bookmark edits sealed. Only accept positions from
    // the already displayed surface during a plain remembered-file resume.
    private var viewportBlocked: Bool { (committingRevision && fileResume == nil) || isForgettingLocal }

    package var canEditBookmarks: Bool { !editingBlocked && canPresentMetadata }

    func bookmarkAccess(in store: LibraryStore) throws -> BookmarkAccess {
        let grant = try permit()
        try grant.require(store.scope)
        guard let content else { throw ReadingError.empty }
        let reading = content.reading
        switch reading.origin {
        case .onlineOnly: throw ReadingError.restricted
        case .local:
            guard content.localLibrary === store, content.local != nil else { throw ReadingError.restricted }
        case .linked:
            guard content.linkedLibrary === store else { throw ReadingError.restricted }
        }
        return BookmarkAccess(
            opening: content.id, permit: grant, document: reading.document, revision: reading.revision,
            digest: content.local?.digest, allowsCopy: reading.summary.allowsCopy)
    }

    func requirePending(_ ticket: OpenTicket) throws {
        guard pendingOpen == ticket.id else { throw ReadingError.stale }
    }

    func beginRestoration() throws -> OpenTicket {
        guard content == nil, pendingOpen == nil, installing == nil else { throw ReadingError.stale }
        return try beginOpen()
    }

    public func beginOpen() throws(ReadingError) -> OpenTicket {
        _ = try permit()
        guard !committingRevision else { throw .stale }
        let ticket = OpenTicket()
        stopPending?()
        stopPending = nil
        pendingOpen = ticket.id
        installing = nil
        openedFrom = content.map {
            OpenOrigin(
                opening: $0.id, positionVersion: $0.positionVersion,
                reviewVersion: $0.reviewVersion,
                preferenceVersion: $0.preferenceVersion, focuses: surfaces.focuses)
        }
        return ticket
    }

    func duringOpen<T: Sendable>(_ ticket: OpenTicket, operation: @escaping @Sendable () async throws -> T)
        async throws -> T
    {
        guard pendingOpen == ticket.id else { throw ReadingError.stale }
        let task = Task { try await operation() }
        stopPending = { task.cancel() }
        defer { if pendingOpen == ticket.id { stopPending = nil } }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// A window can tell whether a pending open has already installed new
    /// content, including a reopen of exactly the same document and revision.
    package var installedOpening: UUID? { content?.id }

    /// PDFKit reports page and selection changes from layout. Observe only the
    /// opening it was given, without synchronously tearing down its document.
    package func presentedReading(for opening: UUID) -> ReadingSnapshot? {
        guard let content, content.id == opening, presentationPermit != nil else { return nil }
        return content.reading
    }

    @discardableResult
    public func cancelOpen() -> Bool {
        // The writer's final check decides whether cancellation won. Keep
        // the installing ticket so an already committed view can publish.
        guard !committingRevision || isClosed || isLocked else {
            fileResume?.cancel()
            stopPending?()
            return false
        }
        pendingOpen = nil
        stopPending?()
        stopPending = nil
        installing = nil
        openedFrom = nil
        return true
    }

    /// The old view stays readable until a complete first page is authorized for publication.
    @discardableResult
    public func open(_ request: OpenPDF, ticket: OpenTicket? = nil) async throws -> ReadingSnapshot {
        let grant = try permit()
        try request.firstView?.require(grant, ticket: ticket)
        try request.cachedAccess?.check(grant, ticket: ticket)
        try request.activation?.validation?.require(grant, ticket: ticket)
        let ticket = try ticket ?? beginOpen()
        guard pendingOpen == ticket.id else { throw ReadingError.stale }
        pendingOpen = nil
        stopPending = nil
        installing = ticket.id
        defer { if installing == ticket.id { installing = nil } }
        let source = SourcePDF(data: request.data, permit: grant)
        let summary = try await source.inspect()
        try validate(grant)
        guard installing == ticket.id else { throw ReadingError.stale }
        let firstPage = try await source.readingPage(at: request.position?.page ?? 0)
        // Reserve before validating the catalog. A concurrent maintenance
        // transaction either finished first or must leave this revision intact.
        let library =
            request.cachedAccess?.store ?? request.activation?.store ?? request.firstView?.installation?.store
        let lease = try await library?.reserveRevision(request.revision, forReclaiming: false, permit: grant)
        // The previous document stays interactive during coordinated reads
        // and extraction. Drain edits made since the initial open request.
        // Recheck the catalog, grant and ticket after each suspension.
        while true {
            if let installed = request.firstView?.installation {
                try await installed.store.validateInstallation(
                    installed, document: request.document, revision: request.revision, permit: grant)
            }
            if let access = request.cachedAccess {
                try await access.store.validateReopen(request, access: access)
            }
            if let access = request.onlineAccess {
                guard access.permit === grant, access.ticket == ticket.id else { throw ReadingError.stale }
                try await access.store.validateOnline(access)
            }
            try Task.checkCancellation()
            try validate(grant)
            guard installing == ticket.id else { throw ReadingError.stale }
            if let bookmarks = surfaces.unfinishedBookmarks {
                guard await bookmarks.finish() else { throw UnsavedBookmark() }
                continue
            }
            // A turn or selection can still be mapping its page before
            // there is a progress edit to flush. Temporary reads need no save.
            if let display = surfaces.pendingOriginalWrite {
                await display.waitForOriginalPosition()
                continue
            }
            guard let queue = surfaces.unfinishedProgress else { break }
            guard queue.status != .failed else { throw UnsavedProgress() }
            _ = await queue.flush()
        }
        let requested = request.position ?? firstPage.start
        let continued = continuedReading(during: request, startingAt: requested)
        let page = continued?.page ?? firstPage
        let start = continued?.anchor ?? requested
        guard page.contains(start) else { throw ReadingError.invalidPosition }
        let preferredMode = continued?.mode ?? request.mode ?? (page.blocks.isEmpty ? .original : .reader)
        var reading = ReadingSnapshot(
            origin: request.cachedAccess != nil || request.activation != nil ? .linked : request.origin,
            summary: summary, document: request.document, revision: request.revision,
            page: page, anchor: start, mode: summary.allowsCopy ? preferredMode : .original,
            style: continued?.style ?? request.style ?? ReaderStyle()
        )
        if let access = request.cachedAccess { reading.reopenedOffline = access.validation == nil }
        try request.cachedAccess?.check(grant, ticket: ticket)
        if let change = request.localChange {
            guard request.local?.digest == change.offer.digest else { throw ReadingError.stale }
            switch change.offer.basis {
            case .displayed(let opening):
                try require(change.offer.context)
                try requireReviewPosition()
                let prior = try perform(.inspect)
                guard try localOpening().id == opening,
                    try localOpening().library === change.offer.access?.store,
                    prior.anchor == change.previous.passage.position, prior.mode == change.previous.mode,
                    prior.style == change.previous.style
                else { throw ReadingError.stale }
                reading.appearance = prior.appearance
            case .saved(let review, _, _):
                guard ticket.id == review.id, change.offer.context.permit === grant,
                    change.offer.context.window == id, request.remembered != nil
                else { throw ReadingError.stale }
            }
        }
        if let change = request.activation {
            switch change.decision {
            case .displayed(let choice, let previous):
                try require(choice.context)
                try requireReviewPosition()
                let prior = try perform(.inspect)
                guard prior.anchor == previous.passage.position,
                    prior.mode == previous.mode, prior.style == previous.style
                else { throw ReadingError.stale }
                reading.appearance = prior.appearance
            case .saved(let review):
                guard ticket.id == review.ticket.id, review.choice.context.permit === grant,
                    review.choice.context.window == id, review.store === change.store,
                    request.revision == review.id, request.document == review.document
                else { throw ReadingError.stale }
            }
            let record = ReadingRecord(
                order: InputOrder(.focusedNavigation, revision: reading.revision), revision: reading.revision,
                passage: try page.passage(at: start), style: reading.style, mode: reading.mode)
            let edit = ProgressEdit(
                window: id, permit: grant, document: reading.document, intent: .focusedNavigation,
                record: record)
            committingRevision = true
            stopPending = change.cancellation.cancel
            defer {
                stopPending = nil
                committingRevision = false
            }
            try await change.store.commit(change, edit: edit)
            try validate(grant)
            guard installing == ticket.id else { throw ReadingError.stale }
        }
        var localGrant: (store: LibraryStore, generation: UUID)?
        if let access = request.remembered, let local = request.local {
            let generation = try await installFile(
                request, access: access, digest: local.digest, reading: &reading, grant: grant, ticket: ticket
            )
            localGrant = (access.store, generation)
        }
        content = WindowContent(source: source, bytes: request.data, local: request.local, reading: reading)
        linkedLease = lease
        content?.localGrant = localGrant
        content?.linkedLibrary = library
        library?.changes.watch(self)
        surfaces.clear()
        try validate(grant)
        return reading
    }

    private func installFile(
        _ request: OpenPDF, access: LocalAccess, digest: Data, reading: inout ReadingSnapshot,
        grant: SessionPermit, ticket: OpenTicket
    ) async throws -> UUID {
        committingRevision = true
        access.store.changes.watch(self)
        installingLocal = (reading.document, access.store)
        defer {
            fileResume = nil
            installingLocal = nil
            committingRevision = false
        }
        // A restored reader can quit without ever moving the viewport.
        // Only explicit acceptance also advances the preferred position.
        let intent: ProgressIntent = request.localChange == nil ? .restoreWindow : .focusedNavigation
        while true {
            let before = content?.positionVersion
            fileResume = request.localChange == nil ? FileResumeAttempt() : nil
            let record = ReadingRecord(
                order: InputOrder(intent, revision: reading.revision), revision: reading.revision,
                passage: try reading.page.passage(at: reading.anchor), style: reading.style,
                mode: reading.mode)
            let edit = ProgressEdit(
                window: id, permit: grant, document: reading.document, intent: intent,
                record: record, file: .init(digest: digest, allowsCopy: reading.summary.allowsCopy))
            var committed = true
            var renewedAccess: UUID?
            if let change = request.localChange {
                stopPending = change.cancellation.cancel
                defer { stopPending = nil }
                renewedAccess = try await access.store.acceptFile(change, request: request, edit: edit)
            } else {
                guard let fileResume else { throw ReadingError.stale }
                do {
                    renewedAccess = try await access.store.resumeFile(
                        request, edit: edit, attempt: fileResume)
                } catch is FileResumeAttempt.Superseded {
                    committed = false
                } catch {
                    // A write can fail before the transaction checks for a
                    // superseding edit. Never offer the cancelled file again
                    // when the reader retries the old window's position.
                    try requireFileResumeRetry()
                    throw error
                }
            }
            try validate(grant)
            guard installing == ticket.id else { throw ReadingError.stale }
            if fileResume == nil, let renewedAccess { return renewedAccess }
            try await finishOutgoingPositions(
                grant: grant, ticket: ticket, committed: committed, renewedAccess: renewedAccess)
            if let current = content?.reading, current.document == reading.document,
                current.revision == reading.revision, content?.positionVersion != before
            {
                reading.page = current.page
                reading.anchor = current.anchor
                reading.mode = current.mode
                reading.style = current.style
            }
            if committed { return renewedAccess ?? access.generation }
            try requireFileResumeRetry()
        }
    }

    private func requireFileResumeRetry() throws {
        if fileResume?.retryCancelled == true { throw CancellationError() }
        try Task.checkCancellation()
    }

    // Even after SQLite commits, the old PDF can receive input before
    // publication. Never retry a committed grant renewal.
    private func finishOutgoingPositions(
        grant: SessionPermit, ticket: OpenTicket, committed: Bool, renewedAccess: UUID?
    ) async throws {
        while true {
            if let display = surfaces.pendingOriginalWrite {
                await display.waitForOriginalPosition()
            } else if let queue = surfaces.unfinishedProgress {
                if queue.status == .failed {
                    // A rolled-back and cancelled Locate has no destination
                    // to retry. Keep only the displayed PDF's failed save.
                    if !committed { try requireFileResumeRetry() }
                    // Keep the failed edit for Retry. If we remain on the
                    // old PDF, Retry must also restore its destination.
                    fileResume = nil
                    if committed { queue.note(.restoreWindow) }
                    throw UnsavedProgress(renewedAccess: renewedAccess)
                }
                _ = await queue.flush()
            } else {
                return
            }
            try validate(grant)
            guard installing == ticket.id else { throw ReadingError.stale }
        }
    }

    // Mapping can finish without ever entering the accepting transaction.
    // Publish a question only while its request and passage are still current.
    func reviewQuestion(_ result: PassageMatch, during ticket: OpenTicket, for context: RevisionContext)
        throws -> RevisionResult
    {
        try requirePending(ticket)
        try require(context)
        try Task.checkCancellation()
        try requireReviewPosition()
        return .needsChoice(result)
    }

    typealias PassageCheck = @MainActor @Sendable () throws -> Void

    func passageCheck(for ticket: OpenTicket) -> PassageCheck {
        { [weak self] in
            guard let self else { throw CancellationError() }
            try self.requirePending(ticket)
            try self.requireReviewPosition()
        }
    }

    // A second selection can start at the very same character. A round trip by
    // scrolling can keep the same focus. Either one retires the original answer.
    private func requireReviewPosition() throws {
        guard let content, let openedFrom, content.id == openedFrom.opening,
            content.reviewVersion == openedFrom.reviewVersion,
            surfaces.focuses == openedFrom.focuses, !surfaces.hasPendingOriginalPosition
        else { throw CancellationError() }
    }

    /// Keep later navigation when reopening the displayed edition. Changes
    /// to mode or style alone belong only to the same passage.
    private func continuedReading(during request: OpenPDF, startingAt start: SourcePosition)
        -> ReadingSnapshot?
    {
        guard request.localChange == nil, request.activation == nil, let content, let openedFrom,
            openedFrom.opening == content.id, content.reading.document == request.document,
            content.reading.revision == request.revision
        else { return nil }
        if openedFrom.positionVersion != content.positionVersion { return content.reading }
        guard start == content.reading.anchor, openedFrom.preferenceVersion != content.preferenceVersion
        else { return nil }
        return content.reading
    }

    func selectInReader(_ position: SourcePosition, within slice: ReadingSlice) throws(ReadingError)
        -> ReadingSnapshot
    {
        _ = try perform(.copy)
        let selected = try observeReaderViewport(position, within: slice)
        content?.retireReview()
        navigation = UUID()
        return selected
    }

    /// TextKit has already drawn the page. A clip change can update the
    /// visible passage without reserving or superseding a navigation ticket.
    func observeReaderViewport(_ position: SourcePosition, within slice: ReadingSlice) throws(ReadingError)
        -> ReadingSnapshot
    {
        guard try perform(.read).mode == .reader, !viewportBlocked, let content,
            let page = try read(slice).sourcePages.first(where: { $0.index == position.page })
        else { throw .stale }
        guard page.contains(position) else { throw .invalidPosition }
        content.reading.page = page
        content.reading.anchor = position
        return content.reading
    }

    /// A passive viewport observation also uses .move and must not cancel a jump.
    func selectInOriginal(_ position: SourcePosition, for revision: UUID) throws(ReadingError)
        -> ReadingSnapshot
    {
        let selected = try perform(.move(revision: revision, to: position))
        content?.retireReview()
        navigation = UUID()
        return selected
    }

    /// Reserve navigation synchronously. An earlier warning return could
    /// otherwise commit before the selection task even starts.
    func beginOriginalSelection() throws(ReadingError) -> UUID {
        guard try perform(.copy).mode == .original, !viewportBlocked else { throw .stale }
        let id = UUID()
        navigation = id
        return id
    }

    @discardableResult
    public func showPage(_ index: Int, at position: SourcePosition? = nil) async throws -> ReadingSnapshot {
        try await showPage(index, at: position, originalSelection: nil)
    }

    func showPage(
        _ index: Int, at position: SourcePosition?, originalSelection: UUID?,
        ifCurrent: () -> Bool = { true },
        keepingCurrentIf superseded: () -> Bool = { false }
    ) async throws -> ReadingSnapshot {
        let grant = try permit()
        guard !(originalSelection == nil ? editingBlocked : viewportBlocked) else { throw ReadingError.stale }
        guard let source = content?.source else { throw ReadingError.empty }
        if let originalSelection, navigation != originalSelection { throw ReadingError.stale }
        let id = originalSelection ?? UUID()
        navigation = id
        let page = try await source.readingPage(at: index)
        try Task.checkCancellation()
        try validate(grant)
        guard navigation == id, !(originalSelection == nil ? editingBlocked : viewportBlocked),
            let content, content.source === source, ifCurrent()
        else { throw ReadingError.stale }
        if superseded() { return content.reading }
        let location = position ?? page.start
        guard page.contains(location) else { throw ReadingError.invalidPosition }
        if originalSelection != nil {
            guard content.reading.mode == .original else { throw ReadingError.stale }
            guard page.mapsSelection(at: location.offset) else { throw ReadingError.invalidPosition }
        }
        content.reading.page = page
        content.reading.anchor = location
        content.retireReview()
        return content.reading
    }

    public func visit(
        _ bookmark: PersonalBookmark, in store: LibraryStore, resolution: RevisionResolution = .automatic
    ) async throws -> BookmarkVisit {
        try Task.checkCancellation()
        let access = try bookmarkAccess(in: store)
        try access.require(bookmark)
        guard !editingBlocked, let source = content?.source, let anchor = content?.reading.anchor,
            let mode = content?.reading.mode
        else { throw ReadingError.stale }
        let ticket = UUID()
        navigation = ticket
        let target = try await access.target(bookmark.id, in: store, source: source, resolution: resolution)
        try Task.checkCancellation()
        try requireOpening(access.opening)
        guard ticket == navigation, !editingBlocked, let content, content.reading.anchor == anchor,
            content.reading.mode == mode
        else { throw ReadingError.stale }
        switch target {
        case .question(let match):
            return .needsChoice(match)
        case .page(let page, let point):
            guard page.contains(point) else { throw ReadingError.invalidPosition }
            content.reading.page = page
            content.reading.anchor = point
            content.retireReview()
            return .displayed
        }
    }

    // Keep the PDF in its processing context. A close, lock or successful
    // replacement during comparison must also retire the answer.
    func matchingDisplay(
        _ attempt: RefreshAttempt, comparing comparison: SourcePDF.Comparison, in store: LibraryStore
    ) async -> DisplayMatch? {
        guard content?.linkedLibrary === store, content?.reading.origin == .linked,
            content?.reading.document == attempt.document, let revision = content?.reading.revision,
            attempt.withdrawn.contains(revision),
            let source = content?.source, canPresentMetadata,
            let match = try? await source.match(comparison, requestedBy: attempt.permit),
            content?.source === source, let linkedLease, let current
        else { return nil }
        return try? DisplayMatch(revision: revision, lease: linkedLease, permit: current, match: match)
    }

    public func originalBytes(for revision: UUID) throws(ReadingError) -> Data {
        _ = try permit()
        guard let content else { throw .empty }
        guard revision == content.reading.revision else { throw .stale }
        return content.bytes
    }

    @discardableResult
    public func perform(_ command: ReadingCommand) throws(ReadingError) -> ReadingSnapshot {
        _ = try permit()
        guard let content else { throw .empty }
        if editingBlocked {
            switch command {
            case .move where viewportBlocked: throw .stale
            case .mode, .style, .appearance: throw .stale
            default: break
            }
        }
        switch command {
        case .read, .inspect: break
        case .move(let revision, let position):
            guard revision == content.reading.revision else { throw .stale }
            guard content.reading.page.contains(position) else { throw .invalidPosition }
            content.reading.anchor = position
        case .mode(let mode):
            if mode == .reader && !content.reading.summary.allowsCopy { throw .restricted }
            content.reading.mode = mode
        case .style(let style):
            guard style.isValid else { throw .invalidStyle }
            content.reading.style = style
        case .appearance(let appearance):
            content.reading.appearance = appearance
        case .copy:
            guard content.reading.summary.allowsCopy else { throw .restricted }
        case .print, .share, .export:
            throw .restricted
        }
        return content.reading
    }
}

extension ReadingPage {
    /// Running headers and omitted lines have no exact destination in Reader.
    package func mapsSelection(at offset: Int) -> Bool {
        blocks.contains { block in
            block.fragments.contains { NSLocationInRange(offset, $0.sourceRange) }
        }
    }
}

@MainActor
public protocol ReadingSurface: AnyObject {
    func clearReading()
}

extension WindowSession {
    /// Window-level state such as a failed open can exist before a page.
    /// Keep a weak registration across unlocks, independently of any revision.
    package func bindWindow(_ surface: any ReadingSurface) {
        guard !isClosed else { return }
        windowSurfaces.add(surface)
    }

    public func bind(_ surface: any ReadingSurface, to revision: UUID) throws(ReadingError) {
        guard try perform(.read).revision == revision else { throw .stale }
        surfaces.add(surface)
    }
}

// Keep permit revocation synchronous on the releasing thread. Only view cleanup
// needs to hop to the main actor if the last owner disappears on another executor.
@MainActor
private final class ReadingSurfaces {
    private let views = NSHashTable<AnyObject>.weakObjects()

    isolated deinit { clear() }

    func add(_ surface: any ReadingSurface) {
        views.add(surface)
    }

    var unfinishedBookmarks: WindowBookmarks? {
        for case let bookmarks as WindowBookmarks in views.allObjects where bookmarks.hasPendingWrites {
            return bookmarks
        }
        return nil
    }

    var unfinishedProgress: WindowProgress? {
        for case let queue as WindowProgress in views.allObjects {
            if queue.status == .saving || queue.status == .failed { return queue }
        }
        return nil
    }

    var focuses: Set<UUID> {
        Set(views.allObjects.compactMap { ($0 as? ReadingPresentation)?.focus?.id })
    }

    var hasPendingOriginalPosition: Bool {
        views.allObjects.contains { ($0 as? ReadingPresentation)?.hasPendingOriginalPosition == true }
    }

    var pendingOriginalWrite: ReadingPresentation? {
        for case let display as ReadingPresentation in views.allObjects
        where display.progress.document != nil && display.hasPendingOriginalPosition {
            return display
        }
        return nil
    }

    func clear(keepingBindings: Bool = false) {
        let bound = views.allObjects
        if !keepingBindings { views.removeAllObjects() }
        for case let surface as any ReadingSurface in bound {
            surface.clearReading()
        }
    }
}

public struct ReadingSlice: Sendable {
    public let revision: UUID
    public let pages: Range<Int>
    fileprivate let opening: UUID
    fileprivate let flow: ReadingFlow
}

extension WindowSession {
    /// A fallback when a later preparation task is cancelled. Only use the
    /// already extracted, committed page of this authorized opening.
    func committedPage(for revision: UUID, at index: Int) throws(ReadingError) -> ReadingSlice {
        let current = try perform(.read)
        guard let content, current.revision == revision,
            current.mode == .reader, current.page.index == index
        else { throw .stale }
        return ReadingSlice(
            revision: revision, pages: index..<(index + 1), opening: content.id,
            flow: ReadingFlow(pages: [current.page]))
    }

    public func slice(pages: Range<Int>, for revision: UUID) async throws -> ReadingSlice {
        let grant = try permit()
        guard let content else { throw ReadingError.empty }
        let snapshot = content.reading
        guard snapshot.revision == revision else { throw ReadingError.stale }
        guard pages.lowerBound >= 0, !pages.isEmpty, pages.upperBound <= snapshot.summary.pageCount
        else { throw PDFReadError.pageOutOfBounds }
        guard pages.count <= 32 else { throw PDFReadError.tooLarge }
        let flow = try await content.source.flow(in: pages, visible: snapshot.page)
        try Task.checkCancellation()
        try validate(grant)
        guard self.content === content else { throw ReadingError.stale }
        return ReadingSlice(revision: revision, pages: pages, opening: content.id, flow: flow)
    }

    public func read(_ slice: ReadingSlice) throws(ReadingError) -> ReadingFlow {
        _ = try permit()
        guard content?.id == slice.opening else { throw .stale }
        return slice.flow
    }

    /// AppKit can query selection and viewport during layout. Do not clear the
    /// mounted text from inside those calls if the idle alarm is still queued.
    package func presentedFlow(for slice: ReadingSlice) -> ReadingFlow? {
        guard content?.id == slice.opening, presentationPermit != nil else { return nil }
        return slice.flow
    }

    /// Scrolling is an observation of existing content. It must never supersede
    /// a pending open or intentional navigation by acquiring its own ticket.
    func observeViewport(
        _ position: SourcePosition, within slice: ReadingSlice?, stillCurrent: () -> Bool
    ) async throws -> ReadingSnapshot {
        let current = try perform(.read)
        let grant = try permit()
        guard let content, !viewportBlocked else { throw ReadingError.stale }
        let ticket = navigation
        let page: ReadingPage
        switch current.mode {
        case .reader:
            guard let slice,
                let drawn = try read(slice).sourcePages.first(where: { $0.index == position.page })
            else { throw ReadingError.stale }
            page = drawn
        case .original:
            page = try await content.source.readingPage(at: position.page)
        }
        try Task.checkCancellation()
        try validate(grant)
        guard stillCurrent(), self.content === content, !viewportBlocked, ticket == navigation,
            current.mode == content.reading.mode, current.anchor == content.reading.anchor
        else { throw ReadingError.stale }
        guard page.contains(position) else { throw ReadingError.invalidPosition }
        content.reading.page = page
        content.reading.anchor = position
        return content.reading
    }
}

extension SourcePDF {
    // Yield the extraction queue to other windows between pages.
    nonisolated fileprivate func flow(in range: Range<Int>, visible: ReadingPage) async throws -> ReadingFlow
    {
        var result: [ReadingPage] = []
        var length = 0
        var count = 0
        for index in range {
            try Task.checkCancellation()
            let page = index == visible.index ? visible : try await readingPage(at: index)
            count += page.blocks.count
            length += page.blocks.reduce(0) { $0 + $1.text.utf16.count }
            guard length <= 320_000, count <= 16_384 else { throw PDFReadError.tooLarge }
            result.append(page)
        }
        return ReadingFlow(pages: result)
    }
}

extension WindowSession {
    public func setUpPrivateLibrary() async throws(ReadingError) {
        try await authorize(request: nil, setup: true)
    }
}
