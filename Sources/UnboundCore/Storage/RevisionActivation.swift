import Foundation
import os

/// One writer and its window share a cancellation signal. It has no effect
/// after the final check, when the window must wait for the commit result.
struct ActivationCancellation: Sendable {
    private let cancelled = OSAllocatedUnfairLock(initialState: false)

    func cancel() { cancelled.withLock { $0 = true } }

    func check(permit: SessionPermit) throws {
        guard cancelled.withLock({ $0 }) else { return }
        // Lock revokes the grant before stopping the open. Only a reader
        // who still has that grant can report a voluntary cancellation.
        try permit.check()
        throw CancellationError()
    }
}

public enum RevisionResolution: Sendable {
    case automatic, beginning, previousPosition, samePage
    case match(SourcePosition)
}

public enum RevisionResult: Sendable, Equatable {
    case displayed(UUID)
    case needsChoice(PassageMatch)
}

enum RevisionDecision: Sendable {
    case displayed(RevisionChoice, ReadingRecord)
    case saved(SavedUpdate)

    var choice: RevisionChoice {
        switch self {
        case .displayed(let value, _): value
        case .saved(let review): review.choice
        }
    }
}

struct RevisionActivation: Sendable {
    let cancellation = ActivationCancellation()
    let decision: RevisionDecision
    var choice: RevisionChoice { decision.choice }
    let previous: ReadingRecord?
    let returnPosition: SourcePosition?
    let body: UUID
    let expectedDefault: UUID
    let validation: ViewValidation?
    let store: LibraryStore
}

enum RevisionTarget: Sendable {
    case position(SourcePosition?)
    case needsChoice(PassageMatch)

    @MainActor static func resolve(
        _ passage: Passage, in bytes: Data, permit: SessionPermit, resolution: RevisionResolution,
        prior: SourcePosition?, afterSearch: () throws -> Void
    ) async throws -> RevisionTarget {
        let target: SourcePosition?
        if case .beginning = resolution {
            target = nil
        } else if case .previousPosition = resolution {
            guard let saved = prior else { throw ReadingError.invalidPosition }
            target = saved
        } else if case .samePage = resolution {
            // This is an explicit page choice, never an inferred passage match.
            let source = SourcePDF(data: bytes, permit: permit)
            do {
                target = try await source.readingPage(at: passage.position.page).start
            } catch PDFReadError.pageOutOfBounds {
                throw ReadingError.invalidPosition
            }
            await source.release()
            try afterSearch()
        } else {
            let source = SourcePDF(data: bytes, permit: permit)
            let result = try await source.resolve(passage)
            await source.release()
            try afterSearch()
            switch (resolution, result) {
            case (.automatic, .exact(let anchor)): target = anchor
            case (.automatic, _): return .needsChoice(result)
            case (.match(let anchor), .ambiguous(let matches)) where matches.contains(anchor): target = anchor
            case (.match(let anchor), .missing(let section)) where section == anchor: target = anchor
            default: throw ReadingError.invalidPosition
            }
        }
        return .position(target)
    }
}

extension WindowSession {
    func mapRevision(
        _ current: ReadingRecord, in bytes: Data, context: RevisionContext, resolution: RevisionResolution,
        prior: SourcePosition?
    ) async throws -> RevisionTarget {
        try await RevisionTarget.resolve(
            current.passage, in: bytes, permit: context.permit, resolution: resolution, prior: prior
        ) {
            try require(context)
            try Task.checkCancellation()
            guard try perform(.read).anchor == current.passage.position else { throw ReadingError.stale }
        }
    }

    @discardableResult
    public func activate(
        _ choice: RevisionChoice, in store: LibraryStore, resolution: RevisionResolution = .automatic
    ) async throws -> RevisionResult {
        try require(choice.context)
        let current = try captureProgress(.restoreWindow).record
        let ticket = try beginOpen()
        let (bytes, activation) = try await store.prepare(.displayed(choice, current))
        return try await displayRevision(
            bytes, activation: activation, ticket: ticket, resolution: resolution)
    }

    func displayRevision(
        _ bytes: Data, activation: RevisionActivation, ticket: OpenTicket, resolution: RevisionResolution
    ) async throws -> RevisionResult {
        guard case .displayed(let choice, let current) = activation.decision else { throw ReadingError.stale }
        try require(choice.context)
        let mapped = try await mapRevision(
            current, in: bytes, context: choice.context, resolution: resolution,
            prior: activation.returnPosition)
        let target: SourcePosition?
        switch mapped {
        case .position(let position): target = position
        case .needsChoice(let result):
            return try reviewQuestion(result, during: ticket, for: choice.context)
        }
        var request = OpenPDF(
            data: bytes, document: choice.context.document, revision: choice.id, position: target,
            mode: current.mode)
        request.style = current.style
        request.activation = activation
        let reading = try await open(request, ticket: ticket)
        return .displayed(reading.revision)
    }
}

extension StoredDocument {
    func target(of decision: RevisionDecision) throws -> StoredRevision {
        let choice = decision.choice
        guard downloadGeneration == choice.downloadGeneration else { throw ReadingError.stale }
        switch choice.action {
        case .viewUpdate:
            guard choice.id == publisher, try canOfferUpdate(to: choice.context) else {
                throw ReadingError.stale
            }
        case .rollback:
            let options: [UUID]
            switch decision {
            case .displayed: options = try rollbackOptions(for: choice.context)
            case .saved: options = try retainedRollbacks(for: choice.context)
            }
            guard options.contains(choice.id) else { throw ReadingError.stale }
        }
        return try revision(choice.id)
    }
}

extension LibraryStore {
    func prepare(
        _ decision: RevisionDecision, validation: ViewValidation? = nil
    ) throws -> (Data, RevisionActivation) {
        let choice = decision.choice
        let context = choice.context
        let document = try CatalogDatabase.transaction(files, .read, permit: context.permit) {
            try $0.document(context.document)
        }
        let target = try document.target(of: decision)
        let previous: ReadingRecord?
        switch decision {
        case .displayed(_, let current): previous = current
        case .saved(let review):
            guard review.store === self else { throw ReadingError.stale }
            previous = try document.previousReading(for: review)
        }
        let bytes = try readForView(target, in: document, permit: context.permit, validation: validation)
        guard let receipt = target.body else { throw StorageFailure.notFound }
        return (
            bytes,
            RevisionActivation(
                decision: decision, previous: previous,
                returnPosition: document.history?.departures?[context.window]?[choice.id], body: receipt.id,
                expectedDefault: document.defaultRevision, validation: validation, store: self)
        )
    }

    /// The new default, the consenting window and its mapped position advance together.
    /// No other window's restoration entry or publisher pointer moves.
    func commit(_ change: RevisionActivation, edit: ProgressEdit) async throws {
        // A lock after COMMIT can deny the writer its result. Other windows
        // must still withdraw the old default and check their own access.
        var committed = false
        let result = Result {
            try writeActivation(change, edit: edit) { committed = true }
        }
        if committed { await changes.notifyLink(edit.document, in: self) }
        try result.get()
    }

    private func writeActivation(
        _ change: RevisionActivation, edit: ProgressEdit, didCommit: () -> Void
    ) throws {
        let context = change.choice.context
        guard context.permit === edit.permit, context.window == edit.window,
            edit.document == context.document, change.choice.id == edit.record.revision
        else { throw ReadingError.stale }
        let lease = try DirectoryLease(files, exclusive: false)
        defer { withExtendedLifetime(lease) {} }
        var retired = RetiredDownloads()
        var clean = true
        defer { if !clean { needsCleanup() } }
        func committed() {
            didCommit()
            changes.withdrawLinkListing(edit.document)
            clean = retired.remove(in: files, changes: changes) {
                checkpoint(.committedActivation)
            }
        }
        try CatalogDatabase.transaction(files, .write, permit: context.permit, didCommit: committed) { db in
            var document = try db.document(context.document)
            let target = try document.target(of: change.decision)
            guard document.defaultRevision == change.expectedDefault, target.body?.id == change.body else {
                throw ReadingError.stale
            }
            if case .saved(let review) = change.decision {
                _ = try document.previousReading(for: review)
            }
            let previous = try document.revision(context.displayed)
            let policy = target.response.policy
            if let validation = change.validation {
                try validation.require(document, revision: target, permit: context.permit)
            } else {
                guard policy.mayPin(at: now()) else { throw ReadingError.restricted }
            }
            var history = document.history ?? ReadingHistory()
            if previous.response.policy.allowsStorage, let departing = change.previous {
                var departures = history.departures ?? [:]
                departures[context.window, default: [:]][previous.id] = departing.passage.position
                history.departures = departures
            }
            history.record(edit, allowText: policy.allowsQuotedAnchors)
            document.history = history
            document.noteReading(edit, at: now())
            if document.defaultRevision != target.id {
                var previous = document.previousDefaults ?? []
                previous.removeAll { $0 == target.id || $0 == document.defaultRevision }
                previous.insert(document.defaultRevision, at: 0)
                document.previousDefaults = previous
            }
            document.defaultRevision = target.id
            // Going back changes the default without deciding when to view
            // a separate publisher update, including an online-only change.
            if change.choice.action == .viewUpdate { document.deferred?[context.window] = nil }
            try db.save(document)
            try db.follow(edit)
            if document.revisions.values.count(where: { $0.body != nil }) > 3 {
                retired = try db.retainDownloads(
                    in: files, permit: context.permit, limit: nil, only: document.id)
            }
            checkpoint(.willCommitActivation)
            try change.cancellation.check(permit: context.permit)
        }
    }
}
