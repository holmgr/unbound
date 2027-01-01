import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

struct ImportedManualTests {
    @Test func retryReconcilesOnlyTheSameImport() throws {
        let permit = SessionPermit()
        var library = try ImportedManual.Collection(.ordinary, permit: permit)
        let request = ImportedManual.Request(.file)
        #expect(throws: StorageFailure.outOfSpace) {
            try library.importPDF(request, permit: permit) { _ in throw StorageFailure.outOfSpace }
        }
        let file = try library.importPDF(request, permit: permit)
        // Simulate losing the acknowledgement, then retry from the committed state.
        var reopened = library
        let retry = try reopened.importPDF(request, permit: permit) { _ in Issue.record("Rewrote a copy") }
        #expect(retry.id == file.id)
        #expect(retry.original.receipt == file.original.receipt)
        #expect(throws: StorageFailure.conflict) {
            try reopened.importPDF(
                .init(.file, edition: .inserted, operation: request.operation), permit: permit)
        }
        let download = try reopened.importPDF(.init(.download), permit: permit)
        #expect(download.id != file.id)
        #expect(download.original.receipt.id != file.original.receipt.id)
        #expect(file.request.intake.source == nil)
        #expect(download.request.intake.source != nil)
        let bytes = ReferenceManual.pdf(.original)
        #expect(try file.original.bytes(permit) == bytes)
        #expect(try download.original.bytes(permit) == bytes)
    }

    @Test(arguments: [ImportedManual.Intake.file, .download]) @MainActor
    func protectBeforeFirstWriteAndRejectLateWork(_ intake: ImportedManual.Intake) async throws {
        let owner = StorageOwner()
        let first = WindowSession(scope: .protected, authenticator: owner)
        let peer = WindowSession(scope: .protected, authenticator: owner)
        try await first.unlock()
        try await peer.unlock()
        let grant = try first.permit()
        let ordinary = SessionPermit()
        var library = try ImportedManual.Collection(.ordinary, permit: ordinary)
        var gated = try ImportedManual.Collection(.protected, permit: grant)
        let token = UUID()
        let probe = MarkerCheck(token)
        let request = ImportedManual.Request(intake, sentinel: token)
        let copy = try library.importPDF(request, permit: ordinary)
        #expect(throws: ReadingError.restricted) {
            try gated.importPDF(request, permit: ordinary) { _ in Issue.record("Unauthorized write") }
        }
        let bytes = ReferenceManual.pdf(.original, sentinel: token)
        let detectable = probe.detects(bytes)
        try #require(detectable)
        var writes = 0
        #expect(throws: ReadingError.stale) {
            try gated.importPDF(request, permit: grant) { frame in
                writes += 1
                let concealed = !probe.detects(frame) && frame.count > bytes.count + 4
                #expect(concealed)
                first.lock()
            }
        }
        #expect(writes == 1)
        try await first.unlock()
        #expect(throws: ReadingError.stale) { try gated.importPDF(request, permit: grant) }
        var retried = false
        let saved = try gated.importPDF(request, permit: first.permit()) { _ in retried = true }
        #expect(retried && saved.id != copy.id)
        first.lock()
        let intact = try saved.original.bytes(peer.permit()) == bytes
        #expect(intact)
        #expect(throws: ReadingError.restricted) { try saved.original.bytes(ordinary) }
        #expect(throws: ReadingError.restricted) { try library.importPDF(request, permit: peer.permit()) }
    }
}

extension ImportedManualTests {
    @Test @MainActor
    func restoreAndDeleteAgainInvalidatesRemovalAndLateRetries() async throws {
        let owner = StorageOwner()
        let first = WindowSession(scope: .protected, authenticator: owner)
        let second = WindowSession(scope: .protected, authenticator: owner)
        try await first.unlock()
        try await second.unlock()
        var library = try ImportedManual.Collection(.protected, permit: first.permit())
        let request = ImportedManual.Request(.file)
        let book = try library.importPDF(request, permit: first.permit())
        let unrelated = WindowSession(scope: .protected, authenticator: StorageOwner())
        try await unrelated.unlock()
        #expect(throws: StorageFailure.corrupt) {
            try library.importPDF(.init(.download), permit: unrelated.permit()) { _ in
                Issue.record("Write under unrelated key")
            }
        }
        try library.trash(book, permit: first.permit())
        let old = try library.reviewRemoval(book, permit: first.permit())
        try library.restore(book, permit: second.permit())
        let restored = try library.importPDF(request, permit: second.permit())
        #expect(restored.id == book.id)
        try library.trash(restored, permit: first.permit())
        let current = try library.reviewRemoval(restored, permit: first.permit())
        #expect(throws: ReadingError.stale) { try library.remove(old, permit: first.permit()) }
        #expect(throws: ReadingError.stale) { try library.remove(current, permit: second.permit()) }
        first.lock()
        try await first.unlock()
        #expect(throws: ReadingError.stale) { try library.remove(current, permit: first.permit()) }
        let reviewed = try library.reviewRemoval(book, permit: second.permit())
        try library.remove(reviewed, permit: second.permit())
        #expect(throws: ReadingError.stale) { try library.importPDF(request, permit: second.permit()) }
        #expect(throws: ReadingError.stale) { try library.restore(book, permit: second.permit()) }
        let independent = try library.importPDF(.init(.file), permit: second.permit())
        #expect(independent.id != book.id)
    }
}
