import AppKit
import Darwin
import RenderComparison
import UnboundCore
import UnboundFixtures
import UnboundRendering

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
            let files = LocalFiles()
            let cache = mode.hasSuffix("-cache") ? document : nil
            for index in 1...20 {
                let active: UInt64
                if mode == "atlas-read" {
                    let owner = WindowSession(scope: .ordinary)
                    let reading = try await owner.openSaved(document, from: store)
                    guard reading.page.warning == .graphics, reading.summary.pageCount == 32 else {
                        throw TrialError.storage
                    }
                    active = try MemorySample().current
                    owner.close()
                } else {
                    active = try await readAtlas(
                        file: file, files: files, store: store, cache: cache, web: mode.contains("-web-"),
                        scheme: index.isMultiple(of: 2) ? .dark : .light)
                    try await Task.sleep(for: .milliseconds(120))
                }
                let closed = try MemorySample()
                print("LAB:memory:\(index):\(active):\(closed.current):\(closed.peak)")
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

    private static func readAtlas(
        file: URL, files: LocalFiles, store: LibraryStore, cache: UUID?, web: Bool, scheme: Scheme
    ) async throws -> UInt64 {
        let host = window()
        let owner = WindowSession(scope: .ordinary)
        defer {
            owner.close()
            host.close()
        }
        host.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        let reading: ReadingSnapshot
        if let cache {
            reading = try await owner.openSaved(cache, from: store)
        } else {
            reading = try await owner.openFile(file, using: files)
        }
        guard reading.summary.pageCount == 32, reading.page.warning == .graphics else {
            throw TrialError.setup
        }
        let slice = try await owner.slice(pages: 0..<4, for: reading.revision)
        let surface: NSView
        if web {
            let view = WebReaderTrial(frame: bounds, owner: owner)
            surface = view
            host.contentView = view
            try view.display(slice, scheme: scheme, increasedContrast: false)
            try await awaitWeb(view)
            guard try await view.find("Chart 4") else { throw TrialError.web }
        } else {
            let view = NativeReader(frame: bounds, owner: owner)
            surface = view
            host.contentView = view
            try view.display(slice, scheme: scheme, increasedContrast: false)
            try checkInk(draw(view), scheme: scheme)
        }
        let original = OriginalReader(frame: bounds, owner: owner)
        host.contentView = original
        for index in [0, 31] {
            let page = try await owner.showPage(index)
            guard page.page.warning == .graphics else { throw TrialError.original }
            try original.display(reading.revision, at: page.anchor, scheme: scheme)
            guard original.pageIndex == index else { throw TrialError.original }
            try autoreleasepool { try checkChart(draw(original)) }
        }
        // Both views are retained for immediate toggling when the reading sample is taken.
        return try withExtendedLifetime(surface) { try MemorySample().current }
    }

    private static func checkChart(_ bitmap: NSBitmapImageRep) throws {
        guard bitmap.bitsPerSample == 8, (3...4).contains(bitmap.samplesPerPixel) else {
            throw TrialError.snapshot
        }
        let offset = bitmap.hasAlpha && bitmap.bitmapFormat.contains(.alphaFirst) ? 1 : 0
        var pixel = [Int](repeating: 255, count: 4)
        var blue = 0
        for y in stride(from: 40, to: bitmap.pixelsHigh - 40, by: 10) {
            for x in stride(from: bitmap.pixelsWide / 4, to: bitmap.pixelsWide * 3 / 4, by: 10) {
                bitmap.getPixel(&pixel, atX: x, y: y)
                if pixel[offset + 2] > pixel[offset] + 50 && pixel[offset + 1] > pixel[offset] + 25 {
                    blue += 1
                }
            }
        }
        guard blue > 80 else { throw TrialError.original }
    }
}
