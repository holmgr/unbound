import Foundation

public enum UpdatePreference: String, Codable, Sendable {
    case automatic, manualOnly
}

extension LibraryStore {
    public func setUpdates(_ preference: UpdatePreference, for id: UUID, permit: SessionPermit) async throws {
        try permit.require(scope)
        try CatalogDatabase.transaction(files, .write, permit: permit) { db in
            var document = try db.document(id)
            // The scheduler can also be running in another store or process.
            // Re-enabling future checks cannot revive the superseded request.
            if preference == .manualOnly, let automatic = document.automaticRefreshID,
                automatic == document.refreshID
            {
                document.refreshID = nil
            }
            document.updatePreference = preference
            try db.save(document)
        }
        if preference == .manualOnly { await checks.stopAutomatic(for: id) }
        await changes.changedLink(id, in: self)
        try permit.check()
    }
}

extension StoredDocument {
    // Older experimental catalogs have no record of consent to a schedule.
    var updates: UpdatePreference { updatePreference ?? .manualOnly }
}
