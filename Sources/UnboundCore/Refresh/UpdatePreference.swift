import Foundation

public enum UpdatePreference: String, Codable, Sendable {
    case automatic, manualOnly
}

extension LibraryStore {
    public func setUpdates(_ preference: UpdatePreference, for id: UUID, permit: SessionPermit) async throws {
        try permit.require(scope)
        try CatalogDatabase.transaction(files, .write, permit: permit) { db in
            var document = try db.document(id)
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
