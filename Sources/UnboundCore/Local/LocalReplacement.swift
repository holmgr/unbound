import Foundation

/// An offer proves which bytes were inspected. It cannot provide access to the file by itself.
public struct LocalReplacement: Identifiable, Sendable {
    public let id: UUID
    let context: RevisionContext
    let digest: Data
    enum Basis: Sendable {
        case displayed(UUID)
        case saved(ticket: OpenTicket, restoring: Bool, order: InputOrder)
    }
    let basis: Basis
    public var document: UUID { context.document }
    // A temporary opening has no saved location. A remembered one uses the
    // same withdrawal at commit as the Library row that supplied its grant.
    let lifetime: ListingLifetime?
    package var isCurrent: Bool { lifetime?.isCurrent != false }

    package var savedLocation: (restoring: Bool, generation: UUID)? {
        guard case .saved(_, let restoring, _) = basis, let access else { return nil }
        return (restoring, access.generation)
    }

    package func matches(_ other: Self) -> Bool {
        guard case .displayed(let opening) = basis, case .displayed(opening) = other.basis else {
            return false
        }
        return isCurrent && other.isCurrent && digest == other.digest
            && access?.generation == other.access?.generation
    }

    let access: LocalAccess?
}

struct LocalChange: Sendable {
    let offer: LocalReplacement
    let previous: ReadingRecord
    let cancellation = ActivationCancellation()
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
        if let library = current.library {
            let offer = try await library.proposeReplacement(
                context: context, prior: current.file,
                digest: candidate.source.digest, opening: current.id)
            try require(context)
            try requireOpening(current.id)
            guard offer.isCurrent else { throw ReadingError.stale }
            return offer
        }
        return LocalReplacement(
            id: UUID(), context: context, digest: candidate.source.digest, basis: .displayed(current.id),
            lifetime: nil, access: nil)
    }

    @discardableResult
    public func acceptReplacement(
        _ offer: LocalReplacement, using files: LocalFiles, resolution: RevisionResolution = .automatic
    ) async throws -> RevisionResult {
        try require(offer.context)
        let current = try localOpening()
        guard offer.isCurrent, case .displayed(current.id) = offer.basis,
            current.library === offer.access?.store
        else {
            throw ReadingError.stale
        }
        let previous = try captureProgress(.restoreWindow).record
        let ticket = try beginOpen()
        let snapshot = try await duringOpen(ticket) {
            try await files.read(current.file.url, permit: offer.context.permit)
        }
        try requirePending(ticket)
        try require(offer.context)
        guard snapshot.source.digest == offer.digest else { throw ReadingError.stale }
        let mapped = try await duringOpen(ticket) {
            let result = try await self.mapRevision(
                previous, in: snapshot.bytes, context: offer.context, resolution: resolution, prior: nil)
            // A question skips the accepting transaction. A peer can move
            // the file during mapping without changing this window's passage.
            if case .needsChoice = result, let access = offer.access {
                let latest = try await access.store.localFile(offer.document, permit: offer.context.permit)
                guard latest.access == access.generation else { throw ReadingError.stale }
            }
            return result
        }
        switch mapped {
        case .needsChoice(let result):
            guard offer.isCurrent else { throw ReadingError.stale }
            return try reviewQuestion(result, during: ticket, for: offer.context)
        case .position(let position):
            try requirePending(ticket)
            try require(offer.context)
            try Task.checkCancellation()
            var request = OpenPDF(
                data: snapshot.bytes, document: offer.context.document, revision: offer.id,
                position: position, mode: previous.mode)
            request.style = previous.style
            request.local = snapshot.source
            request.localChange = LocalChange(offer: offer, previous: previous)
            if var access = offer.access {
                access.renewedBookmark = try await duringOpen(ticket) {
                    try await files.makeBookmark(for: snapshot.source, permit: offer.context.permit)
                }
                request.remembered = access
            }
            let reading = try await open(request, ticket: ticket)
            return .displayed(reading.revision)
        }
    }
}
