import UnboundCore

extension ReaderWindow {
    /// File menu items outlive their presenting views. Only ordinary rows
    /// belong here. Private readers use their own covered library instead.
    public var menuRecents: [RecentDocument] {
        guard session.scope == .ordinary, !session.isClosed else { return [] }
        return library.recentDocuments(limit: 10)
    }

    @discardableResult
    public func openRecent(_ item: RecentDocument) -> Task<Void, Never>? {
        guard session.scope == .ordinary, canEnterLink else { return nil }
        switch item {
        case .file(let saved):
            guard library.contains(saved) else { return nil }
            return reopenLocal(saved.id)
        case .link(let entry):
            guard library.contains(entry) else { return nil }
            return reopenLinked(SavedTarget(entry))
        }
    }
}
