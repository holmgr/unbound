import Foundation

public enum StorageFailure: String, Error, Sendable {
    case corrupt, notFound, tooLarge, unavailable, outOfSpace, downloadLimit, conflict, incompatible
}

enum StoredRecord: Sendable {
    case library
    case catalog(UUID)
    case local(UUID)
    case window(UUID)
    case recovery(UUID)
    case downloadLimit(UUID)
    case bookmarks(UUID)
    case policy(UUID)
    case chunk(UUID, Int)
    case end(UUID, Int)

    var context: Data {
        let role: String
        switch self {
        case .library: role = "library"
        case .catalog(let id): role = "catalog/\(id.uuidString)"
        case .window(let id): role = "window/\(id.uuidString)"
        case .local(let id): role = "local/\(id.uuidString)"
        case .recovery(let id): role = "recovery/\(id.uuidString)"
        case .downloadLimit(let id): role = "downloadLimit/\(id.uuidString)"
        case .bookmarks(let id): role = "bookmarks/\(id.uuidString)"
        case .policy(let id): role = "policy/\(id.uuidString)"
        case .chunk(let id, let index): role = "body/\(id.uuidString)/\(index)"
        case .end(let id, let count): role = "end/\(id.uuidString)/\(count)"
        }
        return Data("Unbound/1/protected/\(role)".utf8)
    }
}
