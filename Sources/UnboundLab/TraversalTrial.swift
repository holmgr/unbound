import AppKit
import RenderComparison
import UnboundCore
import UnboundFixtures
import UnboundRendering

/// Ordinary synthetic inputs only. Each window visits all 300 pages in twenty bounded slices.
extension Experiment {
    static func traverse(web: Bool) async throws {
        let data = await Task.detached { ScaleManual.text() }.value
        for scheme in [Scheme.light, .dark] {
            let host = window()
            let owner = WindowSession(scope: .ordinary)
            defer {
                owner.close()
                host.close()
            }
            host.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
            let reading = try await owner.open(OpenPDF(data: data))
            guard reading.summary.pageCount == 300 else { throw TrialError.setup }
            let native = web ? nil : NativeReader(frame: bounds, owner: owner)
            let html = web ? WebReaderTrial(frame: bounds, owner: owner) : nil
            if let native { host.contentView = native }
            if let html { host.contentView = html }
            for end in stride(from: 15, through: 300, by: 15) {
                try Task.checkCancellation()
                let start = end - 15
                let page = try await owner.showPage(start)
                let slice = try await owner.slice(pages: start..<end, for: reading.revision)
                let flow = try owner.read(slice)
                guard flow.items.first?.page == start, flow.items.last?.page == end - 1,
                    flow.items.allSatisfy({ $0.warning == nil })
                else { throw TrialError.setup }
                let needle = "Record \(end * 7 - 5)."
                guard let hit = try await owner.find(needle), hit.position.page == end - 1,
                    !hit.wrapped, hit.utf16Count == needle.utf16.count
                else { throw TrialError.setup }
                let started = DispatchTime.now().uptimeNanoseconds
                if let native {
                    try native.display(slice, scheme: scheme, increasedContrast: false)
                    try native.reveal(page.anchor)
                } else if let html {
                    try html.display(slice, scheme: scheme, increasedContrast: false)
                    try await awaitWeb(html)
                }
                let surface = TravelSurface(native: native, html: html, scheme: scheme, owner: owner)
                let before = try await surface.frame()
                let drawn = DispatchTime.now().uptimeNanoseconds
                guard let reader = native?.documentView ?? html?.web else { throw TrialError.setup }
                if reader.responds(to: #selector(NSResponder.scrollPageDown(_:))) {
                    reader.scrollPageDown(nil)
                } else if reader.responds(to: #selector(NSResponder.pageDown(_:))) {
                    reader.pageDown(nil)
                } else {
                    throw TrialError.scroll
                }
                let next = try await surface.changed(from: before, failure: .scroll)
                let paged = DispatchTime.now().uptimeNanoseconds
                if let native {
                    try native.reveal(hit.position, distanceFromTop: 16)
                    try native.select(hit.position, length: hit.utf16Count)
                    guard native.isUsingTextKit2, native.selectionStart == hit.position,
                        native.visiblePosition?.page == hit.position.page
                    else { throw TrialError.native }
                } else if let html {
                    guard try await html.find(needle) else { throw TrialError.web }
                }
                _ = try await surface.changed(from: next, failure: .find)
                let found = DispatchTime.now().uptimeNanoseconds
                guard try owner.perform(.read).anchor == page.anchor else { throw TrialError.setup }
                try await owner.visit(hit)
                print(
                    "LAB:travel:\(scheme.rawValue):\(end):\((drawn-started)/1000):\((paged-drawn)/1000):\((found-paged)/1000)"
                )
            }
        }
        print("LAB:traversed")
    }

    @MainActor
    private struct TravelSurface {
        let native: NativeReader?
        let html: WebReaderTrial?
        let scheme: Scheme
        let owner: WindowSession

        func changed(from prior: [Bool], failure: TrialError) async throws -> [Bool] {
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            repeat {
                let current = try await frame()
                guard prior.count == current.count else { throw TrialError.snapshot }
                if zip(prior, current).filter({ $0 != $1 }).count > 100 { return current }
                try await Task.sleep(for: .milliseconds(16))
            } while ContinuousClock.now < deadline
            throw failure
        }

        func frame() async throws -> [Bool] {
            guard owner.scope == .ordinary else { throw TrialError.scope }
            let bitmap: NSBitmapImageRep
            if let native {
                bitmap = try draw(native)
            } else if let view = html?.web {
                let image = try await view.takeSnapshot(configuration: nil)
                guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
                else { throw TrialError.web }
                bitmap = NSBitmapImageRep(cgImage: cg)
            } else {
                throw TrialError.setup
            }
            try checkInk(bitmap, scheme: scheme)
            var pixel = [Int](repeating: 255, count: 4)
            let green = bitmap.hasAlpha && bitmap.bitmapFormat.contains(.alphaFirst) ? 2 : 1
            var result: [Bool] = []
            for y in stride(from: 40, to: bitmap.pixelsHigh - 40, by: 8) {
                for x in stride(from: bitmap.pixelsWide / 5, to: bitmap.pixelsWide * 4 / 5, by: 8) {
                    bitmap.getPixel(&pixel, atX: x, y: y)
                    result.append(scheme == .light ? pixel[green] < 128 : pixel[green] > 128)
                }
            }
            return result
        }
    }
}
