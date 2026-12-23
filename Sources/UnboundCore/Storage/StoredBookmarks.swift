import Foundation

/// A document's bookmarks have their own authenticated payload. Moving the
/// viewport never has to decode and re-encrypt all of its saved passages.
struct StoredBookmark: Codable, Equatable, Sendable {
    let id: UUID
    let revision: UUID
    let savedAt: Date
    var passage: Passage
}

struct StoredBookmarks: Codable, Sendable {
    let source: WindowDestination
    var entries: [StoredBookmark] = []

    var document: UUID {
        switch source {
        case .local(let id), .linked(let id): id
        }
    }

    mutating func limitText(using link: StoredDocument) throws -> Bool {
        guard source == .linked(link.id) else { throw StorageFailure.corrupt }
        var changed = false
        for i in entries.indices {
            let rule = try link.revision(entries[i].revision).response.policy
            if !rule.allowsQuotedAnchors, entries[i].passage.quote != nil {
                entries[i].passage = entries[i].passage.coordinatesOnly()
                changed = true
            }
        }
        return changed
    }

    func validate(document: UUID) throws {
        guard self.document == document, !entries.isEmpty else { throw StorageFailure.corrupt }
        var seen = Set<UUID>()
        var positions: [UUID: Set<SourcePosition>] = [:]
        for entry in entries {
            let point = entry.passage.position
            guard point.page >= 0, point.offset >= 0, seen.insert(entry.id).inserted,
                positions[entry.revision, default: []].insert(point).inserted
            else { throw StorageFailure.corrupt }
        }
    }
}

extension CatalogDatabase {
    func storedBookmarks(_ id: UUID) throws -> StoredBookmarks? {
        guard let data = try read(id, kind: .bookmarks) else { return nil }
        guard let set = try? JSONDecoder().decode(StoredBookmarks.self, from: data)
        else { throw StorageFailure.corrupt }
        try set.validate(document: id)
        return set
    }

    func verifyBookmarks(_ id: UUID) throws {
        guard let set = try storedBookmarks(id) else { throw StorageFailure.corrupt }
        switch set.source {
        case .linked:
            let link = try document(id)
            for entry in set.entries { _ = try link.revision(entry.revision) }
        case .local:
            let file = try local(id)
            guard set.entries.allSatisfy({ file.revisions[$0.revision] != nil })
            else { throw StorageFailure.corrupt }
        }
    }

    func save(_ set: StoredBookmarks) throws {
        if set.entries.isEmpty {
            try remove(set.document, kind: .bookmarks)
            return
        }
        try set.validate(document: set.document)
        try put(JSONEncoder().encode(set), id: set.document, kind: .bookmarks)
    }

    // Persist restrictions together with the new policy and withdrawal of
    // stored bytes. Reading an outstanding policy journal also applies this
    // restriction in memory, even before a failed write can be retried.
    func limitBookmarks(using link: StoredDocument) throws {
        guard link.revisions.values.contains(where: { !$0.response.policy.allowsQuotedAnchors }),
            var set = try storedBookmarks(link.id), try set.limitText(using: link)
        else { return }
        try save(set)
    }
}
