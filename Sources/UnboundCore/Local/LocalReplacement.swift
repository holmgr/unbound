import Foundation

/// An offer proves which bytes were inspected. It cannot provide access to the file by itself.
public struct LocalReplacement: Identifiable, Sendable {
    public let id = UUID()
    let context: RevisionContext
    let digest: Data
    let opening: UUID
}

struct LocalChange: Sendable {
    let offer: LocalReplacement
    let previous: ReadingRecord
}

extension WindowSession {
    public func replacement(using files: LocalFiles) async throws -> LocalReplacement? {
        let grant = try permit()
        let current = try localOpening()
        let reading = try perform(.inspect)
        let context = RevisionContext(
            permit: grant, window: id, document: reading.document, displayed: reading.revision)
        let candidate = try await files.read(current.file.url, permit: grant)
        try require(context)
        guard try localOpening().id == current.id else { throw ReadingError.stale }
        guard candidate.source.digest != current.file.digest else { return nil }
        _ = try await SourcePDF.validate(data: candidate.bytes, permit: grant)
        try Task.checkCancellation()
        try require(context)
        guard try localOpening().id == current.id else { throw ReadingError.stale }
        return LocalReplacement(context: context, digest: candidate.source.digest, opening: current.id)
    }

    @discardableResult
    public func acceptReplacement(
        _ offer: LocalReplacement, using files: LocalFiles, resolution: RevisionResolution = .automatic
    ) async throws -> RevisionResult {
        try require(offer.context)
        let current = try localOpening()
        guard current.id == offer.opening else { throw ReadingError.stale }
        let previous = try captureProgress(.restoreWindow).record
        let ticket = try beginOpen()
        let snapshot = try await duringOpen(ticket) {
            try await files.read(current.file.url, permit: offer.context.permit)
        }
        try requirePending(ticket)
        try require(offer.context)
        guard snapshot.source.digest == offer.digest else { throw ReadingError.stale }
        let mapped = try await duringOpen(ticket) {
            try await self.mapRevision(
                previous, in: snapshot.bytes, context: offer.context, resolution: resolution, prior: nil)
        }
        try requirePending(ticket)
        try require(offer.context)
        switch mapped {
        case .needsChoice(let result): return .needsChoice(result)
        case .position(let position):
            var request = OpenPDF(
                data: snapshot.bytes, document: offer.context.document, revision: offer.id,
                position: position, mode: previous.mode)
            request.style = previous.style
            request.local = snapshot.source
            request.localChange = LocalChange(offer: offer, previous: previous)
            let reading = try await open(request, ticket: ticket)
            return .displayed(reading.revision)
        }
    }
}
