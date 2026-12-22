import Foundation

/// Scoped to the store that owns the documents. There is no global stream of
/// private document IDs and observing a store cannot extend a window's life.
@MainActor package final class LibraryChanges {
    nonisolated init() {}
    private lazy var sessions = NSHashTable<WindowSession>.weakObjects()

    func watch(_ session: WindowSession) {
        sessions.add(session)
    }

    func forgotLocal(_ document: UUID, in store: LibraryStore) {
        for session in sessions.allObjects {
            session.didForgetLocal(document, in: store)
        }
    }
}
