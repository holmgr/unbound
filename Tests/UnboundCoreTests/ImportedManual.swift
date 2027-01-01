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

        struct Confirmation {
            fileprivate let operation: UUID
            fileprivate let generation: UUID
            fileprivate let permit: SessionPermit
        }

        mutating func trash(_ document: ImportedManual, permit: SessionPermit) throws {
            try authorize(permit)
            let operation = document.request.operation
            guard results[operation]?.id == document.id, deleted[operation] == nil else {
                throw ReadingError.stale
            }
            deleted[operation] = UUID()
        }

        func reviewRemoval(_ document: ImportedManual, permit: SessionPermit) throws -> Confirmation {
            try authorize(permit)
            let operation = document.request.operation
            guard results[operation]?.id == document.id, let generation = deleted[operation] else {
                throw ReadingError.stale
            }
            return Confirmation(operation: operation, generation: generation, permit: permit)
        }

        mutating func restore(_ document: ImportedManual, permit: SessionPermit) throws {
            try authorize(permit)
            let operation = document.request.operation
            guard results[operation]?.id == document.id, deleted.removeValue(forKey: operation) != nil
            else { throw ReadingError.stale }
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
}
