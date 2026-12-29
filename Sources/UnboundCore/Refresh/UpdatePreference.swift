import Foundation

public enum UpdatePreference: String, Codable, Sendable {
    case automatic, manualOnly
}

extension LibraryStore {
    public func setUpdates(
        _ preference: UpdatePreference, for id: UUID, permit: SessionPermit,
        expecting expected: LibraryItem? = nil
    ) async throws {
        try permit.require(scope)
        try await writeLinkSetting(id, permit: permit, stopAutomatic: preference == .manualOnly) { db in
            var document = try db.document(id)
            // A queued window action can outlive the displayed copy's storage
            // permission even when another process owns the policy change.
            if let expected {
                guard expected.id == id, expected.reuse != .onlineOnly,
                    let copy = document.revisions[expected.revision], copy.id == expected.revision,
                    copy.response.policy.allowsStorage
                else { throw ReadingError.stale }
            }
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
    }
}

extension StoredDocument {
    // Older experimental catalogs have no record of consent to a schedule.
    var updates: UpdatePreference { updatePreference ?? .manualOnly }
}
