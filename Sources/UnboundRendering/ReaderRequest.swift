import Foundation
import UnboundCore

public enum SavedChangeNotice: Equatable {
    case available, superseded
    case choose(PassageMatch)
}

/// A saved open and all of its recovery actions belong to one download.
/// Only a fresh selection or an unresolved restoration may start unbound.
struct SavedTarget {
    let document: UUID
    let restoring: Bool
    var generation: UUID?
    var revision: UUID?

    init(_ document: UUID, restoring: Bool, generation: UUID? = nil, revision: UUID? = nil) {
        self.document = document
        self.restoring = restoring
        self.generation = generation
        self.revision = revision
    }

    init(_ update: SavedUpdate) {
        self.init(
            update.document, restoring: update.restoring, generation: update.downloadGeneration,
            revision: update.displayedRevision)
    }

    init(_ entry: RememberedLink) {
        self.init(entry.id, restoring: false, generation: entry.downloadGeneration, revision: entry.revision)
    }

    init(_ saved: PublisherRegistration) {
        self.init(saved.id, restoring: false, generation: saved.generation, revision: saved.revision)
    }
}

/// The request owns its source and calls the same session commands as the
/// driver. Only the window decides when to publish a page or offer a retry.
enum ReaderRequest {
    enum LinkAccess { case restore, selected, reconnect }
    enum FileAccess {
        case listed(expecting: UUID)
        case saved(expecting: UUID?)
        case locate(URL, expecting: UUID)

        // A row constrains the lookup and its retries. Only an identified
        // location can offer Locate after a failed read.
        var expectedGeneration: UUID? {
            if case .listed(let expected) = self { return expected }
            return generation
        }

        var generation: UUID? {
            switch self {
            case .listed: nil
            case .saved(let generation): generation
            case .locate(_, let generation): generation
            }
        }
    }

    case file(URL, reviewed: SavedFileMatch? = nil)
    case publisher(ApprovedLink)
    indirect case accepting(LocalReplacement, from: ReaderRequest, resolution: RevisionResolution)
    case replacement(LocalReplacement, RevisionResolution)
    case revision(RevisionChoice, RevisionResolution, SourcePosition, ReviewFocus)
    case linked(SavedTarget, access: LinkAccess = .restore)
    case savedRevision(SavedUpdate, RevisionResolution)
    case online(OnlineUpdate, restoring: Bool?)
    case remembered(UUID, restoring: Bool, access: FileAccess = .saved(expecting: nil))

    // The initial lookup can wait behind a peer's commit or an outgoing save retry.
    static func selectedFile(_ row: RememberedFile) -> Self {
        .remembered(row.id, restoring: false, access: .listed(expecting: row.accessGeneration))
    }

    enum Outcome {
        case displayed(FileRetention)
        case choose(PassageMatch)
    }

    @MainActor func load(
        in session: WindowSession, files: LocalFiles, client: LinkedLibrary?, tracking: Bool,
        identified: @escaping @MainActor (ReaderRequest) -> Void,
        progress: @escaping @Sendable (TransferProgress) async -> Void
    ) async throws -> Outcome {
        let store = client?.store
        switch self {
        case .publisher(let link):
            guard let client else { throw StorageFailure.unavailable }
            let reading = try await session.openApproved(
                link, using: client,
                identified: { saved in
                    identified(.linked(SavedTarget(saved), access: .reconnect))
                }, progress: progress)
            return .displayed(reading.origin == .linked ? .remembered : .temporary)
        case .accepting(let offer, let original, let resolution):
            let result = try await session.acceptSavedChange(
                offer, selecting: original.selection, using: files, resolution: resolution)
            switch result {
            case .needsChoice(let match): return .choose(match)
            case .displayed: return .displayed(.remembered)
            }
        case .replacement(let offer, let resolution):
            switch try await session.acceptReplacement(offer, using: files, resolution: resolution) {
            case .needsChoice(let match): return .choose(match)
            case .displayed: return .displayed(tracking ? .remembered : .temporary)
            }
        case .revision(let choice, let resolution, let position, _):
            guard let client else { throw StorageFailure.unavailable }
            guard try session.perform(.inspect).anchor == position else { throw ReadingError.stale }
            let result: RevisionResult
            if choice.reuse == .connectionRequired {
                result = try await session.activate(
                    choice, using: client, resolution: resolution, progress: progress)
            } else {
                result = try await session.activate(choice, in: client.store, resolution: resolution)
            }
            switch result {
            case .needsChoice(let match): return .choose(match)
            case .displayed: return .displayed(.remembered)
            }
        case .file(let url, let reviewed):
            let selection = try await session.openSelection(
                url, using: files, matching: store, expecting: reviewed,
                identified: { identified(self.reviewed(as: $0)) })
            return .displayed(selection.retention)
        case .online(let offer, _):
            guard let client else { throw StorageFailure.unavailable }
            try await session.openOnline(offer, using: client, progress: progress)
            return .displayed(.temporary)
        case .savedRevision(let offer, let resolution):
            guard let client else { throw StorageFailure.unavailable }
            do {
                let result = try await session.acceptSavedUpdate(
                    offer, using: offer.reuse == .connectionRequired ? client : nil, resolution: resolution,
                    progress: progress)
                switch result {
                case .needsChoice(let match): return .choose(match)
                case .displayed: return .displayed(.remembered)
                }
            } catch ReadingError.invalidPosition {
                guard case .samePage = resolution else { throw ReadingError.invalidPosition }
                // A missing page still leaves the ticket open for an explicit choice.
                return .choose(.missing(section: nil))
            }
        case .linked(let target, let access):
            guard let client else { throw StorageFailure.unavailable }
            guard let generation = target.generation, let revision = target.revision else {
                throw ReadingError.stale
            }
            if access != .restore {
                try await session.openLinked(
                    target.document, using: client, restoring: target.restoring,
                    reconnecting: access == .reconnect, generation: generation,
                    expecting: revision, progress: progress)
            } else {
                try await session.openSaved(
                    target.document, from: client.store, restoring: target.restoring,
                    generation: generation, expecting: revision)
            }
            return .displayed(.remembered)
        case .remembered(let id, let restoring, let access):
            guard let store else { throw StorageFailure.unavailable }
            switch access {
            case .locate(let file, let expected):
                try await session.relinkLocal(
                    id, to: file, in: store, using: files, restoring: restoring, expecting: expected)
            case .listed, .saved:
                try await session.reopenLocal(
                    id, from: store, using: files, restoring: restoring, expecting: access.expectedGeneration
                ) { access in
                    identified(.remembered(id, restoring: restoring, access: .saved(expecting: access)))
                }
            }
            return .displayed(.remembered)
        }
    }
}

extension ReaderRequest {
    var localDocument: UUID? {
        switch self {
        case .file(_, let reviewed): reviewed?.document
        case .remembered(let document, _, _): document
        case .accepting(let offer, _, _), .replacement(let offer, _): offer.document
        default: nil
        }
    }

    var savedTarget: SavedTarget? {
        switch self {
        case .linked(let target, _): target
        case .savedRevision(let offer, _): SavedTarget(offer)
        case .online(let offer, .some(let restoring)):
            SavedTarget(offer.document, restoring: restoring, generation: offer.downloadGeneration)
        default: nil
        }
    }

    var webLocation: URL? {
        guard case .file(let file, _) = self, file.pathExtension.lowercased() == "webloc" else { return nil }
        return file
    }

    var selection: URL? {
        switch self {
        case .file(let file, _): file
        case .remembered(_, _, .locate(let url, _)): url
        default: nil
        }
    }

    var original: ReaderRequest {
        if case .accepting(_, let source, _) = self { return source }
        if case .savedRevision(let offer, _) = self {
            return .linked(SavedTarget(offer))
        }
        return self
    }

    var accepting: Bool {
        if case .accepting = self { return true }
        return false
    }

    func reviewed(as match: SavedFileMatch) -> Self {
        guard case .file(let file, _) = self else { return self }
        return .file(file, reviewed: match)
    }

    @MainActor func reviewChange(
        in session: WindowSession, files: LocalFiles, store: LibraryStore,
        identified: @MainActor (SavedFileMatch) -> Void
    ) async throws -> LocalReplacement? {
        switch self {
        case .file(let file, let reviewed):
            try await session.reviewSavedChange(
                reviewed?.document, choosing: file, in: store, using: files, restoring: false,
                expecting: reviewed?.generation, identified: identified)
        case .remembered(let id, let restoring, let access):
            try await session.reviewSavedChange(
                id, choosing: selection, in: store, using: files, restoring: restoring,
                expecting: access.expectedGeneration, identified: identified)
        default: nil
        }
    }
}
