import SwiftUI
import UnboundCore
import UnboundRendering

@main
struct UnboundApp: App {
    @NSApplicationDelegateAdaptor(ApplicationDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("Unbound", id: "reader", for: UUID.self) { request in
            RestorableReader(
                store: delegate.library, events: delegate.events, windows: delegate.windows,
                request: request.wrappedValue
            )
            .environment(\.usesWindowToolbar, true)
            .frame(minWidth: 480, minHeight: 420)
        }
        .handlesExternalEvents(matching: [])
        .onChange(of: delegate.events.pending, initial: true) { _, _ in
            delegate.events.present { openWindow(id: "reader", value: $0) }
        }
        .defaultSize(width: 880, height: 720)
        .commands {
            DocumentCommands(privateWindows: delegate.privateWindows)
            FindCommands()
            NavigationCommands()
            ReadingAppearanceCommands()
        }

        WindowGroup("Private Window", id: "private", for: UUID.self) { request in
            RestorablePrivateReader(
                store: delegate.protectedLibrary, windows: delegate.privateWindows,
                request: request.wrappedValue
            )
            .environment(\.usesWindowToolbar, true)
            .frame(minWidth: 480, minHeight: 420)
        }
        .commandsRemoved()
        .handlesExternalEvents(matching: [])
        .defaultSize(width: 880, height: 720)

        Settings {
            AppearanceSettings()
        }
    }
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    let windows = ReaderWindows()
    let events = FileEvents()
    let privateWindows = PrivateWindows.system()
    let protectedLibrary = LibraryStore(root: ApplicationDelegate.profile, scope: .protected)
    let library = LibraryStore(root: ApplicationDelegate.profile, scope: .ordinary)

    private lazy var checks = ScheduledChecks(
        ordinary: LinkedLibrary(store: library), personal: LinkedLibrary(store: protectedLibrary),
        windows: privateWindows, workspace: NSWorkspace.shared.notificationCenter,
        activity: SystemPublisherActivity(identifier: Bundle.main.bundleIdentifier ?? "com.holmgr.Unbound"))

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if UNBOUND_DEVELOPMENT
            NSApp.dockTile.badgeLabel = "DEV"
        #elseif ORDINARY_FIXTURE
            NSApp.dockTile.badgeLabel = "TEST"
        #endif
        #if !ORDINARY_FIXTURE
            Task { try? await protectedLibrary.resumePrivateRemoval() }
        #endif
        checks.start()
    }

    static var profile: URL {
        #if ORDINARY_FIXTURE
            // Only a UUID from the test fixture may select a disposable profile.
            let folder = ProcessInfo.processInfo.environment["UNBOUND_ORDINARY_FOLDER"]
            let id = folder.flatMap { UUID(uuidString: URL(filePath: $0).lastPathComponent) } ?? UUID()
            return FileManager.default.temporaryDirectory.appending(component: id.uuidString)
        #else
            return URL.applicationSupportDirectory.appending(component: "Unbound")
        #endif
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        events.receive(urls)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        privateWindows.lockAll()
        checks.stop()
        guard windows.needsTerminationWait(including: protectedLibrary) else { return .terminateNow }
        Task {
            if await windows.finishForTermination(including: protectedLibrary) {
                sender.reply(toApplicationShouldTerminate: true)
                return
            }
            let alert = NSAlert()
            alert.messageText = "Quit without saving?"
            alert.informativeText =
                "You may lose your latest position or bookmark changes. Cancel to check available storage and retry saving."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Quit Without Saving").hasDestructiveAction = true
            let quit = alert.runModal() == .alertSecondButtonReturn
            if !quit { checks.start() }
            sender.reply(toApplicationShouldTerminate: quit)
        }
        return .terminateLater
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        let saved = UserDefaults.standard.string(forKey: "appearance") ?? ""
        NSApp.appearance = (Appearance(rawValue: saved) ?? .system).native
    }
}

extension Appearance {
    var native: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

struct AppearanceSettings: View {
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance) {
                Text("System").tag(Appearance.system)
                Text("Light").tag(Appearance.light)
                Text("Dark").tag(Appearance.dark)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("settings.appearance")
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 120)
        .onChange(of: appearance) { _, choice in
            NSApp.appearance = choice.native
        }
    }
}
