import Foundation

/// A per-library allowance in decimal bytes, matching Finder's units.
public struct DownloadLimit: Hashable, Sendable {
    public static let standard = DownloadLimit(megabytes: 2_000)
    public static let presets = [250, 500, 1_000, 2_000, 5_000, 10_000, 20_000].map(
        DownloadLimit.init(megabytes:))
    public let bytes: Int

    private init(megabytes: Int) { bytes = megabytes * 1_000_000 }

    public init?(bytes: Int) {
        guard (1...100_000_000_000).contains(bytes) else { return nil }
        self.bytes = bytes
    }

    /// The one preference row uses a fixed slot and its own sealing context.
    static let key = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5))
}

extension CatalogDatabase {
    func downloadLimit() throws -> DownloadLimit {
        let keys = try ids(.downloadLimit)
        guard !keys.isEmpty else { return .standard }
        guard keys == [DownloadLimit.key],
            let data = try read(DownloadLimit.key, kind: .downloadLimit),
            let bytes = try? JSONDecoder().decode(Int.self, from: data),
            let limit = DownloadLimit(bytes: bytes)
        else { throw StorageFailure.corrupt }
        return limit
    }

    func save(_ limit: DownloadLimit) throws {
        _ = try downloadLimit()
        let data = try JSONEncoder().encode(limit.bytes)
        try put(data, id: DownloadLimit.key, kind: .downloadLimit)
    }
}
