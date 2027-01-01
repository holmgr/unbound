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
        private var results: [UUID: ImportedManual] = [:]

        init(_ scope: Protection) {
            self.scope = scope
        }

        mutating func importPDF(
            _ request: Request, permit: SessionPermit, observe: (Data) throws -> Void = { _ in }
        ) throws -> ImportedManual {
            try permit.require(scope)
            if let existing = results[request.operation] {
                guard existing.request == request else { throw StorageFailure.conflict }
                _ = try existing.original.bytes(permit)
                return existing
            }
            let bytes = ReferenceManual.pdf(request.edition, sentinel: request.sentinel)
            let revision = try Revision(bytes, scope: scope, permit: permit, observe: observe)
            guard try revision.bytes(permit) == bytes else { throw StorageFailure.corrupt }
            let document = ImportedManual(request: request, original: revision)
            try permit.require(scope)
            results[request.operation] = document
            return document
        }
    }

    let id = UUID()
    let request: Request
    let original: Revision
}
