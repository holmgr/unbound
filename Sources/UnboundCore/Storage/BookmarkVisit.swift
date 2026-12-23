import Foundation

public enum BookmarkVisit: Sendable, Equatable {
    case displayed
    case needsChoice(PassageMatch)
}

enum BookmarkTarget: Sendable {
    case page(ReadingPage, SourcePosition)
    case question(PassageMatch)
}

extension LibraryStore {
    fileprivate func entry(_ id: UUID, access: BookmarkAccess) throws -> StoredBookmark {
        try CatalogDatabase.transaction(files, .read, permit: access.permit) { db in
            guard let entry = try access.read(db).set.entries.first(where: { $0.id == id })
            else { throw ReadingError.stale }
            return entry
        }
    }
}

extension BookmarkAccess {
    func target(
        _ id: UUID, in store: LibraryStore, source: SourcePDF, resolution: RevisionResolution
    ) async throws -> BookmarkTarget {
        let saved = try await store.entry(id, access: self)
        let match: PassageMatch
        if saved.revision == revision {
            match = .exact(saved.passage.position)
        } else {
            // Search only on demand. A list of bookmarks must not make
            // opening a manual scan every page for every saved passage.
            match = try await source.resolve(saved.passage)
        }
        let target: BookmarkTarget
        switch (resolution, match) {
        case (.automatic, .exact(let position)):
            target = try await .page(source.readingPage(at: position.page), position)
        case (.automatic, _):
            target = .question(match)
        case (_, .exact):
            throw ReadingError.invalidPosition
        case (.match(let position), .ambiguous(let matches)) where matches.contains(position):
            target = try await .page(source.readingPage(at: position.page), position)
        case (.match(let position), .missing(let section)) where section == position:
            target = try await .page(source.readingPage(at: position.page), position)
        case (.samePage, _), (.beginning, _):
            let index: Int
            if case .samePage = resolution { index = saved.passage.position.page } else { index = 0 }
            guard index < (try await source.inspect().pageCount) else { throw ReadingError.invalidPosition }
            let page = try await source.readingPage(at: index)
            target = .page(page, page.start)
        default:
            throw ReadingError.invalidPosition
        }
        // A different window can remove the mark or a policy change can
        // revoke the quote while the destination PDF is being searched.
        guard try await store.entry(id, access: self) == saved else { throw ReadingError.stale }
        return target
    }
}
