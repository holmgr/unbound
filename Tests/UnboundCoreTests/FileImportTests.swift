import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

struct FileImportTests {
    @Test(.libraryFixture, arguments: [false, true]) @MainActor
    func independentCopiesAndOfflineRetry(damageFirst: Bool) async throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        let instance = try library.create()
        let store = FileImport(library: library)
        let reader = WindowSession(scope: .ordinary)
        let permit = try reader.permit()
        let file = space.root.appending(component: "manual.pdf")
        let bytes = ReferenceManual.pdf(.original)
        try bytes.write(to: file)
        let grant = CountingGrant(acquired: true)
        let selection = try await store.select(file, using: LocalFiles(scopes: grant), permit: permit)
        #expect(grant.events == [true, false])
        #expect(selection.request.instance == instance)
        try ReferenceManual.pdf(.inserted).write(to: file, options: .atomic)
        let first = try await reader.importPDF(selection, into: store)
        #expect(try reader.originalBytes(for: first.revision) == bytes)
        #expect(try Data(contentsOf: file) != bytes)
        let changed = try await store.select(file, using: LocalFiles(), permit: permit)
        #expect(try await store.existing(changed, permit: permit) == nil)
        try bytes.write(to: file)
        let second = try await store.select(file, using: LocalFiles(), permit: permit)
        let match = try await store.existing(second, permit: permit)
        #expect(match?.document == first.document)
        let copy = try await reader.importPDF(second, into: store)
        #expect(copy.document != first.document && copy.revision != first.revision)
        try FileManager.default.removeItem(at: file)
        let fresh = FileImport(library: library)
        let saved = try #require(try await fresh.outcome(selection.request, permit: permit))
        #expect(saved.document == first.document && saved.revision == first.revision && saved.data == bytes)
        let retry = try await fresh.select(
            file, using: LocalFiles(scopes: grant), permit: permit, retry: selection.request)
        let reopened = try await reader.importPDF(retry, into: fresh)
        #expect(reopened.document == first.document && reopened.revision == first.revision)
        #expect(grant.events == [true, false])
        let files = ManagedFiles(root: space.root.appending(component: library.live), scope: .ordinary)
        let damaged = damageFirst ? first : copy
        let survivor = damageFirst ? copy : first
        try Data().write(to: files.path(damaged.revision, staged: false))
        await #expect(throws: StorageFailure.corrupt) {
            try await fresh.outcome(damageFirst ? selection.request : second.request, permit: permit)
        }
        let intact = try await fresh.existing(second, permit: permit)
        #expect(intact?.document == survivor.document && intact?.data == bytes)
        try Data().write(to: files.path(survivor.revision, staged: false))
        await #expect(throws: StorageFailure.corrupt) { try await fresh.existing(second, permit: permit) }
    }
}

extension FileImportTests {
    @Test(.libraryFixture, arguments: ["cancel", "full", "revoke", "lost"])
    func interruptedImport(_ failure: String) async throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        let instance = try library.create()
        let store = FileImport(library: library)
        let file = space.root.appending(component: "manual.pdf")
        let bytes = ReferenceManual.pdf(.original)
        try bytes.write(to: file)
        let permit = SessionPermit()
        let selection = try await store.select(file, using: LocalFiles(), permit: permit)
        let attempt = Task {
            try await store.save(selection, permit: permit) { step in
                switch (failure, step) {
                case ("cancel", .writing): withUnsafeCurrentTask { $0?.cancel() }
                case ("full", .writing): throw StorageFailure.outOfSpace
                case ("revoke", .installed): permit.revoke()
                case ("lost", .committed): throw StorageFailure.unavailable
                default: break
                }
            }
        }
        switch failure {
        case "cancel": await #expect(throws: CancellationError.self) { try await attempt.value }
        case "full": await #expect(throws: StorageFailure.outOfSpace) { try await attempt.value }
        case "revoke": await #expect(throws: ReadingError.stale) { try await attempt.value }
        default: await #expect(throws: StorageFailure.unavailable) { try await attempt.value }
        }
        #expect(try library.open() == instance)
        #expect(try Data(contentsOf: file) == bytes)
        let fresh = FileImport(library: library)
        let grant = SessionPermit()
        let saved = try await fresh.outcome(selection.request, permit: grant)
        #expect((saved != nil) == (failure == "lost"))
        let completed = try await fresh.save(selection, permit: grant)
        let replay = try await fresh.save(selection, permit: grant)
        #expect(completed.data == bytes && completed.document == replay.document)
        #expect(completed.revision == replay.revision)
        if let saved { #expect(saved.document == completed.document) }
        #expect(space.files.filter { $0.pathExtension == "body" }.count == 1)
        #expect(!space.files.contains { $0.pathExtension == "partial" })
    }

    @Test(.libraryFixture)
    func rejectChangedOrInvalidInput() async throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        _ = try library.create()
        let store = FileImport(library: library)
        let file = space.root.appending(component: "manual.pdf")
        let permit = SessionPermit()
        let grant = CountingGrant(acquired: true)
        let source = LocalFiles(scopes: grant)
        try Data("invalid".utf8).write(to: file)
        await #expect(throws: PDFReadError.invalid) {
            try await store.select(file, using: source, permit: permit)
        }
        try ReferenceManual.pdf(.original).write(to: file)
        let selected = try await store.select(file, using: source, permit: permit)
        try ReferenceManual.pdf(.inserted).write(to: file)
        await #expect(throws: StorageFailure.conflict) {
            try await store.select(file, using: source, permit: permit, retry: selected.request)
        }
        #expect(grant.events == [true, false, true, false, true, false])
        #expect(try await store.outcome(selected.request, permit: permit) == nil)
        #expect(!space.files.contains { $0.pathExtension == "body" })
    }
}

extension FileImportTests {
    @Test(.libraryFixture)
    func concurrentReplayRejectsOtherLibrariesAndConflictingRequests() async throws {
        let home = try ScratchSpace()
        defer { try? home.remove() }
        let other = try ScratchSpace()
        defer { try? other.remove() }
        let library = ImportedLibrary(support: home.root)
        let instance = try library.create()
        let sibling = ImportedLibrary(support: other.root)
        _ = try sibling.create()
        let store = FileImport(library: library)
        let permit = SessionPermit()
        let file = home.root.appending(component: "manual.pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        let selection = try await store.select(file, using: LocalFiles(), permit: permit)
        await #expect(throws: StorageFailure.conflict) {
            try await FileImport(library: sibling).save(selection, permit: permit)
        }
        async let first = store.save(selection, permit: permit)
        async let second = store.save(selection, permit: permit)
        let (a, b) = try await (first, second)
        #expect(a.document == b.document && a.revision == b.revision)
        let conflicting = ImportRequest(
            instance: instance, operation: selection.request.operation, digest: Data())
        await #expect(throws: StorageFailure.conflict) {
            try await store.outcome(conflicting, permit: permit)
        }
        #expect(home.files.filter { $0.pathExtension == "body" }.count == 1)
        #expect(!other.files.contains { $0.pathExtension == "body" })
    }
}

extension FileImportTests {
    @Test(.libraryFixture) @MainActor
    func failedImportAllowsRestoration() async throws {
        let home = try ScratchSpace()
        defer { try? home.remove() }
        let other = try ScratchSpace()
        defer { try? other.remove() }
        let library = ImportedLibrary(support: home.root)
        let sibling = ImportedLibrary(support: other.root)
        _ = try library.create()
        _ = try sibling.create()
        let reader = WindowSession(scope: .ordinary)
        let file = home.root.appending(component: "manual.pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        let selection = try await FileImport(library: library).select(
            file, using: LocalFiles(), permit: reader.permit())
        await #expect(throws: StorageFailure.conflict) {
            try await reader.importPDF(selection, into: FileImport(library: sibling))
        }
        _ = try reader.beginRestoration()
    }
}
