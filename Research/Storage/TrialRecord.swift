import Foundation

extension LibraryStore {
    /// A random fixture token must match on both sides of the earlier store.
    /// Key validation alone can initialize an empty replacement catalog.
    func trialRecord(setup: Bool, permit: SessionPermit) throws {
        let ordinary = root.appending(component: "Ordinary.noindex")
        let marker = ordinary.appending(component: "trial")
        if setup {
            try FileManager.default.createDirectory(at: ordinary, withIntermediateDirectories: true)
            try Data(UUID().uuidString.utf8).write(to: marker, options: .withoutOverwriting)
        }
        let bytes = try Data(contentsOf: marker)
        guard let id = UUID(uuidString: String(decoding: bytes, as: UTF8.self)) else {
            throw StorageFailure.corrupt
        }
        try CatalogDatabase.transaction(files, setup ? .write : .read, permit: permit) { catalog in
            if setup { try catalog.put(bytes, id: id, kind: .window) }
            guard try catalog.read(id, kind: .window) == bytes else { throw StorageFailure.corrupt }
        }
    }
}
