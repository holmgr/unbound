import AppKit
import RenderComparison
import UnboundCore
import UnboundFixtures
import UnboundRendering

/// Only locally generated ordinary data. The measured interval ends after an
/// actual offscreen draw of the first page, before any text search or scrolling.
extension Experiment {
    static func latency(web: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try rejectBlankDraws()
        let file = root.appending(component: "Stations.pdf")
        let store = LibraryStore(root: root, scope: .ordinary)
        let document = try await setupText(file, store: store)
        let files = LocalFiles()
        for index in 1...20 {
            for scheme in [Scheme.light, .dark] {
                for cache in [false, true] {
                    let elapsed = try await drawFirst(
                        file: file, files: files, cache: cache ? document : nil,
                        store: store, web: web, scheme: scheme)
                    let name = (cache ? "cache-" : "local-") + scheme.rawValue
                    print("LAB:timing:\(name):\(index):\(elapsed)")
                }
            }
        }
        print("LAB:timed")
    }

    private static func setupText(_ file: URL, store: LibraryStore) async throws -> UUID {
        let owner = WindowSession(scope: .ordinary)
        defer { owner.close() }
        let bytes = try await Task.detached {
            let bytes = ScaleManual.text()
            try bytes.write(to: file)
            return bytes
        }.value
        guard bytes.count <= 25_000_000 else { throw TrialError.setup }
        let source = try PublisherURL("https://manuals.example.com/current")
        let time = Date()
        let response = Representation(
            effective: source, headers: ["Cache-Control": "public, max-age=3600"],
            requested: time, received: time)
        let transfer = try await store.startLink(source, response: response, permit: owner.permit())
        try await store.append(bytes, to: transfer.ticket)
        let saved = try await store.finishLink(transfer)
        guard saved.item.reuse == .offline else { throw TrialError.storage }
        return saved.item.id
    }

    private static func drawFirst(
        file: URL, files: LocalFiles, cache: UUID?, store: LibraryStore, web: Bool, scheme: Scheme
    ) async throws -> UInt64 {
        let host = window()
        let owner = WindowSession(scope: .ordinary)
        defer {
            owner.close()
            host.close()
        }
        host.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        let started = DispatchTime.now().uptimeNanoseconds
        let reading: ReadingSnapshot
        if let cache {
            reading = try await owner.openSaved(cache, from: store)
        } else {
            reading = try await owner.openFile(file, using: files)
        }
        guard reading.summary.pageCount == 300, reading.page.index == 0,
            reading.page.warning == nil
        else { throw TrialError.setup }
        let slice = try await owner.slice(pages: 0..<1, for: reading.revision)
        let bitmap: NSBitmapImageRep
        if web {
            let view = WebReaderTrial(frame: bounds, owner: owner)
            host.contentView = view
            try view.display(slice, scheme: scheme, increasedContrast: false)
            try await awaitWeb(view)
            guard let page = view.web else { throw TrialError.web }
            let image = try await page.takeSnapshot(configuration: nil)
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            else { throw TrialError.web }
            bitmap = NSBitmapImageRep(cgImage: cg)
        } else {
            let view = NativeReader(frame: bounds, owner: owner)
            host.contentView = view
            try view.display(slice, scheme: scheme, increasedContrast: false)
            guard view.isUsingTextKit2 else { throw TrialError.native }
            bitmap = try draw(view)
        }
        let microseconds = (DispatchTime.now().uptimeNanoseconds - started) / 1000
        guard try owner.read(slice).text.contains("Station 1") else { throw TrialError.setup }
        try checkInk(bitmap, scheme: scheme)
        return microseconds
    }

    static func draw(_ view: NSView) throws -> NSBitmapImageRep {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { throw TrialError.snapshot }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    private static func rejectBlankDraws() throws {
        for format: NSBitmapImageRep.Format in [[], .alphaFirst] {
            guard
                let blank = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 700, bitsPerSample: 8,
                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                    bitmapFormat: format, bytesPerRow: 0, bitsPerPixel: 32), let pixels = blank.bitmapData
            else { throw TrialError.setup }
            memset(pixels, 255, blank.bytesPerRow * blank.pixelsHigh)
            do {
                try checkInk(blank, scheme: .light)
                throw TrialError.setup
            } catch TrialError.snapshot {}
        }
    }

    static func checkInk(_ bitmap: NSBitmapImageRep, scheme: Scheme) throws {
        guard bitmap.pixelsWide >= 700, bitmap.pixelsHigh >= 600,
            bitmap.bitsPerSample == 8, (3...4).contains(bitmap.samplesPerPixel),
            bitmap.colorSpace.colorSpaceModel == .rgb
        else { throw TrialError.snapshot }
        let alphaFirst = bitmap.hasAlpha && bitmap.bitmapFormat.contains(.alphaFirst)
        let alpha = alphaFirst ? 0 : 3
        let green = alphaFirst ? 2 : 1
        var pixel = [Int](repeating: 255, count: 4)
        var ink = 0
        var background = 0
        for y in stride(from: 40, to: bitmap.pixelsHigh - 40, by: 6) {
            for x in stride(from: bitmap.pixelsWide / 5, to: bitmap.pixelsWide * 4 / 5, by: 6) {
                bitmap.getPixel(&pixel, atX: x, y: y)
                if bitmap.hasAlpha && pixel[alpha] < 235 { continue }
                if scheme == .light ? pixel[green] < 110 : pixel[green] > 160 { ink += 1 }
                if scheme == .light ? pixel[green] > 230 : pixel[green] < 70 { background += 1 }
            }
        }
        guard ink >= 100, background > ink * 4 else { throw TrialError.snapshot }
    }
}
