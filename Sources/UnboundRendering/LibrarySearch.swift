import Foundation
import UnboundCore

public enum LibrarySource: String, CaseIterable, Sendable {
    case all, pinned, linked, local
}

public enum LibraryOrder: CaseIterable, Sendable {
    case lastRead, title
}

public enum LibraryAction: Sendable {
    case search(String)
    case filter(LibrarySource)
    case sort(LibraryOrder)
    case select(UUID)
    case next, previous
}

extension RememberedLink {
    public var displayName: String {
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return title }
        return host ?? String(localized: "Linked PDF")
    }
}

extension RecentDocument {
    public var displayName: String {
        switch self {
        case .file(let saved): saved.name
        case .link(let entry): entry.displayName
        }
    }

    public var host: String? {
        if case .link(let entry) = self { return entry.host }
        return nil
    }

    public var position: SavedPosition? {
        switch self {
        case .file(let saved): saved.position
        case .link(let entry): entry.position
        }
    }

    static func mostRecent(_ lhs: Self, _ rhs: Self) -> Bool {
        lhs.lastRead == rhs.lastRead ? lhs.id.uuidString < rhs.id.uuidString : lhs.lastRead > rhs.lastRead
    }
}

/// Keep only identities for the previous ordering. A selected row can move
/// or disappear while the library is covered by a document or management.
struct LibrarySelection {
    let document: UUID
    let neighbors: [UUID]

    func resolve(in rows: [RecentDocument]) -> UUID? {
        guard !rows.isEmpty else { return nil }
        if rows.contains(where: { $0.id == document }) { return document }
        guard let index = neighbors.firstIndex(of: document) else { return rows.first?.id }
        let remaining = Set(rows.map(\.id))
        for distance in 1..<neighbors.count {
            for other in [index + distance, index - distance] where neighbors.indices.contains(other) {
                if remaining.contains(neighbors[other]) { return neighbors[other] }
            }
        }
        return rows[min(index, rows.count - 1)].id
    }
}

extension WindowLibrary {
    public func count(_ filter: LibrarySource) -> Int? {
        // Observe the listing even when hidden, so a fresh load after unlock
        // invalidates views that read only the count.
        let count = countIfAvailable(filter)
        return session.canPresentMetadata ? count : 0
    }

    private func countIfAvailable(_ filter: LibrarySource) -> Int? {
        guard countsAvailable else { return nil }
        return switch filter {
        case .all: filesUnavailable || linksUnavailable ? nil : listedFiles.count + listedLinks.count
        case .pinned: linksUnavailable ? nil : pinnedLinks.count
        case .linked: linksUnavailable ? nil : listedLinks.count
        case .local: filesUnavailable ? nil : listedFiles.count
        }
    }

    public var results: [RecentDocument] {
        // Search remains editable while loading. Keyboard commands can
        // only select or open a row the Library is ready to present.
        guard !isLoading else { return [] }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var documents = [RecentDocument]()
        if source == .all || source == .local { documents += listedFiles.map(RecentDocument.file) }
        if source != .local {
            let entries = source == .pinned ? pinnedLinks : listedLinks
            documents += entries.map(RecentDocument.link)
        }
        if !term.isEmpty {
            documents.removeAll {
                !$0.displayName.localizedStandardContains(term)
                    && $0.host?.localizedStandardContains(term) != true
            }
        }
        if order == .title {
            documents.sort {
                let comparison = $0.displayName.localizedStandardCompare($1.displayName)
                return comparison == .orderedSame
                    ? RecentDocument.mostRecent($0, $1) : comparison == .orderedAscending
            }
        } else {
            documents.sort(by: RecentDocument.mostRecent)
        }
        return session.canPresentMetadata ? documents : []
    }

    public var hasSelection: Bool { selection != nil }

    public func selected(in rows: [RecentDocument]) -> UUID? { selection?.resolve(in: rows) }

    /// Remember the order the reader returned to, including a focused move
    /// that promoted their PDF. An incomplete listing is not a removal.
    func reconcileSelection() {
        guard let selection, count(source) != nil else { return }
        let rows = results
        guard let id = selection.resolve(in: rows) else { return }
        let order = rows.map(\.id)
        if selection.document != id || selection.neighbors != order {
            self.selection = LibrarySelection(document: id, neighbors: order)
        }
    }

    fileprivate func select(_ id: UUID, in rows: [RecentDocument]) -> Bool {
        guard rows.contains(where: { $0.id == id }) else { return false }
        selection = LibrarySelection(document: id, neighbors: rows.map(\.id))
        return true
    }
}

extension ReaderWindow {
    public func bindLibraryEditor(_ editor: any ReadingSurface, from token: UUID) -> Bool {
        guard libraryID == token, (try? session.permit()) != nil else { return false }
        session.bindWindow(editor)
        return true
    }

    /// An editor or table callback may arrive after dismissal, lock or reauthentication.
    @discardableResult
    public func browse(_ action: LibraryAction, from token: UUID) -> Bool {
        guard libraryID == token, management.id == nil, storage.id == nil, removal.prompt == nil,
            (try? session.permit()) != nil
        else { return false }
        switch action {
        case .search(let text):
            guard library.query != text else { return true }
            library.query = text
            library.selection = nil
        case .filter(let source):
            guard source != library.source else { return true }
            library.source = source
            library.selection = nil
        case .sort(let order):
            let id = library.selected(in: library.results)
            library.order = order
            if let id { return library.select(id, in: library.results) }
        case .select(let id):
            return library.select(id, in: library.results)
        case .next, .previous:
            let rows = library.results
            guard !rows.isEmpty else { return false }
            let current = library.selected(in: rows)
            let index = rows.firstIndex { $0.id == current }
            let next: Int
            if case .next = action {
                next = min((index ?? -1) + 1, rows.count - 1)
            } else {
                next = max((index ?? rows.count) - 1, 0)
            }
            return library.select(rows[next].id, in: rows)
        }
        return true
    }
}
