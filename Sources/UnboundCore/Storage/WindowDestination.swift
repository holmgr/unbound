import Foundation

/// A scene carries only an opaque window ID. The destination is resolved
/// inside the authorized library, with normal open checks still required.
public enum WindowDestination: Codable, Equatable, Sendable {
    case local(UUID)
    case linked(UUID)
}

extension WindowSession {
    public func destination(in store: LibraryStore) async throws -> WindowDestination? {
        let grant = try permit()
        try grant.require(store.scope)
        let destination = try await store.destination(for: id, permit: grant)
        try validate(grant)
        try Task.checkCancellation()
        return destination
    }
}

struct WindowRecord: Codable, Sendable {
    let id: UUID
    let order: InputOrder
    let destination: WindowDestination
}

extension CatalogDatabase {
    func window(_ id: UUID) throws -> WindowRecord? {
        guard let data = try read(id, kind: .window) else { return nil }
        guard let record = try? JSONDecoder().decode(WindowRecord.self, from: data),
            record.id == id
        else { throw StorageFailure.corrupt }
        return record
    }

    /// The order spans documents, so an older asynchronous save to another
    /// PDF can update its history but cannot redirect this scene.
    func follow(_ edit: ProgressEdit) throws {
        let prior = try window(edit.window)
        let order = edit.outgoingOrder ?? edit.record.order
        guard order.follows(prior?.order, by: \.windowOrder) else { return }
        let destination: WindowDestination = edit.file == nil ? .linked(edit.document) : .local(edit.document)
        let record = WindowRecord(id: edit.window, order: order, destination: destination)
        try put(JSONEncoder().encode(record), id: edit.window, kind: .window)
    }
}

extension LibraryStore {
    fileprivate func destination(for window: UUID, permit: SessionPermit) throws -> WindowDestination? {
        try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            try db.window(window)?.destination
        }
    }
}
