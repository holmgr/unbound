import Foundation

extension LibraryStore {
    func proposeReplacement(
        context: RevisionContext, prior: LocalSource, digest: Data, opening: UUID
    ) throws -> LocalReplacement {
        let saved = try localFile(context.document, permit: context.permit)
        guard saved.pathKey == StoredFile.key(for: prior.url),
            saved.revisions[context.displayed] == prior.digest
        else { throw ReadingError.stale }
        // Two windows reviewing the same bytes must converge on one revision,
        // even when one has already accepted the change.
        let id = saved.revisions.first(where: { $0.value == digest })?.key ?? UUID()
        return LocalReplacement(
            id: id, context: context, digest: digest, basis: .displayed(opening),
            lifetime: changes.lifetime(for: saved.id),
            access: LocalAccess(store: self, generation: saved.access))
    }

    /// The new bookmark, mapped anchor, default revision and accepting window
    /// form a single commit. Other windows continue to own their snapshots.
    func acceptFile(_ change: LocalChange, request: OpenPDF, edit: ProgressEdit) throws -> UUID {
        let offer = change.offer
        let context = offer.context
        guard let access = request.remembered, access.store === self,
            access.generation == offer.access?.generation, let bookmark = access.renewedBookmark,
            let source = request.local, source.digest == offer.digest, let file = edit.file,
            edit.permit === context.permit, edit.window == context.window, edit.document == context.document,
            edit.intent == .focusedNavigation, edit.record.revision == offer.id, file.digest == offer.digest
        else { throw ReadingError.stale }
        let committed = { [self] in
            changes.replacedLocal(edit.document, in: self, from: edit.permit)
            checkpoint(.committedActivation)
        }
        return try CatalogDatabase.transaction(files, .write, permit: edit.permit, didCommit: committed) {
            db in
            var latest = try db.local(edit.document)
            guard latest.access == access.generation, latest.pathKey == StoredFile.key(for: source.url),
                latest.revisions[context.displayed] != nil,
                latest.revisions[offer.id].map({ $0 == file.digest }) ?? true
            else { throw ReadingError.stale }
            if case .saved = offer.basis { _ = try latest.previousReading(for: offer) }
            var departures = latest.history.departures ?? [:]
            departures[context.window, default: [:]][context.displayed] = change.previous.passage.position
            latest.history.departures = departures
            latest.access = UUID()
            latest.bookmark = bookmark
            latest.current = offer.id
            latest.revisions[offer.id] = file.digest
            latest.lastRead = now()
            latest.history.record(edit, allowText: file.allowsCopy)
            try db.save(latest)
            try db.follow(edit)
            checkpoint(.willCommitActivation)
            try change.cancellation.check(permit: edit.permit)
            return latest.access
        }
    }
}
