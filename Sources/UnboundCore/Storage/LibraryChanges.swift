import Foundation

@MainActor package protocol LibraryObserver: AnyObject {
    var session: WindowSession { get }
    func localFileChanged(_ document: UUID, removed: Bool)
    func readingOrderChanged(_ document: UUID)
    func bookmarksChanged(_ document: UUID)
    func downloadLimitChanged()
    func linkedDocumentChanged(_ document: UUID, removed: LinkRemoval.Action?)
}

/// Scoped to the store that owns the documents. There is no global stream of
/// private document IDs and observing a store cannot extend a window's life.
@MainActor package final class LibraryChanges {
    nonisolated init() {}
    let warnings = WarningWrites()
    private lazy var sessions = NSHashTable<WindowSession>.weakObjects()

    private lazy var observers = NSHashTable<AnyObject>.weakObjects()

    package func observe(_ observer: any LibraryObserver) {
        observers.add(observer)
    }

    private func notify(_ document: UUID, removed: Bool, in store: LibraryStore, except: WindowSession? = nil)
    {
        for case let observer as any LibraryObserver in observers.allObjects {
            let session = observer.session
            guard session !== except, let permit = try? session.permit(),
                (try? permit.require(store.scope)) != nil
            else { continue }
            observer.localFileChanged(document, removed: removed)
        }
    }

    /// Announce only the opaque identity. Every observing reader must
    /// authorize its own inspection of the policy for its displayed copy.
    func changedLink(_ document: UUID, in store: LibraryStore, removed: LinkRemoval.Action? = nil) {
        for case let observer as any LibraryObserver in observers.allObjects {
            guard let permit = try? observer.session.permit(),
                (try? permit.require(store.scope)) != nil
            else { continue }
            observer.linkedDocumentChanged(document, removed: removed)
        }
    }

    func changedBookmarks(_ document: UUID, in store: LibraryStore, from writer: WindowSession) {
        for case let observer as any LibraryObserver in observers.allObjects {
            guard observer.session !== writer, let permit = try? observer.session.permit(),
                (try? permit.require(store.scope)) != nil
            else { continue }
            observer.bookmarksChanged(document)
        }
    }

    func moved(in document: UUID, store: LibraryStore) {
        for case let observer as any LibraryObserver in observers.allObjects {
            guard let permit = try? observer.session.permit(), (try? permit.require(store.scope)) != nil
            else { continue }
            observer.readingOrderChanged(document)
        }
    }

    func changedLimit(in store: LibraryStore) {
        for case let observer as any LibraryObserver in observers.allObjects {
            guard let permit = try? observer.session.permit(), (try? permit.require(store.scope)) != nil
            else { continue }
            observer.downloadLimitChanged()
        }
    }

    func retainedLocal(_ document: UUID, in store: LibraryStore, from session: WindowSession) {
        notify(document, removed: false, in: store, except: session)
    }

    func watch(_ session: WindowSession) {
        sessions.add(session)
    }

    func forgotLocal(_ document: UUID, in store: LibraryStore) {
        notify(document, removed: true, in: store)
        for session in sessions.allObjects {
            session.didForgetLocal(document, in: store)
        }
    }
}
