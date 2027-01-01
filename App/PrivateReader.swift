import SwiftUI
import UnboundCore
import UnboundRendering

@MainActor final class PrivateReading {
    let protection: WindowProtection
    let surface: PrivateWindowSurface
    let reader: ReaderWindow

    let store: LibraryStore
    let finishRemoval: @Sendable (LibraryStore) async throws -> Void

    init(
        protection: WindowProtection, surface: PrivateWindowSurface, store: LibraryStore,
        finishRemoval: @escaping @Sendable (LibraryStore) async throws -> Void = {
            try await $0.resumePrivateRemoval()
        }
    ) {
        self.store = store
        self.finishRemoval = finishRemoval
        self.protection = protection
        self.surface = surface
        reader = ReaderWindow(session: protection.session, store: store)
    }
}

struct PrivateReader: View {
    let reading: PrivateReading
    let windows: PrivateWindows
    let restoration: Binding<String?>
    @State private var removed = false

    private var canShowReader: Bool {
        reading.protection.state == .unlocked && reading.reader.display.canPresentContent
    }

    var body: some View {
        ZStack {
            if canShowReader, windows.removal.step(for: reading.protection) == nil {
                ReaderScene(reader: reading.reader)
                    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
                        event in
                        guard (event.object as? NSWindow) === reading.surface.window,
                            let grant = try? reading.reader.session.permit()
                        else { return }
                        reading.presentRequest(in: windows, authorizedBy: grant)
                    }
                    .toolbar {
                        ToolbarItem(placement: .navigation) {
                            Button(action: reading.protection.lock) {
                                Label("Lock Now", systemImage: "lock")
                            }
                            .accessibilityIdentifier("private.lock")
                            .help("Lock This Private Window (⇧⌘L)")
                        }
                    }
            } else {
                PrivateGate(reading: reading, removal: windows.removal, removed: $removed)
            }
        }
        .background(WindowMount(reading: reading, windows: windows))
        .navigationTitle("Private Window")
        .focusedSceneValue(reading.protection)
        .animation(nil, value: reading.protection.state)
        // The confirmation replaces ReaderScene. Keep observing saves while
        // it is absent and restore only on an actual unlock.
        .onChange(of: reading.reader.restorationUpdate) { _, update in
            switch update {
            case .preserve: break
            case .clear: restoration.wrappedValue = nil
            case .remember(let id): restoration.wrappedValue = id.uuidString
            }
        }
        .onChange(of: reading.protection.state, initial: true) {
            guard canShowReader, let value = restoration.wrappedValue else { return }
            if let id = UUID(uuidString: value), id == reading.protection.session.id {
                reading.reader.restoreWindow(id)
            } else {
                restoration.wrappedValue = nil
            }
        }
        .task(id: reading.protection.state) {
            guard canShowReader, let grant = try? reading.reader.session.permit() else { return }
            await Task.yield()
            guard !Task.isCancelled, (try? reading.reader.session.validate(grant)) != nil else { return }
            windows.afterUnlock?(grant)
            reading.presentRequest(in: windows, authorizedBy: grant)
        }
        .onChange(of: windows.removal.completion) {
            windows.requests.discard(reading.protection.session.id)
            restoration.wrappedValue = nil
            removed = true
        }
        .onDisappear {
            windows.removal.dismiss(reading.protection)
            reading.reader.close()
        }
    }
}

private struct WindowMount: NSViewRepresentable {
    let reading: PrivateReading
    let windows: PrivateWindows

    final class Attachment: NSView {
        var attach: (@MainActor (NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { attach?(window) }
        }
    }

    func makeNSView(context: Context) -> Attachment {
        let view = Attachment()
        view.setAccessibilityElement(false)
        view.attach = { [weak reading, weak windows] window in
            guard let reading, let windows else { return }
            reading.surface.attach(window, protection: reading.protection, to: windows)
        }
        return view
    }

    func updateNSView(_ nsView: Attachment, context: Context) {}
}
