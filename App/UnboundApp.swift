import SwiftUI
import UnboundCore

@main
struct UnboundApp: App {
    @NSApplicationDelegateAdaptor(ApplicationDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("Unbound", id: "reader") {
            ReaderScene()
                .frame(minWidth: 480, minHeight: 420)
        }
        .handlesExternalEvents(matching: ["*"])
        .defaultSize(width: 880, height: 720)
        .commands {
            DocumentCommands()
            FindCommands()
            NavigationCommands()
            ReadingAppearanceCommands()
        }

        Settings {
            AppearanceSettings()
        }
    }
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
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
