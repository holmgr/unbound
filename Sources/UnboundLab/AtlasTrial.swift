import Darwin
import Foundation
import UnboundCore
import UnboundFixtures

private struct MemorySample {
    let current: UInt64
    let peak: Int64

    init() throws {
        var info = task_vm_info_data_t()
        let capacity = MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &info) { value in
            value.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS, info.phys_footprint > 0, info.ledger_phys_footprint_peak > 0
        else { throw TrialError.setup }
        current = info.phys_footprint
        peak = info.ledger_phys_footprint_peak
    }
}

extension Experiment {
    static func atlas(_ mode: String) async throws {
        let id = try readMarker()
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser
        let root = home.appending(path: "Library/Caches/AtlasTrials").appending(component: id.uuidString)
        guard root.resolvingSymlinksInPath().path.hasPrefix(home.path + "/Library/Caches/AtlasTrials/")
        else { throw TrialError.scope }
        let file = root.appending(component: "Atlas.pdf")
        let store = LibraryStore(root: root, scope: .ordinary)
        if mode == "atlas-setup" {
            try manager.createDirectory(at: root, withIntermediateDirectories: true)
            do { try await installAtlas(file, store: store) } catch {
                try? manager.removeItem(at: root)
                throw error
            }
        } else if mode == "atlas-cleanup" {
            try manager.removeItem(at: root)
        } else {
            let bootstrap = WindowSession(scope: .ordinary)
            let ids = try await store.documentIDs(permit: bootstrap.permit())
            bootstrap.close()
            guard ids.count == 1, let document = ids.first else { throw TrialError.setup }
            guard mode == "atlas-read" else { throw TrialError.unsupported }
            for index in 1...20 {
                let owner = WindowSession(scope: .ordinary)
                let reading = try await owner.openSaved(document, from: store)
                guard reading.page.warning == .graphics, reading.summary.pageCount == 32 else {
                    throw TrialError.storage
                }
                let active = try MemorySample()
                owner.close()
                let closed = try MemorySample()
                print("LAB:memory:\(index):\(active.current):\(closed.current):\(closed.peak)")
            }
        }
        print("LAB:atlas")
    }

    private static func installAtlas(_ file: URL, store: LibraryStore) async throws {
        let owner = WindowSession(scope: .ordinary)
        defer { owner.close() }
        let bytes = try await Task.detached {
            let data = ScaleManual.illustrated()
            try data.write(to: file)
            return data
        }.value
        guard bytes.count >= 100 * 1024 * 1024 else { throw TrialError.setup }
        let source = try PublisherURL("https://manuals.example.com/atlas")
        let time = Date()
        let response = Representation(
            effective: source, headers: ["Cache-Control": "public, max-age=3600"],
            requested: time, received: time)
        let transfer = try await store.startLink(source, response: response, permit: owner.permit())
        try await store.append(bytes, to: transfer.ticket)
        let saved = try await store.finishLink(transfer)
        guard saved.item.reuse == .offline else { throw TrialError.storage }
    }

}
