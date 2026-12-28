import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

@MainActor
final class OrdinaryScene {
    private static let repository = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    // The SwiftPM host has no app bundle. Use the project's raster fallback
    // instead of a generic folder for its ordinary windows.
    private static let application: NSApplication = {
        let app = NSApplication.shared
        let asset = repository.appending(path: "Branding/Unbound.xcassets/AppIcon.appiconset/app-128.png")
        let icon = NSImage(contentsOf: asset)
        #expect(icon != nil)
        app.applicationIconImage = icon
        return app
    }()

    let reader: ReaderWindow
    let window: NSWindow
    let view: NSView
    let dark: Bool

    init(
        dark: Bool, width: CGFloat = 840, height: CGFloat = 680, store: LibraryStore? = nil,
        restoration: Binding<String?>? = nil, client: LinkedLibrary? = nil, increased: Bool = false,
        toolbar: Bool = false, rightToLeft: Bool = false
    ) {
        #expect(HostedScene.isActive)
        _ = Self.application
        let id = restoration?.wrappedValue.flatMap(UUID.init(uuidString:)) ?? UUID()
        let owner = WindowSession(scope: .ordinary, id: id)
        if let client {
            #expect(store == nil && client.store.scope == .ordinary)
            reader = ReaderWindow(session: owner, client: client)
        } else {
            reader = ReaderWindow(session: owner, store: store)
        }
        self.dark = dark
        let host = NSHostingController(
            rootView: ReaderScene(reader: reader, restoration: restoration).environment(
                \.accessibilityEnabled, true
            ).environment(\.usesWindowToolbar, toolbar).transformEnvironment(\.self) { values in
                if rightToLeft { values.layoutDirection = .rightToLeft }
                // NSAppearance's high-contrast names are for matching only. Keep the
                // SDK's writable test override here and verify the public SwiftUI value.
                if increased {
                    values._colorSchemeContrast = .increased
                    #expect(values.colorSchemeContrast == .increased)
                }
            }.frame(minWidth: 480, minHeight: 420))
        if toolbar { host.sceneBridgingOptions = [.toolbars, .title] }
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        window = NSWindow(
            contentRect: frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentViewController = host
        window.setContentSize(frame.size)
        view = host.view
    }

    func close() {
        reader.close()
        window.close()
    }

    func child<T: NSView>(_ type: T.Type, in parent: NSView? = nil) -> T? {
        let root = parent ?? view
        if let match = root as? T { return match }
        for subview in root.subviews {
            if let match = child(type, in: subview) { return match }
        }
        return nil
    }

    func settle(at location: SourceLocation = #_sourceLocation, until ready: @MainActor () -> Bool)
        async throws
    {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        repeat {
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            if ready() { return }
            try await Task.sleep(for: .milliseconds(16))
        } while ContinuousClock.now < deadline
        Issue.record("The ordinary scene did not reach the expected state.", sourceLocation: location)
        throw Failure.timeout(location.line)
    }

    enum Failure: Error {
        case timeout(Int)
        case snapshot
    }

    var previewDirectory: URL? {
        guard reader.session.scope == .ordinary,
            ProcessInfo.processInfo.environment["UNBOUND_ORDINARY_PREVIEWS"] == "1"
        else { return nil }
        let directory = Self.repository.appending(path: ".build/OrdinaryScene")
        guard let run = ProcessInfo.processInfo.environment["UNBOUND_PREVIEW_RUN"] else { return directory }
        guard let id = UUID(uuidString: run) else { return nil }
        return directory.appending(component: id.uuidString.lowercased())
    }

    @discardableResult
    func snapshot(_ name: String, of child: NSView? = nil) throws -> NSBitmapImageRep {
        let view = child ?? self.view
        guard reader.session.scope == .ordinary, view === self.view || view.isDescendant(of: self.view),
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { throw Failure.snapshot }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard bitmap.colorSpace.colorSpaceModel == .rgb, bitmap.bitsPerSample == 8,
            (3...4).contains(bitmap.samplesPerPixel), bitmap.pixelsWide >= 470, bitmap.pixelsHigh >= 350
        else { throw Failure.snapshot }
        if let directory = previewDirectory {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: directory.appending(component: name + (dark ? "-dark.png" : "-light.png")))
        }
        var pixel = [Int](repeating: 255, count: 4)
        bitmap.getPixel(&pixel, atX: bitmap.pixelsWide / 48, y: bitmap.pixelsHigh / 2)
        #expect(pixel[3] == 255)
        #expect(dark ? pixel[0] < 70 : pixel[0] > 225)
        let step = max(1, Int((2 * CGFloat(bitmap.pixelsWide) / view.bounds.width).rounded()))
        var ink = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: step) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: step) {
                bitmap.getPixel(&pixel, atX: x, y: y)
                if dark ? pixel[0] > 128 : pixel[0] < 128 { ink += 1 }
            }
        }
        #expect(ink > 100)
        return bitmap
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneShowsLocalReadingAndRecoverableFailureInBothAppearances() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: String(repeating: "A long name ", count: 12) + ".pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark)
        defer { scene.close() }
        let reader = scene.reader
        try await scene.settle { scene.view.bounds.width >= 800 }
        try scene.snapshot("welcome")
        await reader.openFile(file).value
        try await scene.settle { scene.child(NSTextView.self)?.string.contains("Keeping a notebook") == true }
        #expect(scene.child(NativeReader.self)?.isUsingTextKit2 == true)
        try scene.snapshot("reading")
        let prior = try #require(reader.display.reading?.revision)
        let height = try #require(scene.child(NativeReader.self)?.frame.height)
        let initialHeight = scene.view.bounds.height
        await reader.openFile(directory.appending(component: "Missing.pdf")).value
        try await scene.settle { (scene.child(NativeReader.self)?.frame.height ?? height) < height }
        #expect(scene.view.frame.height == initialHeight)
        #expect(reader.problem == .missing && reader.canRetry)
        #expect(reader.display.reading?.revision == prior)
        try scene.snapshot("recovery")
        scene.window.setContentSize(NSSize(width: 480, height: 420))
        try await scene.settle { scene.view.bounds.size == NSSize(width: 480, height: 420) }
        try scene.snapshot("narrow")
        reader.dismissProblem()
        try await reader.display.go(to: 2, mode: .original)
        try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 2 }
        #expect(scene.child(NativeReader.self) == nil)
        #expect(reader.display.reading?.anchor.page == 2)
        #expect(reader.problem == nil)
    }
}
