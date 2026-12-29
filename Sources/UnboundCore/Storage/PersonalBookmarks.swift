import Foundation

/// The public list row is valid for one opening and authorization. It
/// carries no copied text. Only the visible panel asks for excerpts.
public struct PersonalBookmark: Sendable, Identifiable {
    public let id: UUID
    let opening: UUID
    let permit: SessionPermit
    private let point: SourcePosition
    private let date: Date
    private let current: Bool

    public var position: SourcePosition? { (try? permit.check()) == nil ? nil : point }
    public var savedAt: Date? { (try? permit.check()) == nil ? nil : date }
    public var isCurrentVersion: Bool { current && (try? permit.check()) != nil }

    init(_ entry: StoredBookmark, access: BookmarkAccess) {
        id = entry.id
        point = entry.passage.position
        date = entry.savedAt
        current = entry.revision == access.revision
        opening = access.opening
        permit = access.permit
    }
}

/// A panel can show a passage saved on an earlier revision. Both that
/// source and the displayed copy must still permit quoted text.
struct BookmarkExcerpt: Sendable {
    fileprivate let text: String
    fileprivate let displayed: ListingLifetime?
    fileprivate let source: ListingLifetime?

    var visible: String? {
        displayed?.isCurrent != false && source?.isCurrent != false ? text : nil
    }
}

struct BookmarkAccess: Sendable {
    let opening: UUID
    let permit: SessionPermit
    let document: UUID
    let revision: UUID
    let digest: Data?
    let allowsCopy: Bool

    func require(_ bookmark: PersonalBookmark) throws {
        guard bookmark.opening == opening, bookmark.permit === permit else { throw ReadingError.stale }
    }

    func read(_ db: CatalogDatabase) throws -> (set: StoredBookmarks, add: Bool, text: Bool) {
        let saved = try db.storedBookmarks(document)
        if let digest {
            let file = try db.local(document)
            guard file.revisions[revision] == digest else { throw ReadingError.stale }
            let set = saved ?? StoredBookmarks(source: .local(document))
            guard set.source == .local(document),
                set.entries.allSatisfy({ file.revisions[$0.revision] != nil })
            else { throw StorageFailure.corrupt }
            return (set, true, allowsCopy)
        }
        let link = try db.document(document)
        let policy = try link.revision(revision).response.policy
        var set = saved ?? StoredBookmarks(source: .linked(document))
        _ = try set.limitText(using: link)
        return (set, policy.allowsStorage, allowsCopy && policy.allowsQuotedAnchors)
    }
}

struct BookmarkEdit: Sendable {
    enum Action: Sendable {
        case add(Passage)
        case remove(UUID)
    }

    let access: BookmarkAccess
    let store: LibraryStore
    let action: Action
    let marker: UUID?
}

extension WindowSession {
    public func bookmarks(in store: LibraryStore) async throws -> [PersonalBookmark] {
        let access = try bookmarkAccess(in: store)
        let rows = try await store.bookmarks(access)
        try requireOpening(access.opening)
        try Task.checkCancellation()
        return rows
    }

    func prepareBookmark(
        in store: LibraryStore, removing target: PersonalBookmark? = nil, registered passage: Passage? = nil
    ) throws -> BookmarkEdit {
        try Task.checkCancellation()
        let access = try bookmarkAccess(in: store)
        guard canEditBookmarks else { throw ReadingError.stale }
        let action: BookmarkEdit.Action
        if let target {
            try access.require(target)
            action = .remove(target.id)
        } else if let passage {
            guard access.digest != nil else { throw ReadingError.stale }
            action = .add(passage)
        } else {
            let reading = try perform(.read)
            action = .add(try reading.page.passage(at: reading.anchor))
        }
        // Seal and enqueue on the window actor before the first suspension.
        // Lock can discard the edit immediately, leaving only this warning.
        var marker: UUID?
        if scope == .protected {
            let notice = try store.identity.warning(for: access.document, permit: access.permit)
            store.changes.warnings.enqueue(notice, in: store)
            marker = notice.id
        }
        return BookmarkEdit(access: access, store: store, action: action, marker: marker)
    }

    func commitBookmark(_ edit: BookmarkEdit) async throws -> PersonalBookmark {
        if edit.marker != nil, await !edit.store.finishWarnings() { throw StorageFailure.unavailable }
        try requireOpening(edit.access.opening)
        let saved = try await edit.store.commitBookmark(edit, from: self)
        try requireOpening(edit.access.opening)
        return saved
    }

    @discardableResult public func addBookmark(in store: LibraryStore) async throws -> PersonalBookmark {
        try await commitBookmark(prepareBookmark(in: store))
    }

    public func removeBookmark(_ bookmark: PersonalBookmark, in store: LibraryStore) async throws {
        _ = try await commitBookmark(prepareBookmark(in: store, removing: bookmark))
    }
}

extension LibraryStore {
    func bookmarkRows(_ access: BookmarkAccess) throws
        -> (rows: [PersonalBookmark], excerpts: [UUID: BookmarkExcerpt])
    {
        try CatalogDatabase.transaction(files, .read, permit: access.permit) { db in
            let loaded = try access.read(db)
            // Register while the store still serializes the catalog read.
            func lifetime(_ revision: UUID) -> ListingLifetime? {
                guard access.digest == nil else { return nil }
                return changes.readingLifetime(for: access.document, revision: revision)
            }
            let displayed = lifetime(access.revision)
            var captions: [UUID: BookmarkExcerpt] = [:]
            let rows = loaded.set.entries.map { entry in
                if loaded.text, let quote = entry.passage.quote {
                    let line = quote.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                    if !line.isEmpty {
                        captions[entry.id] = BookmarkExcerpt(
                            text: line, displayed: displayed,
                            source: entry.revision == access.revision ? nil : lifetime(entry.revision))
                    }
                }
                return PersonalBookmark(entry, access: access)
            }
            return (rows, captions)
        }
    }

    fileprivate func bookmarks(_ access: BookmarkAccess) throws -> [PersonalBookmark] {
        try CatalogDatabase.transaction(files, .read, permit: access.permit) { db in
            try access.read(db).set.entries.map { PersonalBookmark($0, access: access) }
        }
    }

    fileprivate func commitBookmark(_ edit: BookmarkEdit, from writer: WindowSession) async throws
        -> PersonalBookmark
    {
        // A lock after COMMIT can still deny the writer its result. Other
        // authorized windows must reload their own lists in that case too.
        var committed = false
        let result = Result {
            try writeBookmark(edit) {
                committed = true
                checkpoint(.committedBookmarks)
            }
        }
        if committed { await changes.changedBookmarks(edit.access.document, in: self, from: writer) }
        return try result.get()
    }

    private func writeBookmark(_ edit: BookmarkEdit, didCommit: () -> Void) throws -> PersonalBookmark {
        let access = edit.access
        let result: Result<PersonalBookmark, ReadingError> = try CatalogDatabase.transaction(
            files, .write, permit: access.permit, didCommit: didCommit
        ) { db in
            var saved = try access.read(db)
            // Confirmed refusals are not interrupted writes. Remove the notice
            // in the same commit, including a stale delete in a second window.
            if let marker = edit.marker {
                try db.remove(marker, kind: .recovery)
            }
            let entry: StoredBookmark
            switch edit.action {
            case .add(let passage):
                guard saved.add else { return .failure(.restricted) }
                if let existing = saved.set.entries.first(where: {
                    $0.revision == access.revision && $0.passage.position == passage.position
                }) {
                    return .success(PersonalBookmark(existing, access: access))
                }
                entry = StoredBookmark(
                    id: UUID(), revision: access.revision, savedAt: now(),
                    passage: saved.text ? passage : passage.coordinatesOnly())
                saved.set.entries.insert(entry, at: 0)
            case .remove(let id):
                guard let index = saved.set.entries.firstIndex(where: { $0.id == id })
                else { return .failure(.stale) }
                entry = saved.set.entries.remove(at: index)
            }
            try db.save(saved.set)
            checkpoint(.willCommitBookmarks)
            return .success(PersonalBookmark(entry, access: access))
        }
        return try result.get()
    }
}
