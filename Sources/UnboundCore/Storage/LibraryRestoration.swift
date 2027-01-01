import Foundation

/// Supplied by an authorized lookup in one collection. The store resolves the
/// window's exact owned revision and verifies its bytes before returning.
struct LibraryRestoration: Sendable {
    let context: RevisionContext
    // Keep the saved position's own keys independent of the resolved PDF.
    let position: (scope: Protection, window: UUID, document: UUID, record: ReadingRecord)
    let bytes: Data
}

extension WindowSession {
    /// Only this opaque value belongs in scene storage. Old scenes used bare UUIDs.
    var libraryWindowHandle: String { "library-v1/\(id.uuidString)" }

    static func libraryWindowID(from handle: String) -> UUID? {
        let prefix = "library-v1/"
        guard handle.hasPrefix(prefix),
            let id = UUID(uuidString: String(handle.dropFirst(prefix.count))),
            handle == prefix + id.uuidString
        else { return nil }
        return id
    }

    /// Restoration only fills an empty window. A newer open or lock wins.
    func restoreLibraryWindow(
        _ handle: String, load: (UUID, SessionPermit) async throws -> LibraryRestoration
    ) async throws -> ReadingSnapshot {
        guard Self.libraryWindowID(from: handle) == id, installedOpening == nil else {
            throw ReadingError.stale
        }
        try Task.checkCancellation()
        let grant = try permit()
        let ticket = try beginOpen()
        do {
            let saved = try await load(id, grant)
            try validate(grant)
            try Task.checkCancellation()
            try requirePending(ticket)
            let context = saved.context
            let position = saved.position
            guard position.scope == scope, position.window == id, position.document == context.document,
                context.window == id, context.permit === grant,
                context.displayed == position.record.revision
            else { throw ReadingError.stale }
            guard position.record.style.isValid else { throw StorageFailure.corrupt }
            var request = OpenPDF(
                data: saved.bytes, document: context.document, revision: context.displayed,
                position: position.record.passage.position, mode: position.record.mode)
            request.style = position.record.style
            return try await open(request, ticket: ticket)
        } catch {
            if (try? requirePending(ticket)) != nil { cancelOpen() }
            throw error
        }
    }
}
