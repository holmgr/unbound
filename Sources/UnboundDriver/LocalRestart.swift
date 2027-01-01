import Darwin
import Foundation
import UnboundCore
import UnboundFixtures

/// Only synthetic files inside the validated scenario profile can be opened.
@MainActor
enum LocalRestart {
    private nonisolated static let instant = Date(timeIntervalSince1970: 1_700_000_000)
    private static let target = SourcePosition(page: 1, offset: 322)

    private static func location(_ profile: URL) -> (root: URL, file: URL) {
        let root = profile.appending(component: Operation.recoverLocal.rawValue)
        return (root, root.appending(component: "Gauge.pdf"))
    }

    private static func restoredWindow(_ profile: URL) throws -> WindowSession {
        guard let id = UUID(uuidString: String(profile.lastPathComponent.dropFirst("unbound-".count)))
        else { throw InputError.profileFailure }
        return WindowSession(scope: .ordinary, id: id)
    }

    static func worker(_ phase: ColdRestart.Phase, profile: URL) async throws {
        if phase == .inspect {
            let reader = WindowSession(scope: .ordinary)
            try await inspectOriginal(profile, session: reader)
            reader.close()
            try await HistoricalRelink(profile).inspect(firstRestore: true)
            return
        }
        let (root, file) = location(profile)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        try await HistoricalRelink(profile).write()
        let reader = try restoredWindow(profile)
        try ReferenceManual.pdf(.original).write(to: file, options: .withoutOverwriting)
        let store = LibraryStore(root: root, scope: .ordinary, now: { instant })
        let files = LocalFiles()
        try await reader.openFile(file, using: files)
        try await reader.rememberLocal(in: store, using: files)
        try await reader.showPage(1, at: target)
        var style = ReaderStyle()
        style.pointSize = 24
        try reader.perform(.style(style))
        try reader.perform(.mode(.original))
        try await store.save(reader.captureProgress(.focusedNavigation))
        try await reader.showPage(2)
        try await store.save(reader.captureProgress(.restoreWindow))
        stopFixtureProcess()
    }

    static func inspect(_ profile: URL, session: WindowSession) async throws {
        try await inspectOriginal(profile, session: session)
        try await HistoricalRelink(profile).inspect(firstRestore: false)
    }

    private static func inspectOriginal(_ profile: URL, session: WindowSession) async throws {
        let (root, file) = location(profile)
        let store = LibraryStore(root: root, scope: .ordinary, now: { instant })
        let grant = try session.permit()
        let report = try await store.recover(permit: grant)
        let items = try await store.localItems(permit: grant)
        guard report.stages == 0, report.orphans == 0, report.missing == 0, report.interrupted == 0,
            items.count == 1, let id = items.first?.id, try await store.documentIDs(permit: grant).isEmpty
        else { throw InputError.profileFailure }
        let window = try restoredWindow(profile)
        defer { window.close() }
        guard try await window.destination(in: store) == .local(id),
            try await session.destination(in: store) == nil
        else { throw InputError.profileFailure }
        let prior = try await window.reopenLocal(id, from: store, using: LocalFiles(), restoring: true)
        guard prior.anchor.page == 2, prior.mode == .original, prior.style.pointSize == 24
        else { throw InputError.profileFailure }
        let reading = try await session.reopenLocal(id, from: store, using: LocalFiles())
        let source = ReferenceManual.pdf(.original)
        guard reading.origin == .local, reading.mode == .original, reading.anchor == target,
            reading.style.pointSize == 24, try session.originalBytes(for: reading.revision) == source,
            try Data(contentsOf: file) == source
        else { throw InputError.profileFailure }
    }

    /// Keep a second catalog so a Locate cannot affect the reading returned by recoverLocal.
    @MainActor private struct HistoricalRelink {
        let root: URL
        let file: URL
        let copy: URL
        let revisions: URL
        let store: LibraryStore
        let old: WindowSession
        let files = LocalFiles()
        let original = ReferenceManual.pdf(.original)
        let replacement = ReferenceManual.pdf(.inserted)
        let previous = SourcePosition(page: 1, offset: 334)
        let continued = SourcePosition(page: 3, offset: 111)
        let accepted = SourcePosition(page: 2, offset: 337)
        let oldStyle: ReaderStyle
        let newStyle: ReaderStyle

        init(_ profile: URL) throws {
            old = try restoredWindow(profile)
            root = location(profile).root.appending(component: "History")
            file = root.appending(component: "Guide.pdf")
            copy = root.appending(component: "Original.pdf")
            revisions = root.appending(component: "revisions.json")
            store = LibraryStore(root: root, scope: .ordinary, now: { instant })
            var style = ReaderStyle()
            style.pointSize = 26
            style.palette = .sepia
            oldStyle = style
            style.pointSize = 21
            style.palette = .paper
            newStyle = style
        }

        func write() async throws {
            let reader = WindowSession(scope: .ordinary)
            defer {
                reader.close()
                old.close()
            }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            try original.write(to: copy, options: .withoutOverwriting)
            try original.write(to: file, options: .withoutOverwriting)
            let first = try await reader.openFile(file, using: files)
            let id = try await reader.rememberLocal(in: store, using: files)
            try await old.reopenLocal(id, from: store, using: files)
            try await old.showPage(previous.page, at: previous)
            try old.perform(.style(oldStyle))
            try old.perform(.mode(.original))
            try await store.save(old.captureProgress(.restoreWindow))

            try replacement.write(to: file, options: .atomic)
            guard let change = try await reader.replacement(using: files), change.id != first.revision,
                try await reader.acceptReplacement(change, using: files, resolution: .beginning)
                    == .displayed(change.id),
                try old.originalBytes(for: first.revision) == original
            else { throw InputError.profileFailure }
            try await reader.showPage(accepted.page, at: accepted)
            try reader.perform(.style(newStyle))
            try await store.save(reader.captureProgress(.focusedNavigation))
            // Only the fixture carries these expected identities across processes.
            try JSONEncoder().encode([first.revision, change.id]).write(
                to: revisions, options: .withoutOverwriting)
        }

        func inspect(firstRestore: Bool) async throws {
            let fresh = WindowSession(scope: .ordinary)
            defer {
                fresh.close()
                old.close()
            }
            let grant = try old.permit()
            let report = try await store.recover(permit: grant)
            let items = try await store.localItems(permit: grant)
            guard report.stages == 0, report.orphans == 0, report.missing == 0, report.interrupted == 0,
                items.count == 1, let item = items.first, item.name == file.lastPathComponent,
                item.position?.page == accepted.page + 1, try await store.documentIDs(permit: grant).isEmpty,
                try await old.destination(in: store) == .local(item.id),
                try await fresh.destination(in: store) == nil
            else { throw InputError.profileFailure }
            if firstRestore { try await checkRefusals(item.id, fresh: fresh) }

            let recovered = try await old.relinkLocal(
                item.id, to: copy, in: store, using: files, restoring: true)
            let expected = try JSONDecoder().decode([UUID].self, from: Data(contentsOf: revisions))
            guard recovered.origin == .local, recovered.document == item.id,
                [recovered.revision, item.revision] == expected,
                recovered.anchor == (firstRestore ? previous : continued),
                recovered.mode == .original, recovered.style == oldStyle,
                try old.originalBytes(for: recovered.revision) == original
            else { throw InputError.profileFailure }
            if firstRestore {
                try await old.showPage(continued.page, at: continued)
                try await store.save(old.captureProgress(.focusedNavigation))
            }
            let current = try await fresh.reopenLocal(item.id, from: store, using: files)
            guard current.origin == .local, current.document == item.id, current.revision == item.revision,
                current.anchor == accepted, current.mode == .reader, current.style == newStyle,
                try fresh.originalBytes(for: current.revision) == replacement,
                try old.perform(.read).anchor == continued,
                try old.originalBytes(for: recovered.revision) == original,
                try Data(contentsOf: file) == replacement, try Data(contentsOf: copy) == original
            else { throw InputError.profileFailure }
        }

        private func checkRefusals(_ id: UUID, fresh: WindowSession) async throws {
            do {
                try await old.reopenLocal(id, from: store, using: files, restoring: true)
                throw InputError.profileFailure
            } catch LocalFailure.changed {}
            // The wrong window, a fresh open and the wrong bytes must each be rejected.
            for (window, selection, restoring) in [
                (fresh, copy, true), (old, copy, false), (old, file, true),
            ] {
                do {
                    try await window.relinkLocal(
                        id, to: selection, in: store, using: files, restoring: restoring)
                    throw InputError.profileFailure
                } catch LocalFailure.changed {}
            }
            guard try await fresh.destination(in: store) == nil else { throw InputError.profileFailure }
        }
    }
}
