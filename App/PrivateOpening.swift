import SwiftUI
import UnboundCore
import UnboundRendering

enum PrivateAction: Sendable { case choosePDF, enterAddress }

/// The only value SwiftUI can restore is a random window ID. Source selection
/// is a one-shot intent in this process and starts after authentication.
@MainActor final class PrivateRequests {
    private var pending: [UUID: PrivateAction] = [:]

    func reserve(_ action: PrivateAction) -> UUID {
        let id = UUID()
        pending[id] = action
        return id
    }

    func consume(
        for protection: WindowProtection, authorizedBy grant: SessionPermit, ready: Bool = true
    ) -> PrivateAction? {
        guard protection.state == .unlocked,
            (try? protection.session.validate(grant)) != nil, ready
        else { return nil }
        return pending.removeValue(forKey: protection.session.id)
    }

    func deliver(to reading: PrivateReading, authorizedBy grant: SessionPermit) {
        let reader = reading.reader
        // A late delivery must check the original grant, even if the menu is already disabled.
        guard
            let action = consume(
                for: reading.protection, authorizedBy: grant, ready: reader.canPresentFilePanel)
        else { return }
        switch action {
        case .choosePDF: reader.choosePDF()
        case .enterAddress: reader.enterLink()
        }
    }

    func discard(_ id: UUID) { pending[id] = nil }
}

extension PrivateReading {
    static func make(id: UUID, store: LibraryStore) -> PrivateReading? {
        guard store.scope == .protected else { return nil }
        let surface = PrivateWindowSurface()
        let visible: @MainActor () -> Bool = { [weak surface] in surface?.visible == true }
        let session = WindowSession.privateWindow(id: id, store: store, visible: visible)
        guard let protection = WindowProtection(session: session, visible: visible, cover: surface.cover)
        else { return nil }
        return PrivateReading(protection: protection, surface: surface, store: store)
    }

    func presentRequest(in windows: PrivateWindows, authorizedBy grant: SessionPermit) {
        guard surface.visible, surface.window?.isKeyWindow == true else { return }
        windows.requests.deliver(to: self, authorizedBy: grant)
    }
}

extension ReaderWindow {
    // Menu validation may outlive the presenting view. Private names stay
    // inside the covered reader and are never inserted into the menu.
    var menuFiles: [RememberedFile] { session.scope == .ordinary ? localItems : [] }
}

struct RestorablePrivateReader: View {
    let store: LibraryStore
    let windows: PrivateWindows
    let request: UUID?
    @SceneStorage("private.window") private var saved: String?
    @State private var reading: PrivateReading?
    @State private var unavailable = false

    var body: some View {
        ZStack {
            if let reading {
                PrivateReader(reading: reading, windows: windows, restoration: $saved)
            } else if unavailable {
                ContentUnavailableView("Private Window Unavailable", systemImage: "lock")
            } else {
                ProgressView().accessibilityLabel("Preparing private window")
            }
        }
        .background(.background)
        .onAppear {
            guard reading == nil else { return }
            let savedID = saved.flatMap(UUID.init(uuidString:))
            if savedID == nil { saved = nil }
            let id = savedID ?? request ?? UUID()
            reading = PrivateReading.make(id: id, store: store)
            unavailable = reading == nil
        }
        .onDisappear {
            if let request { windows.requests.discard(request) }
        }
    }
}
