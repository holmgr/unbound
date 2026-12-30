import Foundation

extension LibraryStore {
    /// Include the prospective publisher and default in the same budget
    /// decision as the new file. Another store cannot spend the same room.
    func admitDownload<T: Sendable>(
        _ installed: BodyReceipt?, permit: SessionPermit,
        registration: (FirstOpen, PublisherRegistration)? = nil,
        record: (CatalogDatabase) throws -> T
    ) async throws -> T {
        var retired = RetiredDownloads()
        var refused = false
        var committed = false
        var complete = true
        let finish = { [files, changes] in
            committed = true
            if let (first, document) = registration { first.registered(document) }
            complete = retired.remove(in: files, changes: changes)
        }
        let result: T
        do {
            result = try CatalogDatabase.transaction(files, .write, permit: permit, didCommit: finish) { db in
                do {
                    let result = try record(db)
                    // Identical intact bytes take no more space. Always apply
                    // a policy change, including in an older over-limit catalog.
                    if let installed {
                        guard try files.downloadSize(installed.id) != nil else {
                            throw StorageFailure.notFound
                        }
                        retired = try db.retainDownloads(in: files, permit: permit, limit: db.downloadLimit())
                    }
                    return result
                } catch {
                    refused = true
                    throw error
                }
            }
        } catch {
            // Discard only a unique new object after a definite refusal
            // inside the write. An ambiguous COMMIT is for recovery.
            if refused, let installed {
                do { try files.remove(installed.id, staged: false) } catch { complete = false }
            }
            // Even a definite refusal may leave a stricter publisher policy to apply.
            if !complete || !committed { needsCleanup() }
            if committed { await notifyRetirement(retired) }
            throw error
        }
        if !complete { needsCleanup() }
        await notifyRetirement(retired)
        try permit.check()
        return result
    }
}
