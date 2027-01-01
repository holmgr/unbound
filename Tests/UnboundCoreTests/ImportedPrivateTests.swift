import Foundation
import Testing

@testable import UnboundCore

struct ImportedPrivateTests {
    @Test(.libraryFixture, arguments: ImportedLibrary.EnrollmentStep.allCases)
    func interruptedEnrollmentKeepsOneIdentity(step: ImportedLibrary.EnrollmentStep) throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        let ordinary = try library.create()
        let items = FixtureItems()
        let credentials = try items.adapter()
        #expect(throws: StorageFailure.notFound) { try library.openPrivate(using: credentials) }
        #expect(items.adds == 0)
        #expect(throws: CancellationError.self) {
            try library.setUpPrivate(using: credentials) { at in
                if at == step { throw CancellationError() }
            }
        }
        let interrupted = try #require(try credentials.control())
        let enrolled = try library.setUpPrivate(using: items.adapter())
        #expect(enrolled == interrupted.id)
        #expect(enrolled != ordinary)
        for _ in 0..<2 {
            let reopened = ImportedLibrary(support: space.root)
            #expect(try reopened.openPrivate(using: items.adapter()) == enrolled)
            #expect(try reopened.open() == ordinary)
        }
        #expect(items.adds == 2)
        #expect(items.deletions.isEmpty)
    }

    @Test(.libraryFixture)
    func activeProofRejectsMissingWrongAndSubstitutedKeys() throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        let ordinary = try library.create()
        let items = FixtureItems()
        let credentials = try items.adapter()
        let id = try library.setUpPrivate(using: credentials)
        let path = space.root.appending(path: "UnboundLibrary.noindex/Protected.noindex/catalog.sqlite")
        let bytes = try Data(contentsOf: path)
        #expect(bytes.range(of: Data(id.uuidString.utf8)) == nil)
        #expect(bytes.range(of: Data(ordinary.uuidString.utf8)) == nil)
        let name = "protected-key-v1." + id.uuidString
        let missing = items.values.removeValue(forKey: name)
        let key = try #require(missing)
        #expect(throws: StorageFailure.notFound) { try library.setUpPrivate(using: credentials) }
        items.values[name] = Data(repeating: 47, count: 32)
        #expect(throws: StorageFailure.corrupt) { try library.openPrivate(using: credentials) }
        items.values[name] = key
        #expect(try library.openPrivate(using: credentials) == id)
        #expect(try Data(contentsOf: path) == bytes)
        try FileManager.default.removeItem(at: path)
        #expect(throws: StorageFailure.corrupt) { try library.setUpPrivate(using: credentials) }
        #expect(!FileManager.default.fileExists(atPath: path.path))
        #expect(items.adds == 2)
        #expect(items.deletions.isEmpty)
    }

    @Test(.libraryFixture)
    func onlyAnEmptyProfileCanStartPrivateSetup() throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        _ = try library.create()
        let items = FixtureItems()
        let root = space.root.appending(component: "UnboundLibrary.noindex")
        for name in ["RemovingProtected.noindex", "Protected.noindex", "move.pending"] {
            let unexpected = root.appending(component: name)
            try Data([1]).write(to: unexpected)
            #expect(throws: StorageFailure.conflict) { try library.setUpPrivate(using: items.adapter()) }
            #expect(try Data(contentsOf: unexpected) == Data([1]))
            try FileManager.default.removeItem(at: unexpected)
        }
        #expect(items.values.isEmpty)
    }
}

extension ImportedPrivateTests {
    @Test(.libraryFixture)
    func disappearingCatalogCannotActivateEnrollment() throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        _ = try library.create()
        let keys = try FixtureItems().adapter()
        let path = space.root.appending(path: "UnboundLibrary.noindex/Protected.noindex/catalog.sqlite")
        #expect(throws: StorageFailure.corrupt) {
            try library.setUpPrivate(using: keys) { step in
                if step == .catalog { try FileManager.default.removeItem(at: path) }
            }
        }
        #expect(try keys.control()?.phase == .enrolling)
    }
}

extension ImportedPrivateTests {
    @Test(.libraryFixture, arguments: [false, true])
    func refuseReplacedReceiptAtActivation(file: Bool) throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        _ = try library.create()
        let keys = try FixtureItems().adapter()
        #expect(throws: StorageFailure.conflict) {
            try library.setUpPrivate(using: keys) { step in
                guard step == .catalog, let state = try keys.control() else { return }
                let folder = space.root.appending(path: "UnboundLibrary.noindex/Protected.noindex")
                let receipt = folder.appending(component: "setup." + state.id.uuidString)
                if file { try FileManager.default.removeItem(at: receipt) }
                try Data().write(to: file ? receipt : receipt.appending(component: "unexpected"))
            }
        }
        #expect(try keys.control()?.phase == .enrolling)
    }
}
