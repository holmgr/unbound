import LocalAuthentication
import Security
import SwiftUI

#if EARLIER_TRIAL && !FRESH_TRIAL
    private let title = "Earlier store"
    private let scene = "reader"
#elseif FRESH_TRIAL && !EARLIER_TRIAL
    private let title = "Fresh store"
    private let scene = "library-v1"
#else
    #error("Choose one storage generation")
#endif

@main
struct StorageTrialApp: App {
    private let permitted = TrialProfile.currentAllowed()

    var body: some Scene {
        Window("Storage Trial", id: scene) {
            if permitted {
                TrialView()
            } else {
                Text("Trial unavailable. Check the disposable login and signed profile.").padding()
            }
        }
        .windowResizability(.contentSize)
    }
}

private enum Action {
    case prepare, verify, recover, remove, interrupt
}

private struct TrialView: View {
    @SceneStorage("\(scene).window") private var handle: String?
    @State private var status = "Ready"
    @State private var work: Task<Void, Never>?
    @State private var challenge: MacOwnerChallenge?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title2.bold())
            Text("Disposable storage trial. No personal documents.")
            HStack {
                Button("Set Up") { start(.prepare) }
                Button("Verify Unlock") { start(.verify) }
                Button("Resume Cleanup") { start(.recover) }
            }
            Divider()
            HStack {
                Button("Remove Private…", role: .destructive) { start(.remove) }
                Button("Interrupt Removal…", role: .destructive) { start(.interrupt) }
            }
            Text(status).accessibilityIdentifier("trial.status")
        }
        .disabled(work != nil)
        .onDisappear { cancel() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) {
            _ in
            cancel()
        }
        .padding(24)
    }

    private func cancel() {
        work?.cancel()
        if let challenge { Task { await challenge.invalidate() } }
    }

    private func start(_ action: Action) {
        guard work == nil, TrialProfile.currentAllowed() else { return }
        status = "Working…"
        work = Task {
            defer {
                work = nil
                challenge = nil
            }
            do {
                try Task.checkCancellation()
                guard NSApp.isActive else { throw CancellationError() }
                let support = URL.applicationSupportDirectory
                if action == .prepare {
                    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
                }
                #if EARLIER_TRIAL
                    try await earlier(action, support)
                #else
                    if let handle, WindowSession.libraryWindowID(from: handle) == nil {
                        throw StorageFailure.conflict
                    }
                    try await fresh(action, support)
                #endif
                switch action {
                case .prepare:
                    #if EARLIER_TRIAL
                        handle = UUID().uuidString
                    #else
                        handle = WindowSession(scope: .ordinary).libraryWindowHandle
                    #endif
                    status = "Setup completed."
                case .verify: status = "Unlocked and verified."
                case .recover: status = "Cleanup verified."
                case .remove: status = "Removal completed."
                case .interrupt: status = "Failed to interrupt removal."
                }
            } catch is CancellationError {
                status = "Cancelled."
            } catch {
                status = "Could not complete the check. Preserve the trial data."
            }
        }
    }

    private func confirm(_ interrupt: Bool) throws {
        guard NSApp.isActive else { throw CancellationError() }
        let alert = NSAlert()
        alert.messageText = "Remove Private from this trial?"
        alert.informativeText =
            "All Private data and its key for this generation will be lost, even if the contents cannot be checked."
            + (interrupt ? " The app will exit during removal. Resume cleanup on relaunch." : "")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Remove Private").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { throw CancellationError() }
    }

    /// Check only the exact trial account. Never request data or allow a prompt.
    nonisolated private static func checkCleanup(directoryAbsent: Bool) async throws {
        guard TrialProfile.currentAllowed(), let identity = KeychainIdentity.current else {
            throw ReadingError.restricted
        }
        let context = LAContext()
        defer { context.invalidate() }
        context.interactionNotAllowed = true
        #if EARLIER_TRIAL
            let query = identity.deletion(context)
        #else
            let query = identity.importedItem(.control, context: context)
        #endif
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        guard TrialCleanup.finished(directoryAbsent: directoryAbsent, status: status)
        else { throw StorageFailure.conflict }
    }

    #if EARLIER_TRIAL
        private func earlier(_ action: Action, _ support: URL) async throws {
            let root = support.appending(component: "Unbound")
            let interrupt = action == .interrupt
            let store = LibraryStore(
                root: root, scope: .protected, now: { Date() },
                checkpoint: { step in
                    if interrupt, case .deletedPrivateKey = step { _exit(80) }
                })
            let reader = WindowSession.privateWindow(store: store, visible: { NSApp.isActive })
            defer { reader.close() }
            switch action {
            case .prepare:
                try await reader.setUpPrivateLibrary()
                try await store.trialRecord(setup: true, permit: reader.permit())
            case .verify:
                guard
                    FileManager.default.fileExists(
                        atPath: root.appending(path: "Protected.noindex/catalog.sqlite").path)
                else { throw StorageFailure.corrupt }
                try await reader.unlock()
                try await store.trialRecord(setup: false, permit: reader.permit())
            case .recover:
                try await store.resumePrivateRemoval()
            case .remove, .interrupt:
                try Task.checkCancellation()
                try confirm(interrupt)
                try await reader.removePrivateLibrary(confirmed: true)
            }
            if action == .recover || action == .remove {
                try await Self.checkCleanup(directoryAbsent: store.privateRemovalFinished())
            }
        }
    #else
        nonisolated private static func prepare(_ library: ImportedLibrary) async throws {
            do { _ = try library.open() } catch StorageFailure.notFound { _ = try library.create() }
        }

        nonisolated private static func checkFreshCleanup(_ library: ImportedLibrary) async throws {
            let absent = try library.withWriter { try library.privateFolder(owner: $0) == nil }
            try await checkCleanup(directoryAbsent: absent)
        }

        private func fresh(_ action: Action, _ support: URL) async throws {
            let library = ImportedLibrary(support: support)
            let challenge = MacOwnerChallenge()
            self.challenge = challenge
            switch action {
            case .prepare:
                try await Self.prepare(library)
                try Task.checkCancellation()
                _ = try await challenge.validateImported(library, setup: true)
            case .verify:
                _ = try await challenge.validateImported(library, setup: false)
            case .recover:
                try await challenge.recoverImportedRemoval(library)
            case .remove, .interrupt:
                let review = try await challenge.reviewImportedRemoval(library)
                let interrupt = action == .interrupt
                try Task.checkCancellation()
                try confirm(interrupt)
                try await challenge.confirmImportedRemoval(library, review: review) {
                    if interrupt { _exit(80) }
                }
            }
            if action == .recover || action == .remove {
                try await Self.checkFreshCleanup(library)
            }
        }
    #endif
}
