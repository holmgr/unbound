import Foundation
import UnboundCore
import UnboundFixtures

/// Only the fixture owner replaces the synthetic PDF. Each reader reopens
/// through the remembered file grant without a transport or a supplied path.
@MainActor
enum PassageRestart {
    private nonisolated static let instant = Date(timeIntervalSince1970: 1_700_000_000)
    private static let point = SourcePosition(page: 1, offset: 322)
    private static let next = SourcePosition(page: 2, offset: 322)

    private static func root(_ profile: URL) -> URL {
        profile.appending(component: Operation.recoverPassage.rawValue)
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
            let store = LibraryStore(root: directory, scope: .ordinary, now: { instant })
            try await session.openFile(file, using: files)
            let display = ReadingPresentation(session: session)
            try await display.presentCurrent()
            try await session.rememberLocal(in: store, using: files)
            try display.progress.begin(in: store)
            display.isFocused = { true }
            try await display.go(to: point.page)
            // A page turn alone must not satisfy the exact passage check after restart.
            guard let focus = display.focus else { throw InputError.profileFailure }
            _ = try display.selectInReader(point, from: focus)
            guard display.reading?.anchor == point, await display.progress.flush() == .saved else {
                throw InputError.profileFailure
            }
            stopFixtureProcess()
        }

        let store = try await inspect(profile, session: session)
        let original = try session.perform(.read)
        for edition in [ReferenceManual.inserted, .duplicated, .deleted, .original] {
            let prior = try session.perform(.read)
            let bytes = ReferenceManual.pdf(edition)
            try bytes.write(to: file, options: .atomic)
            guard let change = try await session.replacement(using: files), change.id != prior.revision,
                (edition == .original) == (change.id == original.revision)
            else { throw InputError.profileFailure }
            let result = try await session.acceptReplacement(change, using: files)
            if case .needsChoice = result {
                let current = try session.perform(.read)
                guard current.revision == prior.revision, current.anchor == prior.anchor,
                    try await store.localItems(permit: session.permit()).first?.revision == prior.revision
                else { throw InputError.profileFailure }
            }
            switch edition {
            case .original, .inserted:
                guard result == .displayed(change.id) else { throw InputError.profileFailure }
            case .duplicated:
                guard result == .needsChoice(.ambiguous([point, next])),
                    try await session.acceptReplacement(change, using: files, resolution: .match(point))
                        == .displayed(change.id)
                else { throw InputError.profileFailure }
            case .deleted:
                guard result == .needsChoice(.missing(section: nil)) else { throw InputError.profileFailure }
                continue
            }
            let reading = try session.perform(.read)
            guard reading.document == original.document, reading.revision == change.id,
                reading.anchor == (edition == .inserted ? next : point),
                try session.originalBytes(for: reading.revision) == bytes
            else { throw InputError.profileFailure }
        }
    }

    @discardableResult
    static func inspect(_ profile: URL, session: WindowSession) async throws -> LibraryStore {
        let store = LibraryStore(root: root(profile), scope: .ordinary, now: { instant })
        let permit = try session.permit()
        let report = try await store.recover(permit: permit)
        let files = try await store.localItems(permit: permit)
        guard report.stages == 0, report.orphans == 0, report.missing == 0, report.interrupted == 0,
            files.count == 1, let item = files.first, item.position?.page == point.page + 1,
            try await store.documentIDs(permit: permit).isEmpty
        else { throw InputError.profileFailure }
        let reading = try await session.reopenLocal(item.id, from: store, using: LocalFiles())
        guard reading.origin == .local, reading.document == item.id, reading.revision == item.revision,
            reading.mode == .reader, reading.anchor == point,
            try session.originalBytes(for: reading.revision) == ReferenceManual.pdf(.original)
        else { throw InputError.profileFailure }
        return store
    }
}
