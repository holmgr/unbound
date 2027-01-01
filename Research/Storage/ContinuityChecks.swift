import CryptoKit
import Foundation

@main
enum ContinuityChecks {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root, scope: .protected)
        let key = SymmetricKey(size: .bits256)
        let permit = SessionPermit(key: key)
        defer { permit.revoke() }
        try await store.validateKey(key)
        try await store.trialRecord(setup: true, permit: permit)
        try await store.trialRecord(setup: false, permit: permit)
        let folder = root.appending(component: "Protected.noindex")
        try FileManager.default.moveItem(at: folder, to: root.appending(component: "saved"))
        let replacement = LibraryStore(root: root, scope: .protected)
        try await replacement.validateKey(key)
        do {
            try await replacement.trialRecord(setup: false, permit: permit)
            fatalError("Replacement catalog incorrectly accepted")
        } catch StorageFailure.corrupt {}
        print("Trial continuity checks passed")
    }
}
