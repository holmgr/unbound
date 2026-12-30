import Foundation

extension StoredFile {
    fileprivate func savedReading(for window: UUID?) throws -> ReadingRecord {
        guard let record = window.flatMap({ history.windows[$0] }) ?? history.focused[current],
            record.style.isValid, revisions[record.revision] != nil
        else { throw StorageFailure.corrupt }
        return record
    }

    /// Check before mapping, before showing choices and inside the accepting transaction.
    /// A more recent reading position requires a new decision too.
    func previousReading(for offer: LocalReplacement) throws -> ReadingRecord {
        guard case .saved(_, let restoring, let expected) = offer.basis,
            id == offer.context.document, access == offer.access?.generation
        else { throw ReadingError.stale }
        let previous = try savedReading(for: restoring ? offer.context.window : nil)
        guard previous.revision == offer.context.displayed,
            previous.order.process == expected.process, previous.order.windowOrder == expected.windowOrder
        else { throw ReadingError.stale }
        return previous
    }

    fileprivate func readCandidate(_ selection: URL?, using files: LocalFiles, permit: SessionPermit)
        async throws -> LocalSnapshot
    {
        if let selection {
            guard pathKey == Self.key(for: selection) else { throw ReadingError.stale }
            return try await files.read(selection, permit: permit)
        }
        return try await files.read(bookmark: bookmark, permit: permit)
    }
}

extension LibraryStore {
    /// Capture the listing lifetime in the same store turn as the lookup.
    /// Forgetting or relinking before the window learns the ID invalidates it.
    func replacementSource(
        _ document: UUID?, file: URL?, permit: SessionPermit, expecting generation: UUID? = nil
    ) throws
        -> (StoredFile, ListingLifetime)?
    {
        let saved: StoredFile
        if let document {
            saved = try localFile(document, permit: permit)
        } else if let file, let known = try localFile(at: file, permit: permit) {
            saved = known
        } else {
            return nil
        }
        if let generation, saved.access != generation { throw ReadingError.stale }
        if let file, StoredFile.key(for: file) != saved.pathKey { return nil }
        return (saved, changes.lifetime(for: saved.id))
    }
}

extension WindowSession {
    /// A different path is a relink, which requires the original digest. Only
    /// the remembered location can suggest an update on its own.
    public func reviewSavedChange(
        _ document: UUID? = nil, choosing file: URL? = nil, in store: LibraryStore,
        using files: LocalFiles, restoring: Bool = false, identified: @MainActor (UUID) -> Void = { _ in }
    ) async throws -> LocalReplacement? {
        try await reviewSavedChange(
            document, choosing: file, in: store, using: files, restoring: restoring, expecting: nil
        ) { identified($0.document) }
    }

    package func reviewSavedChange(
        _ document: UUID?, choosing file: URL?, in store: LibraryStore, using files: LocalFiles,
        restoring: Bool, expecting generation: UUID?, identified: @MainActor (SavedFileMatch) -> Void
    ) async throws -> LocalReplacement? {
        let grant = try permit()
        try grant.require(store.scope)
        let ticket = try beginOpen()
        let window = id
        let source = try await duringOpen(ticket) {
            try await store.replacementSource(document, file: file, permit: grant, expecting: generation)
        }
        try validate(grant)
        try requirePending(ticket)
        try Task.checkCancellation()
        guard let (saved, lifetime) = source else { return nil }
        guard lifetime.isCurrent else { throw ReadingError.stale }
        identified(SavedFileMatch(saved))
        let proposal = try await duringOpen(ticket) { () async throws -> LocalReplacement? in
            let previous = try saved.savedReading(for: restoring ? window : nil)
            let snapshot = try await saved.readCandidate(file, using: files, permit: grant)
            let digest = snapshot.source.digest
            guard saved.pathKey == StoredFile.key(for: snapshot.source.url),
                saved.revisions[previous.revision] != digest
            else { return nil }
            _ = try await SourcePDF.validate(data: snapshot.bytes, permit: grant)
            let context = RevisionContext(
                permit: grant, window: window, document: saved.id, displayed: previous.revision)
            return LocalReplacement(
                id: saved.revisions.first(where: { $0.value == digest })?.key ?? UUID(),
                context: context, digest: digest,
                basis: .saved(ticket: ticket, restoring: restoring, order: previous.order),
                lifetime: lifetime,
                access: LocalAccess(store: store, generation: saved.access))
        }
        try validate(grant)
        try requirePending(ticket)
        try Task.checkCancellation()
        guard lifetime.isCurrent else { throw ReadingError.stale }
        return proposal
    }

    @discardableResult
    public func acceptSavedChange(
        _ offer: LocalReplacement, selecting file: URL? = nil, using files: LocalFiles,
        resolution: RevisionResolution = .automatic
    ) async throws -> RevisionResult {
        let grant = offer.context.permit
        try validate(grant)
        guard offer.isCurrent, offer.context.window == id, case .saved(let ticket, _, _) = offer.basis,
            var access = offer.access
        else { throw ReadingError.stale }
        try requirePending(ticket)
        let store = access.store
        let (snapshot, previous) = try await duringOpen(ticket) {
            let saved = try await store.localFile(offer.document, permit: grant)
            let previous = try saved.previousReading(for: offer)
            let snapshot = try await saved.readCandidate(file, using: files, permit: grant)
            guard saved.pathKey == StoredFile.key(for: snapshot.source.url),
                snapshot.source.digest == offer.digest
            else { throw ReadingError.stale }
            return (snapshot, previous)
        }
        try requirePending(ticket)
        try validate(grant)
        let mapped = try await duringOpen(ticket) {
            let result = try await RevisionTarget.resolve(
                previous.passage, in: snapshot.bytes, permit: grant, resolution: resolution, prior: nil
            ) {
                try grant.check()
                try Task.checkCancellation()
            }
            // A question returns without entering the accepting transaction.
            // The read or mapping may have outlasted the selected file or passage.
            if case .needsChoice = result {
                let latest = try await store.localFile(offer.document, permit: grant)
                _ = try latest.previousReading(for: offer)
            }
            return result
        }
        try requirePending(ticket)
        try validate(grant)
        try Task.checkCancellation()
        guard offer.isCurrent else { throw ReadingError.stale }
        switch mapped {
        case .needsChoice(let choices): return .needsChoice(choices)
        case .position(let position):
            access.renewedBookmark = try await duringOpen(ticket) {
                try await files.makeBookmark(for: snapshot.source, permit: grant)
            }
            var request = OpenPDF(
                data: snapshot.bytes, document: offer.document, revision: offer.id,
                position: position, mode: previous.mode)
            request.style = previous.style
            request.local = snapshot.source
            request.localChange = LocalChange(offer: offer, previous: previous)
            request.remembered = access
            let reading = try await open(request, ticket: ticket)
            return .displayed(reading.revision)
        }
    }
}
