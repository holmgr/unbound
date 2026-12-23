import Foundation
import UnboundCore
import UnboundFixtures

/// The fixture owner replaces its own synthetic PDF. The reader has only its
/// remembered read grant and no provider, URL or first-party network client.
@MainActor
enum BookmarkRestart {
    private nonisolated static let instant = Date(timeIntervalSince1970: 1_700_000_000)
    private static let point = SourcePosition(page: 1, offset: 322)
    private static let next = SourcePosition(page: 2, offset: 322)

    private static func root(_ profile: URL) -> URL {
        profile.appending(component: Operation.recoverBookmarks.rawValue)
    }

    static func worker(_ phase: ColdRestart.Phase, profile: URL) async throws {
        let session = WindowSession(scope: .ordinary)
        defer { session.close() }
        let directory = root(profile)
        let file = directory.appending(component: "Gauge.pdf")
        let files = LocalFiles()
        if phase == .write {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            try ReferenceManual.pdf(.original).write(to: file, options: .withoutOverwriting)
            let store = LibraryStore(
                root: directory, scope: .ordinary, now: { instant },
                checkpoint: {
                    if $0 == .committedBookmarks { stopFixtureProcess() }
                })
            try await session.openFile(file, using: files)
            try await session.rememberLocal(in: store, using: files)
            try await session.showPage(point.page, at: point)
            try await session.addBookmark(in: store)
            throw InputError.profileFailure
        }
        let store = try await inspect(profile, session: session)
        for edition in [ReferenceManual.inserted, .duplicated, .deleted, .original] {
            let bytes = ReferenceManual.pdf(edition)
            try bytes.write(to: file, options: .atomic)
            guard let change = try await session.replacement(using: files),
                try await session.acceptReplacement(change, using: files, resolution: .beginning)
                    == .displayed(change.id),
                let mark = try await session.bookmarks(in: store).first, mark.position == point
            else { throw InputError.profileFailure }
            let visit = try await session.visit(mark, in: store)
            let reading = try session.perform(.inspect)
            guard try session.originalBytes(for: reading.revision) == bytes else {
                throw InputError.profileFailure
            }
            switch edition {
            case .original, .inserted:
                guard visit == .displayed, reading.anchor == (edition == .original ? point : next)
                else { throw InputError.profileFailure }
            case .duplicated:
                guard visit == .needsChoice(.ambiguous([point, next])), reading.anchor.page == 0,
                    try await session.visit(mark, in: store, resolution: .match(next)) == .displayed,
                    try session.perform(.inspect).anchor == next
                else { throw InputError.profileFailure }
            case .deleted:
                guard visit == .needsChoice(.missing(section: nil)), reading.anchor.page == 0
                else { throw InputError.profileFailure }
            }
        }
    }

    @discardableResult
    static func inspect(_ profile: URL, session: WindowSession) async throws -> LibraryStore {
        let store = LibraryStore(root: root(profile), scope: .ordinary, now: { instant })
        let permit = try session.permit()
        let report = try await store.recover(permit: permit)
        let files = try await store.localItems(permit: permit)
        guard report.interrupted == 0, report.missing == 0, report.orphans == 0, files.count == 1,
            let id = files.first?.id, try await store.documentIDs(permit: permit).isEmpty,
            try await session.reopenLocal(id, from: store, using: LocalFiles()).anchor.page == 0
        else { throw InputError.profileFailure }
        let entries = try await session.bookmarks(in: store)
        guard entries.count == 1, let bookmark = entries.first, bookmark.position == point,
            try await session.visit(bookmark, in: store) == .displayed,
            try session.perform(.inspect).anchor == point
        else { throw InputError.profileFailure }
        return store
    }
}
