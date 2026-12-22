import Foundation

struct RevisionContext: Sendable {
    let permit: SessionPermit
    let window: UUID
    let document: UUID
    let displayed: UUID
}

public struct RevisionChoice: Identifiable, Sendable {
    public enum Action: Sendable { case viewUpdate, rollback }
    public let id: UUID
    public let action: Action
    public let isDeferred: Bool
    public let verifiedAt: Date
    public let reuse: Reuse
    let context: RevisionContext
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
    func canOfferUpdate(to context: RevisionContext) throws -> Bool {
        guard id == context.document else { throw ReadingError.stale }
        _ = try revision(context.displayed)
        guard onlineChange == nil, publisher != context.displayed else { return false }
        let latest = try revision(publisher)
        return latest.response.policy.allowsStorage
    }
}

extension LibraryStore {
    func choices(_ context: RevisionContext) throws -> [RevisionChoice] {
        let record = try CatalogDatabase.transaction(files, .read, permit: context.permit) {
            try $0.document(context.document)
        }
        guard try record.canOfferUpdate(to: context) else { return [] }
        let target = try record.revision(record.publisher)
        let policy = target.response.policy
        let available = try hasBody(target, permit: context.permit)
        try context.permit.check()
        return [
            RevisionChoice(
                id: target.id, action: .viewUpdate, isDeferred: record.deferred?[context.window] == target.id,
                verifiedAt: policy.verifiedAt,
                reuse: available ? policy.reuse(at: now()) : .connectionRequired,
                context: context)
        ]
    }

    func postpone(_ choice: RevisionChoice) throws {
        let context = choice.context
        try CatalogDatabase.transaction(files, .write, permit: context.permit) { db in
            var record = try db.document(context.document)
            guard choice.action == .viewUpdate, choice.id == record.publisher,
                try record.canOfferUpdate(to: context)
            else { throw ReadingError.stale }
            var deferred = record.deferred?.filter { $0.value == choice.id } ?? [:]
            deferred[context.window] = choice.id
            record.deferred = deferred
            try db.save(record)
        }
    }
}
