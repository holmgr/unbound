import Foundation

struct RevisionContext: Sendable {
    let permit: SessionPermit
    let window: UUID
    let document: UUID
    let displayed: UUID
}

public struct RevisionChoice: Identifiable, Sendable {
    public enum Action: Sendable { case viewUpdate, rollback }
    package let inspection = UUID()
    package var document: UUID { context.document }
    public let id: UUID
    public let action: Action
    public let isDeferred: Bool
    public let hasPreviousPosition: Bool
    public let verifiedAt: Date
    public let reuse: Reuse
    // Capture on the store actor with the policy, before returning to the UI.
    var lifetime: ListingLifetime
    let context: RevisionContext
    let downloadGeneration: UUID
}

extension WindowSession {
    func require(_ context: RevisionContext) throws {
        try validate(context.permit)
        let snapshot = try perform(.inspect)
        guard context.window == id, snapshot.document == context.document,
            snapshot.revision == context.displayed
        else { throw ReadingError.stale }
    }

    public func revisionChoices(in store: LibraryStore) async throws -> [RevisionChoice] {
        let reading = try perform(.inspect)
        let context = RevisionContext(
            permit: try permit(), window: id, document: reading.document, displayed: reading.revision)
        let result = try await store.choices(context)
        try require(context)
        return result
    }

    public func later(_ choice: RevisionChoice, in store: LibraryStore) async throws {
        try require(choice.context)
        try await store.postpone(choice)
        try require(choice.context)
    }
}

extension StoredDocument {
    func rollbackOptions(for context: RevisionContext) throws -> [UUID] {
        let retained = try retainedRollbacks(for: context)
        // A withheld publisher copy gets its own slot in Previous Versions.
        return Array(retained.prefix(retained.first == publisher ? 3 : 2))
    }

    func retainedRollbacks(for context: RevisionContext) throws -> [UUID] {
        let saved = ([defaultRevision] + (previousDefaults ?? [])).filter {
            $0 != context.displayed && revisions[$0]?.body != nil
        }
        let withheld = try canOfferUpdate(to: context) ? [] : saved.filter { $0 == publisher }.prefix(1)
        return Array(withheld) + saved.filter { $0 != publisher }
    }

    func canOfferUpdate(to context: RevisionContext) throws -> Bool {
        guard id == context.document else { throw ReadingError.stale }
        _ = try revision(context.displayed)
        return try canOfferUpdate(from: context.displayed)
    }

    func canOfferUpdate(from displayed: UUID) throws -> Bool {
        guard onlineChange == nil, publisher != displayed else { return false }
        let latest = try revision(publisher)
        return latest.response.policy.allowsStorage
    }
}

extension LibraryStore {
    func choices(_ context: RevisionContext) throws -> [RevisionChoice] {
        let record = try CatalogDatabase.transaction(files, .read, permit: context.permit) {
            try $0.document(context.document)
        }
        var items: [(UUID, RevisionChoice.Action)] = []
        if try record.canOfferUpdate(to: context) { items.append((record.publisher, .viewUpdate)) }
        for previous in try record.rollbackOptions(for: context) { items.append((previous, .rollback)) }
        return try items.map { id, action in
            let target = try record.revision(id)
            let policy = target.response.policy
            let available = try hasBody(target, permit: context.permit)
            try context.permit.check()
            return RevisionChoice(
                id: target.id, action: action,
                isDeferred: action == .viewUpdate && record.deferred?[context.window] == target.id,
                hasPreviousPosition: record.history?.departures?[context.window]?[id] != nil,
                verifiedAt: policy.verifiedAt,
                reuse: available ? policy.reuse(at: now()) : .connectionRequired,
                lifetime: changes.readingLifetime(for: record.id, revision: target.id),
                context: context, downloadGeneration: record.downloadGeneration)
        }
    }

    func postpone(_ choice: RevisionChoice, saved: SavedUpdate? = nil) throws {
        let context = choice.context
        try CatalogDatabase.transaction(files, .write, permit: context.permit) { db in
            var record = try db.document(context.document)
            guard record.downloadGeneration == choice.downloadGeneration,
                choice.action == .viewUpdate, choice.id == record.publisher,
                try record.canOfferUpdate(to: context)
            else { throw ReadingError.stale }
            if let saved { _ = try record.previousReading(for: saved) }
            var deferred = record.deferred?.filter { $0.value == choice.id } ?? [:]
            deferred[context.window] = choice.id
            record.deferred = deferred
            try db.save(record)
        }
    }
}
