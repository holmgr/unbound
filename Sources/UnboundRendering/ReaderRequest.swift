import Foundation
import UnboundCore

/// The request owns its source and calls the same session commands as the
/// driver. Only the window decides when to publish a page or offer a retry.
enum ReaderRequest {
    case file(URL)
    case replacement(LocalReplacement, RevisionResolution)
    case linked(UUID, restoring: Bool)
    case remembered(UUID, restoring: Bool, relink: URL? = nil)

    enum Outcome {
        case displayed(FileRetention)
        case choose(PassageMatch)
    }

    @MainActor func load(
        in session: WindowSession, files: LocalFiles, store: LibraryStore?, tracking: Bool
    ) async throws -> Outcome {
        switch self {
        case .replacement(let offer, let resolution):
            switch try await session.acceptReplacement(offer, using: files, resolution: resolution) {
            case .needsChoice(let match): return .choose(match)
            case .displayed: return .displayed(tracking ? .remembered : .temporary)
            }
        case .file(let url):
            let selection = try await session.openSelection(url, using: files, matching: store)
            return .displayed(selection.retention)
        case .linked(let id, let restoring):
            guard let store else { throw StorageFailure.unavailable }
            try await session.openSaved(id, from: store, restoring: restoring)
            return .displayed(.remembered)
        case .remembered(let id, let restoring, let relink):
            guard let store else { throw StorageFailure.unavailable }
            if let relink {
                try await session.relinkLocal(id, to: relink, in: store, using: files, restoring: restoring)
            } else {
                try await session.reopenLocal(id, from: store, using: files, restoring: restoring)
            }
            return .displayed(.remembered)
        }
    }
}
