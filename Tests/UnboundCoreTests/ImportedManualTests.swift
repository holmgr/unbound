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

    @Test @MainActor
    func directPrivateIntakeIsUnavailable() async throws {
        let session = WindowSession(scope: .protected, authenticator: StorageOwner())
        try await session.unlock()
        let grant = try session.permit()
        var gated = try ImportedManual.Collection(.protected, permit: grant)
        for intake in [ImportedManual.Intake.file, .download] {
            #expect(throws: ReadingError.restricted) {
                try gated.importPDF(.init(intake), permit: grant) { _ in
                    Issue.record("Direct Private intake")
                }
            }
        }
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
        let move = try library.reviewMove(copy, to: gated, from: ordinary, into: grant)
        var writes = 0
        #expect(throws: ReadingError.stale) {
            try library.move(move, to: &gated, from: ordinary, into: grant) { frame in
                writes += 1
                let concealed = !probe.detects(frame) && frame.count > bytes.count + 4
                #expect(concealed)
                first.lock()
            }
        }
        #expect(writes == 1)
        try await first.unlock()
        let fresh = try first.permit()
        #expect(throws: ReadingError.stale) {
            try library.move(move, to: &gated, from: ordinary, into: fresh)
        }
        let latest = try library.active(copy, permit: ordinary)
        let reviewed = try library.reviewMove(latest, to: gated, from: ordinary, into: fresh)
        var retried = false
        let saved = try library.move(reviewed, to: &gated, from: ordinary, into: fresh) { _ in
            retried = true
        }
        #expect(throws: ReadingError.stale) { try library.importPDF(request, permit: ordinary) }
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
        let permit = SessionPermit()
        var ordinary = try ImportedManual.Collection(.ordinary, permit: permit)
        let copy = try ordinary.importPDF(request, permit: permit)
        let review = try ordinary.reviewMove(copy, to: library, from: permit, into: first.permit())
        let book = try ordinary.move(review, to: &library, from: permit, into: first.permit())
        let unrelated = WindowSession(scope: .protected, authenticator: StorageOwner())
        try await unrelated.unlock()
        #expect(throws: StorageFailure.corrupt) {
            try library.reviewMove(book, to: ordinary, from: unrelated.permit(), into: permit)
        }
        try library.trash(book, permit: first.permit())
        let old = try library.reviewRemoval(book, permit: first.permit())
        try library.restore(book, permit: second.permit())
        let restored = try library.active(book, permit: second.permit())
        #expect(restored.id == book.id)
        #expect(throws: ReadingError.stale) { try library.trash(book, permit: first.permit()) }
        try library.trash(restored, permit: first.permit())
        #expect(throws: ReadingError.stale) { try library.restore(book, permit: first.permit()) }
        #expect(throws: ReadingError.stale) { try library.reviewRemoval(book, permit: first.permit()) }
        let current = try library.reviewRemoval(restored, permit: first.permit())
        #expect(throws: ReadingError.stale) { try library.remove(old, permit: first.permit()) }
        #expect(throws: ReadingError.stale) { try library.remove(current, permit: second.permit()) }
        first.lock()
        try await first.unlock()
        #expect(throws: ReadingError.stale) { try library.remove(current, permit: first.permit()) }
        let reviewed = try library.reviewRemoval(restored, permit: second.permit())
        try library.remove(reviewed, permit: second.permit())
        #expect(throws: ReadingError.stale) { try library.active(book, permit: second.permit()) }
        #expect(throws: ReadingError.stale) { try library.restore(restored, permit: second.permit()) }
        let independent = try ordinary.importPDF(.init(.file), permit: permit)
        #expect(independent.id != book.id)
    }
}

extension ImportedManualTests {
    @Test @MainActor
    func interruptionsPreserveTheSourceAndOnlyReviewedMovesPublish() async throws {
        let session = WindowSession(scope: .protected, authenticator: StorageOwner())
        try await session.unlock()
        let grant = try session.permit()
        let permit = SessionPermit()
        var library = try ImportedManual.Collection(.ordinary, permit: permit)
        var gated = try ImportedManual.Collection(.protected, permit: grant)
        let copy = try library.importPDF(.init(.download), permit: permit)
        let obsolete = try library.reviewMove(copy, to: gated, from: permit, into: grant)
        let book = try library.deferChapter(copy, permit: permit)
        #expect(throws: ReadingError.stale) {
            try library.move(obsolete, to: &gated, from: permit, into: grant)
        }
        let review = try library.reviewMove(book, to: gated, from: permit, into: grant)
        #expect(throws: CancellationError.self) {
            try library.move(
                review, to: &gated, from: permit, into: grant,
                beforeCutover: { throw CancellationError() })
        }
        #expect(try library.active(book, permit: permit).id == book.id)
        #expect(throws: ReadingError.stale) {
            try library.move(review, to: &gated, from: permit, into: grant)
        }
        let latest = try library.active(book, permit: permit)
        let retry = try library.reviewMove(latest, to: gated, from: permit, into: grant)
        let saved = try library.move(retry, to: &gated, from: permit, into: grant)
        #expect(throws: ReadingError.stale) {
            try library.move(retry, to: &gated, from: permit, into: grant)
        }
        #expect(saved.original.receipt.id != book.original.receipt.id)
        #expect(saved.pending?.receipt.id != book.pending?.receipt.id)
        let release = try gated.reviewMove(saved, to: library, from: grant, into: permit)
        var other = try ImportedManual.Collection(.ordinary, permit: permit)
        #expect(throws: ReadingError.stale) {
            try gated.move(release, to: &other, from: grant, into: permit) { _ in
                Issue.record("Wrong destination received plaintext")
            }
        }
        #expect(throws: CancellationError.self) {
            try gated.move(
                release, to: &library, from: grant, into: permit,
                beforeCutover: { throw CancellationError() })
        }
        #expect(throws: ReadingError.stale) {
            try gated.move(release, to: &library, from: grant, into: permit) { _ in
                Issue.record("Cancelled consent released plaintext")
            }
        }
        let retained = try gated.active(saved, permit: grant)
        let next = try gated.reviewMove(retained, to: library, from: grant, into: permit)
        #expect(throws: ReadingError.stale) {
            try gated.move(
                next, to: &library, from: grant, into: permit, beforeCutover: { session.lock() })
        }
        try await session.unlock()
        let fresh = try session.permit()
        #expect(throws: ReadingError.stale) {
            try gated.move(next, to: &library, from: fresh, into: permit) { _ in
                Issue.record("Stale consent released plaintext")
            }
        }
        let recovered = try gated.active(saved, permit: fresh)
        let confirmed = try gated.reviewMove(recovered, to: library, from: fresh, into: permit)
        let returned = try gated.move(confirmed, to: &library, from: fresh, into: permit)
        #expect(throws: ReadingError.stale) { try gated.active(saved, permit: fresh) }
        #expect(returned.id != saved.id && returned.id != book.id)
        #expect(returned.original.receipt.id != saved.original.receipt.id)
        #expect(returned.pending?.receipt.id != saved.pending?.receipt.id)
        #expect(returned.position == ImportedManual.passageA)
        #expect(returned.request.intake.source == book.request.intake.source)
        #expect(try returned.original.bytes(permit) == ReferenceManual.pdf(.original))
        #expect(try returned.pending?.bytes(permit) == ReferenceManual.pdf(.inserted))
    }
}

extension ImportedManualTests {
    @Test @MainActor
    func preparedReadingRequiresContinuousOwnership() async throws {
        let session = WindowSession(scope: .protected, authenticator: StorageOwner())
        defer { session.close() }
        try await session.unlock()
        let grant = try session.permit()
        let permit = SessionPermit()
        var library = try ImportedManual.Collection(.ordinary, permit: permit)
        var gated = try ImportedManual.Collection(.protected, permit: grant)
        let book = try library.importPDF(.init(.file), permit: permit)
        let prepared = try library.prepare(book, permit: permit)
        let updated = try library.deferChapter(book, permit: permit)
        try library.validate(prepared, permit: permit)
        try library.trash(updated, permit: permit)
        #expect(throws: ReadingError.stale) { try library.validate(prepared, permit: permit) }
        try library.restore(updated, permit: permit)
        #expect(throws: ReadingError.stale) { try library.validate(prepared, permit: permit) }
        #expect(throws: ReadingError.stale) { try library.prepare(updated, permit: permit) }
        let restored = try library.active(updated, permit: permit)
        let peer = try library.prepare(restored, permit: permit)
        let replacement = try ImportedManual.Collection(.ordinary, permit: permit)
        #expect(throws: ReadingError.stale) { try replacement.validate(peer, permit: permit) }
        let move = try library.reviewMove(restored, to: gated, from: permit, into: grant)
        let moved = try library.move(move, to: &gated, from: permit, into: grant)
        #expect(throws: ReadingError.stale) { try library.validate(peer, permit: permit) }
        let privateReading = try gated.prepare(moved, permit: grant)
        try gated.validate(privateReading, permit: grant)
        session.lock()
        try await session.unlock()
        let fresh = try session.permit()
        #expect(throws: ReadingError.stale) { try gated.validate(privateReading, permit: fresh) }
        #expect(throws: ReadingError.stale) { try gated.validate(privateReading, permit: grant) }
    }
}
