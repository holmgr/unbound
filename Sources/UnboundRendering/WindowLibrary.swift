import Foundation
import Observation
import UnboundCore

/// The rows belong to one window and its current authorization. Never
/// publish an older read after a committed removal or a lock.
@MainActor @Observable
public final class WindowLibrary {
    let session: WindowSession
    let store: LibraryStore?
    public private(set) var localItems: [RememberedFile] = []
    public internal(set) var filesUnavailable = false
    @ObservationIgnored private var listing = UUID()

    init(session: WindowSession, store: LibraryStore?) {
        self.session = session
        self.store = store
    }

    func loadRecentFiles() async {
        guard let grant = try? session.permit() else { return }
        do {
            try await refreshFiles()
        } catch {
            if !Task.isCancelled, (try? session.validate(grant)) != nil { filesUnavailable = true }
        }
    }

    func refreshFiles() async throws {
        let grant = try session.permit()
        guard let store else { return }
        let ticket = UUID()
        listing = ticket
        let items = try await store.localItems(permit: grant)
        try session.validate(grant)
        try Task.checkCancellation()
        if listing == ticket {
            localItems = items
            filesUnavailable = false
        }
    }

    func forgotFile(_ document: UUID) {
        listing = UUID()
        localItems.removeAll { $0.id == document }
    }

    func clear() {
        filesUnavailable = false
        listing = UUID()
        localItems = []
    }
}
