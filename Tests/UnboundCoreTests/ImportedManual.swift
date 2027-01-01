import Foundation
import UnboundFixtures

@testable import UnboundCore

/// In-memory examples for #78 and #79. No catalog format or filesystem adapter.
struct ImportedManual {
    enum Intake: Equatable {
        case file
        case download

        var source: String? {
            self == .download ? "https://publisher.invalid/manual.pdf" : nil
        }
    }

    struct Request: Equatable {
        let operation: UUID
        let intake: Intake
        let edition: ReferenceManual
        let sentinel: UUID?

        init(
            _ intake: Intake, edition: ReferenceManual = .original, operation: UUID = UUID(),
            sentinel: UUID? = nil
        ) {
            self.operation = operation
            self.intake = intake
            self.edition = edition
            self.sentinel = sentinel
        }
    }

    struct Revision {
        let receipt: BodyReceipt
        private let frames: Data

        init(
            _ bytes: Data, scope: Protection, permit: SessionPermit,
            observe: (Data) throws -> Void = { _ in }
        ) throws {
            var stream = BodyStream(scope: scope, limit: bytes.count)
            var output = Data()
            func emit(_ frame: Data) throws {
                try observe(frame)
                output.append(frame)
            }
            try stream.append(bytes, permit: permit, emit: emit)
            receipt = try stream.finish(permit: permit, emit: emit)
            frames = output
        }

        func bytes(_ permit: SessionPermit) throws -> Data {
            var remaining = frames[...]
            return try receipt.open(permit: permit) { count in
                let part = remaining.prefix(count)
                remaining = remaining.dropFirst(part.count)
                return Data(part)
            }
        }
    }

    struct Collection {
        let scope: Protection
        private let instance = UUID()
        private var deleted: [UUID: UUID] = [:]
        private var retired: Set<UUID> = []
        private var results: [UUID: ImportedManual] = [:]

        private let proof: Data

        init(_ scope: Protection, permit: SessionPermit) throws {
            self.scope = scope
            proof = try permit.encode(Data(UUID().uuidString.utf8), for: .library, in: scope)
        }

        private func authorize(_ permit: SessionPermit) throws {
            _ = try permit.decode(proof, for: .library, in: scope)
        }

        mutating func importPDF(
            _ request: Request, permit: SessionPermit, observe: (Data) throws -> Void = { _ in }
        ) throws -> ImportedManual {
            try authorize(permit)
            guard scope == .ordinary else { throw ReadingError.restricted }
            guard !retired.contains(request.operation), deleted[request.operation] == nil else {
                throw ReadingError.stale
            }
            if let existing = results[request.operation] {
                guard existing.request == request else { throw StorageFailure.conflict }
                _ = try existing.original.bytes(permit)
                return existing
            }
            let bytes = ReferenceManual.pdf(request.edition, sentinel: request.sentinel)
            let revision = try Revision(bytes, scope: scope, permit: permit, observe: observe)
            guard try revision.bytes(permit) == bytes else { throw StorageFailure.corrupt }
            let document = ImportedManual(request: request, original: revision)
            try authorize(permit)
            results[request.operation] = document
            return document
        }

        func active(_ book: ImportedManual, permit: SessionPermit) throws -> ImportedManual {
            try authorize(permit)
            let operation = book.request.operation
            guard let current = results[operation], current.id == book.id, deleted[operation] == nil
            else { throw ReadingError.stale }
            return current
        }

        mutating func deferChapter(_ book: ImportedManual, permit: SessionPermit) throws -> ImportedManual {
            var current = try active(book, permit: permit)
            current.position = ImportedManual.passageA
            current.pending = try Revision(
                ReferenceManual.pdf(.inserted), scope: scope, permit: permit)
            current.generation = UUID()
            results[book.request.operation] = current
            return current
        }

        /// Hold the immutable revision during preparation. Recheck before display or save.
        struct Reading {
            fileprivate let instance: UUID
            fileprivate let book: ImportedManual
            fileprivate let permit: SessionPermit
        }

        func prepare(_ book: ImportedManual, permit: SessionPermit) throws -> Reading {
            let current = try active(book, permit: permit)
            guard current.ownership == book.ownership else { throw ReadingError.stale }
            _ = try current.original.bytes(permit)
            return Reading(instance: instance, book: current, permit: permit)
        }

        func validate(_ reading: Reading, permit: SessionPermit) throws {
            guard reading.instance == instance, reading.permit === permit else { throw ReadingError.stale }
            let current = try active(reading.book, permit: permit)
            guard current.ownership == reading.book.ownership,
                current.original.receipt.id == reading.book.original.receipt.id
            else {
                throw ReadingError.stale
            }
        }

        struct Move {
            fileprivate let operation: UUID
            fileprivate let generation: UUID
            fileprivate let source: UUID
            fileprivate let target: UUID
            fileprivate let from: SessionPermit
            fileprivate let to: SessionPermit
        }

        func reviewMove(
            _ book: ImportedManual, to target: Collection, from: SessionPermit, into: SessionPermit
        ) throws -> Move {
            guard scope != target.scope else { throw ReadingError.restricted }
            try target.authorize(into)
            let current = try active(book, permit: from)
            guard current.generation == book.generation else { throw ReadingError.stale }
            return Move(
                operation: current.request.operation, generation: current.generation,
                source: instance, target: target.instance, from: from, to: into)
        }

        mutating func move(
            _ review: Move, to target: inout Collection, from: SessionPermit, into: SessionPermit,
            observe: (Data) throws -> Void = { _ in }, beforeCutover: () throws -> Void = {}
        ) throws -> ImportedManual {
            guard review.from === from, review.to === into, review.source == instance,
                review.target == target.instance
            else { throw ReadingError.stale }
            try target.authorize(into)
            try authorize(from)
            guard let current = results[review.operation], deleted[review.operation] == nil,
                current.generation == review.generation
            else { throw ReadingError.stale }

            // Starting the attempt consumes consent even if staging or cutover fails.
            results[review.operation]?.generation = UUID()
            func transfer(_ revision: Revision) throws -> Revision {
                let bytes = try revision.bytes(from)
                let staged = try Revision(bytes, scope: target.scope, permit: into) { frame in
                    try from.check()
                    try into.check()
                    try observe(frame)
                }
                guard try staged.bytes(into) == bytes else { throw StorageFailure.corrupt }
                return staged
            }

            let request = current.request
            var moved = try ImportedManual(
                request: Request(request.intake, edition: request.edition, sentinel: request.sentinel),
                original: transfer(current.original))
            moved.position = current.position
            moved.pending = try current.pending.map(transfer)
            try beforeCutover()
            try authorize(from)
            try target.authorize(into)
            // Model a single logical cutover. No disk transaction or crash durability is implied.
            retired.insert(request.operation)
            results[request.operation] = nil
            target.results[moved.request.operation] = moved
            return moved
        }

        struct Confirmation {
            fileprivate let operation: UUID
            fileprivate let generation: UUID
            fileprivate let permit: SessionPermit
        }

        mutating func trash(_ document: ImportedManual, permit: SessionPermit) throws {
            try authorize(permit)
            let operation = document.request.operation
            guard results[operation]?.id == document.id,
                results[operation]?.generation == document.generation,
                deleted[operation] == nil
            else {
                throw ReadingError.stale
            }
            deleted[operation] = UUID()
        }

        func reviewRemoval(_ document: ImportedManual, permit: SessionPermit) throws -> Confirmation {
            try authorize(permit)
            let operation = document.request.operation
            guard results[operation]?.id == document.id,
                results[operation]?.generation == document.generation,
                let generation = deleted[operation]
            else {
                throw ReadingError.stale
            }
            return Confirmation(operation: operation, generation: generation, permit: permit)
        }

        mutating func restore(_ document: ImportedManual, permit: SessionPermit) throws {
            try authorize(permit)
            let operation = document.request.operation
            guard results[operation]?.id == document.id,
                results[operation]?.generation == document.generation,
                deleted.removeValue(forKey: operation) != nil
            else { throw ReadingError.stale }
            results[operation]?.generation = UUID()
            results[operation]?.ownership = UUID()
        }

        mutating func remove(_ question: Confirmation, permit: SessionPermit) throws {
            try authorize(permit)
            guard question.permit === permit, deleted[question.operation] == question.generation
            else { throw ReadingError.stale }
            retired.insert(question.operation)
            results[question.operation] = nil
            deleted[question.operation] = nil
        }
    }

    let id = UUID()
    let request: Request
    let original: Revision
    private(set) var generation = UUID()
    private var ownership = UUID()
    private(set) var position: SourcePosition?
    private(set) var pending: Revision?
}
