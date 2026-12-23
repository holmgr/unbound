import Foundation

/// A newly downloaded response can serve its own request, including
/// no-cache and no-store. Never turn it into a reusable open capability.
struct FirstLinkView: Sendable {
    let permit: SessionPermit
    let ticket: UUID
    let installation: Installation?

    struct Installation: Sendable {
        let store: LibraryStore
        let body: UUID
        let response: Representation
    }

    func require(_ grant: SessionPermit, ticket: OpenTicket?) throws {
        guard grant === permit, ticket?.id == self.ticket else { throw ReadingError.stale }
        try grant.check()
    }
}

extension LibraryStore {
    func validateInstallation(
        _ installed: FirstLinkView.Installation, document: UUID, revision: UUID, permit: SessionPermit
    ) throws {
        try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            let record = try db.document(document)
            let current = try record.revision(revision)
            let response = current.response
            guard response.policy.allowsStorage else { throw ReadingError.restricted }
            guard current.body?.id == installed.body else { throw ReadingError.stale }
            if response != installed.response {
                // A second window can revalidate these exact bytes before
                // the originating window finishes layout. Accept only the
                // same target, validators and mandatory reuse restrictions.
                let sent = installed.response.conditions(for: response.effective)
                guard record.publisher == revision, record.validatedBy != nil,
                    !sent.isEmpty, sent == response.conditions(for: response.effective),
                    response.policy.reconfirmsNoCache(installed.response.policy)
                else { throw ReadingError.stale }
            }
        }
    }
}
