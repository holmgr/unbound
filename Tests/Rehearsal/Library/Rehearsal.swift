import AppKit
import SwiftUI
import os

@testable import UnboundCore
@testable import UnboundFixtures
@testable import UnboundRendering
@testable import UnboundViews

enum Failure: Error {
    case startup, partial, prematureRefresh, appearance
    case action(Int)
    case restored, externalEntry
    case timeout(Int)
}

// Keep file and link entry out of the rehearsal. Use the existing inline Library
// controls, with no app menu commands, file events or window toolbar attached.
private struct FixtureScene: View {
    let reader: ReaderWindow
    let checking: Bool
    let source: LibrarySource
    let local: UUID
    let linked: UUID

    // Keep only the seeded collection, with at most the intended failure.
    // Removing the last row would otherwise expose the empty window's Open buttons.
    private var inTrial: Bool {
        guard !reader.session.isClosed, !reader.isOpening, reader.display.reading == nil,
            reader.linkDraft == nil, reader.problem == nil, reader.recovery.state == .clear,
            reader.removal.prompt == nil, reader.management.id == nil, reader.storage.id == nil
        else { return false }
        let listing = reader.library
        if listing.isLoading { return true }
        return (listing.filesUnavailable ? source == .local : listing.localItems.map(\.id) == [local])
            && (listing.linksUnavailable ? source == .linked : listing.linkedItems.map(\.id) == [linked])
    }

    var body: some View {
        Group {
            if inTrial {
                ReaderScene(reader: reader)
                    .environment(\.usesWindowToolbar, reader.libraryID == nil)
                    .disabled(reader.library.isLoading)
            } else {
                Text("Rehearsal ended. Close the window and start a fresh trial.")
                    .accessibilityIdentifier("rehearsal.ended")
                    .onAppear { reader.close() }
            }
        }
        .transformEnvironment(\.accessibilityEnabled) { if checking { $0 = true } }
        .frame(minWidth: 480, minHeight: 420)
    }
}

private final class FixtureView: NSHostingView<FixtureScene> {
    override func layout() {
        super.layout()
        // SwiftUI can install a new drop destination as the panel changes.
        func removeDrops(_ view: NSView) {
            if !view.registeredDraggedTypes.isEmpty { view.unregisterDraggedTypes() }
            for child in view.subviews { removeDrops(child) }
        }
        removeDrops(self)
    }
}

@MainActor final class Rehearsal {
    let source: LibrarySource
    let server: LocalPublisher
    let reader: ReaderWindow
    let window: NSWindow
    private let catalog: ManagedFiles
    private let fault = UUID()
    private var kind: CatalogKind { source == .local ? .local : .document }

    init(source: LibrarySource, server: LocalPublisher, directory: URL) async throws {
        self.source = source
        self.server = server
        let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_798_015_320))
        let store = LibraryStore(
            root: directory.appending(component: "store"), scope: .ordinary, now: { clock.withLock { $0 } })
        catalog = await store.files
        let client = LinkedLibrary(store: store, route: server.route, timeout: 3)
        let setup = WindowSession(scope: .ordinary)
        defer { setup.close() }
        let file = directory.appending(component: "Harbor Notes.pdf")
        try ReferenceManual.pdf(.original).write(to: file, options: .withoutOverwriting)
        let files = LocalFiles()
        try await setup.openFile(file, using: files)
        try await setup.showPage(1)
        let local = try await setup.rememberLocal(in: store, using: files)
        clock.withLock { $0.addTimeInterval(60) }
        let link = try PublisherURL("https://tides.example.com/guide")
        let opened = try await setup.openLink(link, using: client, updates: .manualOnly)
        try await setup.showPage(2)
        try await store.save(setup.captureProgress(.focusedNavigation))
        _ = try await store.pin(opened.reading.document, enabled: true, permit: setup.permit())

        reader = ReaderWindow(session: WindowSession(scope: .ordinary), defaults: nil, client: client)
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 720),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.contentView = FixtureView(
            rootView: FixtureScene(
                reader: reader, checking: NSApp.activationPolicy() == .prohibited,
                source: source, local: local, linked: opened.reading.document))
    }

    func wait(line: Int = #line, until ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        repeat {
            window.contentView?.layoutSubtreeIfNeeded()
            if ready() { return }
            try await Task.sleep(for: .milliseconds(16))
        } while ContinuousClock.now < deadline
        throw Failure.timeout(line)
    }

    func begin() async throws {
        let listing = reader.library
        try await wait { !listing.isLoading }
        guard listing.count(.all) == 2, listing.count(.local) == 1, listing.count(.linked) == 1,
            listing.count(.pinned) == 1, server.requests.count == 1
        else { throw Failure.startup }
        try CatalogDatabase.transaction(catalog, .write, permit: reader.session.permit()) { db in
            guard try db.read(fault, kind: kind) == nil else { throw Failure.startup }
            try db.put(Data([0]), id: fault, kind: kind)
        }
        await reader.checkLibrary()
        guard listing.filesUnavailable == (source == .local),
            listing.linksUnavailable == (source == .linked), listing.recents.count == 1
        else { throw Failure.partial }
    }

    // Leave the displayed state alone until the reader activates the real Try Again.
    func restore() throws {
        try CatalogDatabase.transaction(catalog, .write, permit: reader.session.permit()) { db in
            guard try db.read(fault, kind: kind) == Data([0]) else { throw Failure.restored }
            try db.remove(fault, kind: kind)
        }
    }
}

@main @MainActor enum LibraryRehearsal {
    // Foundation can ignore TMPDIR. Keep even an interrupted trial inside the
    // launcher's disposable directory, beside this standalone executable.
    static let scratch = Bundle.main.bundleURL

    static func main() {
        let manual: LibrarySource?
        switch Array(CommandLine.arguments.dropFirst()) {
        case ["--check"]: manual = nil
        case ["--manual", "local"]: manual = .local
        case ["--manual", "linked"]: manual = .linked
        default: exit(2)
        }
        guard scratch.lastPathComponent.hasPrefix("unbound-library-") else { exit(2) }
        if manual != nil, !inheritedDesktopLease() { exit(75) }
        let app = NSApplication.shared
        let policy: NSApplication.ActivationPolicy = manual == nil ? .prohibited : .regular
        guard app.activationPolicy() == policy || app.setActivationPolicy(policy) else { exit(1) }
        Task {
            do {
                if let manual {
                    try await run(manual) { await $0.present() }
                } else {
                    for action in Rehearsal.Interruption.allCases {
                        try await run(action == .manage ? .local : .linked) {
                            try await $0.checkIsolation(action)
                        }
                    }
                    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                        for source in [LibrarySource.local, .linked] {
                            for library in [false, true] {
                                try await run(source, appearance: appearance) {
                                    try await $0.check(inLibrary: library, appearance: appearance)
                                }
                            }
                        }
                    }
                    print("Passed eight Light and Dark recovery trials and six isolation checks.")
                }
                exit(0)
            } catch {
                let code = (error as? Failure).map { String(describing: $0) } ?? "fixture"
                print("Library rehearsal failed (\(code)).")
                exit(1)
            }
        }
        if manual == nil { RunLoop.main.run() } else { app.run() }
        exit(1)
    }

    static func run(
        _ source: LibrarySource, appearance: NSAppearance.Name? = nil,
        action: (Rehearsal) async throws -> Void
    ) async throws {
        let directory = scratch.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = try await LocalPublisher.start([
            .init(200, headers: ["Cache-Control": "max-age=2592000"], body: ReferenceManual.pdf(.inserted))
        ])
        defer { server.stop() }
        let trial = try await Rehearsal(source: source, server: server, directory: directory)
        defer {
            trial.reader.close()
            trial.window.close()
        }
        if let appearance {
            guard let override = NSAppearance(named: appearance) else { throw Failure.appearance }
            trial.window.appearance = override
        }
        try await trial.begin()
        try await action(trial)
    }
}
