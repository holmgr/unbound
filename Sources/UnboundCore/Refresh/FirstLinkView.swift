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
            let current = try db.document(document).revision(revision)
            guard current.response.policy.allowsStorage else { throw ReadingError.restricted }
            guard current.body?.id == installed.body, current.response == installed.response else {
                throw ReadingError.stale
            }
        }
    }
}
