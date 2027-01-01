import AppKit
import RenderComparison
import Security
import UnboundCore
import UnboundFixtures
import UnboundRendering

enum TrialError: String, Error {
    case setup, unsupported, original, web, native, snapshot, cleanup, scroll, find
    case scope, inspection, leak, isolation, storage, transport
}

@main @MainActor
enum Experiment {
    static func main() async {
        let surveying = Array(CommandLine.arguments.dropFirst()) == ["survey"]
        let bundle = surveying ? "com.holmgr.Unbound.Survey" : "com.holmgr.Unbound.RenderLab"
        guard Bundle.main.bundleIdentifier == bundle,
            let task = SecTaskCreateFromSelf(nil),
            SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil) as? Bool
                == true,
            FileManager.default.homeDirectoryForCurrentUser.path.contains(
                "/Containers/\(bundle)/Data")
        else { exit(2) }
        if surveying {
            for entitlement in ["com.apple.security.network.client", "com.apple.security.network.server"] {
                guard SecTaskCopyValueForEntitlement(task, entitlement as CFString, nil) == nil else {
                    exit(2)
                }
            }
            do { try await survey() } catch { exit(1) }
            return
        }
        print("LAB:sandboxed")
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        do {
            switch Array(CommandLine.arguments.dropFirst()) {
            case ["ordinary"]: try await ordinary()
            case ["atlas-setup"], ["atlas-cleanup"], ["atlas-read"],
                ["atlas-control-text"], ["atlas-control-original"], ["atlas-control-both"],
                ["atlas-text-local"], ["atlas-text-cache"], ["atlas-web-local"], ["atlas-web-cache"]:
                try await atlas(CommandLine.arguments[1])
            case ["traverse-text"]: try await traverse(web: false)
            case ["traverse-web"]: try await traverse(web: true)
            case ["viewport"]: try await viewport()
            case ["timing-text"]: try await latency(web: false)
            case ["timing-web"]: try await latency(web: true)
            case ["protected"]: try await protected(interrupt: false)
            case ["interrupt-render"]: try await protected(interrupt: true)
            case ["inspect"]:
                try await inspect(marker: readMarker())
                print("LAB:verified")
            case ["positive-control"]:
                let marker = try readMarker()
                if MarkerCheck(marker).detects(Data(marker.uuidString.utf8)) { throw TrialError.leak }
                throw TrialError.setup
            default:
                guard CommandLine.arguments.count == 2, let value = CommandLine.arguments.last,
                    value.hasPrefix("write-") || value.hasPrefix("reopen-") || value == "cleanup-storage"
                else { throw TrialError.unsupported }
                try await storage(value)
            }
        } catch {
            let code = error as? TrialError ?? .setup
            print("LAB:failure:\(code.rawValue)")
            exit(1)
        }
    }

    static let bounds = NSRect(x: 0, y: 0, width: 820, height: 740)
    static let passage = SourcePosition(page: 1, offset: 322)

    static func window() -> NSWindow {
        let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isExcludedFromWindowsMenu = true
        return window
    }

    static func awaitWeb(_ view: WebReaderTrial) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while !view.ready && !view.failed && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard view.ready else { throw TrialError.web }
    }

    private static func ordinary() async throws {
        let owner = WindowSession(scope: .ordinary)
        let reading = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
        let slice = try await owner.slice(pages: 0..<4, for: reading.revision)
        let window = window()
        defer { window.close() }
        let text = NativeReader(frame: bounds, owner: owner)
        let web = WebReaderTrial(frame: bounds, owner: owner)
        let original = OriginalReader(frame: bounds, owner: owner)
        for scheme in [Scheme.light, .dark] {
            window.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
            window.contentView = text
            try text.display(slice, scheme: scheme, increasedContrast: false)
            if scheme == .dark && text.selectionStart != passage { throw TrialError.native }
            try capture(text, name: "text-\(scheme.rawValue)", owner: owner)
            try text.select(passage, length: 42)
            guard text.isUsingTextKit2 && text.selectionStart == passage else { throw TrialError.native }
            window.contentView = web
            try web.display(slice, scheme: scheme, increasedContrast: false)
            try await awaitWeb(web)
            guard let page = web.web else { throw TrialError.web }
            let image = try await page.takeSnapshot(configuration: nil)
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff)
            else { throw TrialError.snapshot }
            try send(rep, name: "web-\(scheme.rawValue)", owner: owner)
            guard try await web.find("Compare the two readings before you leave.") else {
                throw TrialError.web
            }
            window.contentView = original
            try original.display(reading.revision, at: SourcePosition(page: 2, offset: 0), scheme: scheme)
            guard original.pageIndex == 2 else { throw TrialError.original }
            try capture(original, name: "original-\(scheme.rawValue)", owner: owner)
        }
        owner.close()
        guard web.web == nil && original.pageIndex == nil && text.selectionStart == nil else {
            throw TrialError.cleanup
        }
        print("LAB:controls")
    }

    private static func capture(_ view: NSView, name: String, owner: WindowSession) throws {
        guard owner.scope == .ordinary else { throw TrialError.snapshot }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw TrialError.snapshot
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        try send(rep, name: name, owner: owner)
    }

    private static func send(_ rep: NSBitmapImageRep, name: String, owner: WindowSession) throws {
        guard owner.scope == .ordinary, let png = rep.representation(using: .png, properties: [:])
        else { throw TrialError.snapshot }
        let dark = name.hasSuffix("-dark")
        let original = name.hasPrefix("original-")
        let x = original ? rep.pixelsWide / 4 : rep.pixelsWide / 32
        let y = original ? rep.pixelsHigh * 7 / 10 : rep.pixelsHigh / 32
        // colorAt can label the raw components Generic RGB even for a Display P3 bitmap.
        guard rep.colorSpace.colorSpaceModel == .rgb, rep.bitsPerSample == 8,
            (3...4).contains(rep.samplesPerPixel)
        else { throw TrialError.snapshot }
        var pixel = [Int](repeating: 255, count: 4)
        rep.getPixel(&pixel, atX: x, y: y)
        let components = pixel.map { CGFloat($0) / 255 }
        guard
            let sample = NSColor(colorSpace: rep.colorSpace, components: components, count: 4)
                .usingColorSpace(.sRGB), sample.alphaComponent > 0.99
        else { throw TrialError.snapshot }
        if original {
            guard abs(sample.redComponent - 0.18) < 0.015, abs(sample.greenComponent - 0.36) < 0.015,
                abs(sample.blueComponent - 0.62) < 0.015
            else { throw TrialError.original }
        } else {
            guard dark ? sample.brightnessComponent < 0.20 : sample.brightnessComponent > 0.95
            else { throw TrialError.snapshot }
        }
        print("LAB:image:\(name):\(png.base64EncodedString())")
    }
}
