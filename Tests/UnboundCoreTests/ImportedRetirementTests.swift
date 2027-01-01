import Foundation
import Testing

@testable import UnboundCore

struct ImportedRetirementTests {
    @Test(.libraryFixture, arguments: ImportedLibrary.RetirementStep.allCases)
    func interruptedRetirementOnlyResumesAfterCommit(step: ImportedLibrary.RetirementStep) throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        let ordinary = try library.create()
        let items = FixtureItems()
        let keys = try items.adapter()
        let id = try library.setUpPrivate(using: keys)
        let review = try library.reviewRetirement(using: keys)
        #expect(throws: CancellationError.self) {
            try library.retire(review, using: keys) { at in
                if at == step { throw CancellationError() }
            }
        }
        let reopened = ImportedLibrary(support: space.root)
        if step == .prepared {
            #expect(throws: StorageFailure.conflict) { try reopened.resumeRetirement(using: keys) }
            #expect(items.deletions.isEmpty)
            #expect(try keys.control()?.phase == .active)
            let renewed = try reopened.reviewRetirement(using: keys)
            try reopened.retire(renewed, using: keys)
        }
        for _ in 0..<2 {
            let cold = ImportedLibrary(support: space.root)
            try cold.resumeRetirement(using: items.adapter())
            #expect(try cold.open() == ordinary)
            #expect(items.values.isEmpty)
        }
        let next = try reopened.setUpPrivate(using: keys)
        #expect(next != id)
        #expect(throws: StorageFailure.conflict) { try reopened.retire(review, using: keys) }
        #expect(try reopened.openPrivate(using: keys) == next)
    }

    @Test(.libraryFixture, arguments: [false, true])
    func unavailableKeyOrDirectoryStillAllowsExactRemoval(keyOnly: Bool) throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        let ordinary = try library.create()
        let items = FixtureItems()
        let keys = try items.adapter()
        let id = try library.setUpPrivate(using: keys)
        if keyOnly {
            let path = space.root.appending(path: "UnboundLibrary.noindex/Protected.noindex")
            try FileManager.default.removeItem(at: path)
        } else {
            items.values["protected-key-v1." + id.uuidString] = nil
        }
        let review = try library.reviewRetirement(using: keys)
        try library.retire(review, using: keys)
        #expect(items.values.isEmpty)
        #expect(try library.open() == ordinary)
    }

    @Test(.libraryFixture)
    func rejectChangedDirectoryAndUnsettledMoveBeforeDeletion() throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        _ = try library.create()
        let items = FixtureItems()
        let keys = try items.adapter()
        _ = try library.setUpPrivate(using: keys)
        let root = space.root.appending(component: "UnboundLibrary.noindex")
        let folder = root.appending(component: "Protected.noindex")
        let marker = root.appending(component: "move.pending")
        let review = try library.reviewRetirement(using: keys)
        try Data().write(to: marker)
        #expect(throws: StorageFailure.conflict) { try library.retire(review, using: keys) }
        try FileManager.default.removeItem(at: marker)
        let beforeReplacement = try library.reviewRetirement(using: keys)
        let original = space.root.appending(component: "original")
        try FileManager.default.moveItem(at: folder, to: original)
        try FileManager.default.copyItem(at: original, to: folder)
        #expect(throws: StorageFailure.conflict) { try library.retire(beforeReplacement, using: keys) }
        let renewed = try library.reviewRetirement(using: keys)
        #expect(throws: CancellationError.self) {
            try library.retire(renewed, using: keys) { if $0 == .committed { throw CancellationError() } }
        }
        try Data().write(to: marker)
        #expect(throws: StorageFailure.conflict) { try library.resumeRetirement(using: keys) }
        #expect(items.deletions.isEmpty)
    }
}

extension ImportedRetirementTests {
    @Test(.libraryFixture)
    func anotherOrdinaryLibraryCannotRetireAnUnrelatedPrivateKey() throws {
        let a = try ScratchSpace()
        defer { try? a.remove() }
        let b = try ScratchSpace()
        defer { try? b.remove() }
        let first = ImportedLibrary(support: a.root)
        let second = ImportedLibrary(support: b.root)
        _ = try first.create()
        _ = try second.create()
        let items = FixtureItems()
        let keys = try items.adapter()
        let original = try first.setUpPrivate(using: keys)
        #expect(throws: StorageFailure.conflict) { try second.reviewRetirement(using: keys) }
        #expect(throws: StorageFailure.conflict) { try second.setUpPrivate(using: keys) }
        #expect(try first.openPrivate(using: keys) == original)
        let review = try first.reviewRetirement(using: keys)
        #expect(throws: CancellationError.self) {
            try first.retire(review, using: keys) { if $0 == .committed { throw CancellationError() } }
        }
        #expect(throws: StorageFailure.conflict) { try second.resumeRetirement(using: keys) }
        #expect(items.deletions.isEmpty)
    }

    @Test(.libraryFixture)
    func disappearingReceiptCannotCommitRetirement() throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        _ = try library.create()
        let items = FixtureItems()
        let keys = try items.adapter()
        let id = try library.setUpPrivate(using: keys)
        let review = try library.reviewRetirement(using: keys)
        let receipt = space.root.appending(
            path: "UnboundLibrary.noindex/RemovingProtected.noindex/setup." + id.uuidString)
        #expect(throws: StorageFailure.conflict) {
            try library.retire(review, using: keys) { phase in
                if phase == .prepared { try FileManager.default.removeItem(at: receipt) }
            }
        }
        #expect(try keys.control()?.phase == .active)
        #expect(items.deletions.isEmpty)
    }
}

extension ImportedRetirementTests {
    @Test(.libraryFixture)
    func freshReviewCanKeepPrivateAfterInterruptedPreparation() throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        _ = try library.create()
        let items = FixtureItems()
        let keys = try items.adapter()
        let id = try library.setUpPrivate(using: keys)
        let first = try library.reviewRetirement(using: keys)
        #expect(throws: CancellationError.self) {
            try library.retire(first, using: keys) { if $0 == .prepared { throw CancellationError() } }
        }
        let fresh = ImportedLibrary(support: space.root)
        #expect(throws: StorageFailure.conflict) { try fresh.keepPrivate(first, using: keys) }
        let current = try fresh.reviewRetirement(using: keys)
        try fresh.keepPrivate(current, using: keys)
        #expect(try fresh.openPrivate(using: keys) == id)
        #expect(throws: StorageFailure.conflict) { try fresh.retire(first, using: keys) }
        #expect(throws: StorageFailure.conflict) { try fresh.retire(current, using: keys) }
        #expect(items.deletions.isEmpty)
        let last = try fresh.reviewRetirement(using: keys)
        #expect(throws: CancellationError.self) {
            try fresh.retire(last, using: keys) { if $0 == .committed { throw CancellationError() } }
        }
        #expect(throws: StorageFailure.conflict) { try fresh.keepPrivate(current, using: keys) }
    }
}

extension ImportedRetirementTests {
    @Test(.libraryFixture)
    func onlyOneReviewCanOutliveTheWriterLease() throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        _ = try library.create()
        let keys = try FixtureItems().adapter()
        _ = try library.setUpPrivate(using: keys)
        let other = ImportedLibrary(support: space.root)
        let review = try library.reviewRetirement(using: keys)
        try withExtendedLifetime(review) {
            #expect(throws: StorageFailure.conflict) { try other.reviewRetirement(using: keys) }
            #expect(throws: CancellationError.self) {
                try library.retire(review, using: keys) { if $0 == .prepared { throw CancellationError() } }
            }
            let fresh = try other.reviewRetirement(using: keys)
            try other.keepPrivate(fresh, using: keys)
            #expect(throws: StorageFailure.conflict) { try library.retire(review, using: keys) }
        }
    }
}

extension ImportedRetirementTests {
    @Test(.libraryFixture)
    func cancellationAfterPreparationCannotCommitRemoval() async throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        _ = try library.create()
        try await Task {
            let items = FixtureItems()
            let keys = try items.adapter()
            _ = try library.setUpPrivate(using: keys)
            let review = try library.reviewRetirement(using: keys)
            #expect(throws: CancellationError.self) {
                try library.retire(review, using: keys) { step in
                    if step == .prepared { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
            #expect(Task.isCancelled)
            #expect(try keys.control()?.phase == .active)
            #expect(items.deletions.isEmpty)
        }.value
    }
}
