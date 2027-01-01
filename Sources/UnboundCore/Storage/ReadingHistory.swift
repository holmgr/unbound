import Foundation

public enum ProgressIntent: Sendable { case focusedNavigation, focusedPreferences, restoreWindow }

/// Order at input time on the shared application actor. A later disk callback may arrive first.
/// A new launch has no outstanding edits from the previous process.
struct InputOrder: Codable, Equatable, Sendable {
    private static let launch = UUID()
    @MainActor private static var restoration: UInt64 = 0
    @MainActor private static var navigation: UInt64 = 0

    let process: UUID
    let windowOrder: UInt64
    let focusedOrder: UInt64

    // Keep an outstanding navigation visible while the command or its
    // uncommitted edit is alive. Neither the registry nor a decoded record
    // retains a submission. Other PDFs cannot extend a preference's lifetime.
    private final class Submission: Sendable {
        @MainActor static let live = NSHashTable<Submission>.weakObjects()
        let revision: UUID
        let sequence: UInt64

        @MainActor init(_ revision: UUID, _ sequence: UInt64) {
            self.revision = revision
            self.sequence = sequence
            Self.live.add(self)
        }
    }

    private var submission: Submission?
    private enum CodingKeys: CodingKey { case process, windowOrder, focusedOrder }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.process == rhs.process && lhs.windowOrder == rhs.windowOrder
            && lhs.focusedOrder == rhs.focusedOrder
    }

    @MainActor init(
        _ intent: ProgressIntent, preservingFocusOf input: InputOrder? = nil, revision: UUID? = nil
    ) {
        // A mapped position includes any intervening style edits, so it is
        // current for this window. Its original focus order must still yield
        // to a newer navigation in another window.
        Self.restoration += 1
        if intent == .focusedNavigation && input == nil { Self.navigation += 1 }
        process = Self.launch
        windowOrder = Self.restoration
        if intent == .focusedPreferences, let revision {
            // A delayed mode change may itself have reserved a jump. Only
            // earlier submissions can still be affected by its preferences.
            focusedOrder =
                Submission.live.allObjects.compactMap {
                    guard $0.revision == revision, $0 !== input?.submission,
                        $0.sequence <= (input?.focusedOrder ?? Self.navigation)
                    else { return nil }
                    return $0.sequence
                }.max() ?? 0
        } else {
            focusedOrder = input?.focusedOrder ?? Self.navigation
        }
        if intent == .focusedNavigation, let revision {
            submission = input?.submission ?? Submission(revision, focusedOrder)
        }
    }

    func follows(_ previous: InputOrder?, by key: KeyPath<Self, UInt64>) -> Bool {
        guard let previous, previous.process == process else { return true }
        return self[keyPath: key] > previous[keyPath: key]
    }
}

struct ReadingRecord: Codable, Sendable {
    let order: InputOrder
    let revision: UUID
    var passage: Passage
    var style: ReaderStyle
    var mode: ReadingMode
    var preferenceOrder: InputOrder?
}

/// A focused style choice never carries a quote or a window destination.
struct PassagePreference: Codable, Sendable {
    let order: InputOrder
    let throughNavigation: UInt64
    let style: ReaderStyle
    let mode: ReadingMode

    init(_ edit: ProgressEdit) {
        order = edit.preferenceOrder ?? edit.record.order
        throughNavigation = edit.record.order.focusedOrder
        style = edit.record.style
        mode = edit.record.mode
    }

    func apply(to record: inout ReadingRecord) {
        guard order.follows(record.preferenceOrder ?? record.order, by: \.windowOrder) else { return }
        record.style = style
        record.mode = mode
        record.preferenceOrder = order
    }
}

/// A one-based location for a new open. Listings never need quoted text,
/// window restoration entries or the publisher's candidate revision.
public struct SavedPosition: Equatable, Sendable {
    public let page: Int
    public let section: String?
}

struct ReadingHistory: Codable, Sendable {
    var windows: [UUID: ReadingRecord] = [:]
    // Exact per-window return locations are independent of deliberate navigation in other windows.
    var departures: [UUID: [UUID: SourcePosition]]?
    var focused: [UUID: ReadingRecord] = [:]
    // A preference can commit before a previously submitted jump resolves.
    // Only that launch can still have outstanding input for these choices.
    private(set) var pendingPreferences: [UUID: [SourcePosition: PassagePreference]]?

    func position(for revision: UUID, allowingText: Bool = true) -> SavedPosition? {
        guard let entry = focused[revision], entry.revision == revision, entry.style.isValid,
            (0..<Int.max).contains(entry.passage.position.page), entry.passage.position.offset >= 0
        else { return nil }
        return SavedPosition(
            page: entry.passage.position.page + 1,
            section: allowingText ? entry.passage.section : nil)
    }

    mutating func record(_ edit: ProgressEdit, allowText: Bool) {
        var record = edit.record
        if !allowText { record.passage = record.passage.coordinatesOnly() }
        let prior = windows[edit.window]
        // A late edit can refine the position on the same revision. It
        // cannot undo a switch to another revision of this same document.
        let order =
            prior?.revision == record.revision ? record.order : edit.outgoingOrder ?? record.order
        if order.follows(prior?.order, by: \.windowOrder) {
            windows[edit.window] = record
        }
        let preferenceOrder = edit.preferenceOrder ?? record.order
        if edit.intent == .focusedNavigation,
            record.order.follows(focused[record.revision]?.order, by: \.focusedOrder)
        {
            // A jump can reach the preferred passage after a peer restyled it.
            // Keep the new navigation, and merge preferences by submission
            // time independently of which window saved first.
            record.preferenceOrder = edit.preferenceOrder
            if let current = focused[record.revision],
                current.passage.position == record.passage.position,
                !preferenceOrder.follows(current.preferenceOrder ?? current.order, by: \.windowOrder)
            {
                record.style = current.style
                record.mode = current.mode
                record.preferenceOrder = current.preferenceOrder ?? current.order
            }
            focused[record.revision] = record
        }
        mergePreferences(edit)
    }

    private mutating func mergePreferences(_ edit: ProgressEdit) {
        let revision = edit.record.revision
        let launch = edit.record.order.process
        var choices = pendingPreferences?.removeValue(forKey: revision) ?? [:]
        choices = choices.filter { $0.value.order.process == launch }
        func include(_ preference: PassagePreference, at position: SourcePosition) {
            if preference.order.follows(choices[position]?.order, by: \.windowOrder) {
                choices[position] = preference
            }
        }
        if edit.intent == .focusedPreferences {
            include(PassagePreference(edit), at: edit.record.passage.position)
        }
        for (position, preference) in edit.coalesced { include(preference, at: position) }

        // A peer may have changed the shared passage since this window
        // opened. Only the writer knows which exact position to match.
        if var current = focused[revision] {
            choices[current.passage.position]?.apply(to: &current)
            focused[revision] = current
        }
        // Merge before pruning. A choice made just after the winning jump
        // can affect this jump but no later one.
        let winner = focused[revision]?.order
        let saved = winner?.process == launch ? winner?.focusedOrder ?? 0 : 0
        choices = choices.filter { $0.value.throughNavigation > saved }
        if !choices.isEmpty {
            if pendingPreferences == nil { pendingPreferences = [:] }
            pendingPreferences?[revision] = choices
        } else if pendingPreferences?.isEmpty == true {
            pendingPreferences = nil
        }
    }

    mutating func discardPreferences(for revision: UUID) {
        pendingPreferences?.removeValue(forKey: revision)
        if pendingPreferences?.isEmpty == true { pendingPreferences = nil }
    }
}

public struct ProgressEdit: Sendable {
    let id = UUID()
    let window: UUID
    let permit: SessionPermit
    let document: UUID
    let intent: ProgressIntent
    let record: ReadingRecord
    var file: FileRevision?
    // A delayed jump or mode switch belongs to the window at completion,
    // but shared preferences yield to edits submitted after the command.
    var preferenceOrder: InputOrder?
    var coalesced: [SourcePosition: PassagePreference] = [:]
    // Transient. Preserve input order for this passage while ordering the
    // outgoing window destination before the file that is being installed.
    var outgoingOrder: InputOrder?

    struct FileRevision: Sendable {
        let digest: Data
        let allowsCopy: Bool

        func document(for edit: ProgressEdit, in db: CatalogDatabase) throws -> StoredFile {
            let file = try db.local(edit.document)
            guard file.revisions[edit.record.revision] == digest else { throw ReadingError.stale }
            return file
        }
    }
}

extension WindowSession {
    public func captureProgress(_ intent: ProgressIntent) throws -> ProgressEdit {
        try captureProgress(intent, order: nil)
    }

    func captureProgress(_ intent: ProgressIntent, order: InputOrder?) throws -> ProgressEdit {
        let reading = try perform(.read)
        guard reading.origin != .onlineOnly else { throw ReadingError.restricted }
        guard !isForgettingLocal else { throw ReadingError.stale }
        var edit = try capturePosition(reading, intent: intent, order: order)
        if let file = try? localOpening().file {
            edit.file = .init(digest: file.digest, allowsCopy: reading.summary.allowsCopy)
        }
        edit.outgoingOrder = fileResume?.outgoing
        return edit
    }

    struct LibraryOpening {
        fileprivate let context: RevisionContext
        fileprivate let opening: UUID
    }

    func libraryOpening() throws -> LibraryOpening {
        let reading = try perform(.inspect)
        guard reading.origin != .onlineOnly, let opening = installedOpening else {
            throw ReadingError.restricted
        }
        let context = RevisionContext(
            permit: try permit(), window: id, document: reading.document, displayed: reading.revision)
        return LibraryOpening(context: context, opening: opening)
    }

    func libraryProgress(
        _ intent: ProgressIntent, for display: LibraryOpening, order: InputOrder? = nil
    ) throws -> ProgressEdit {
        try require(display.context)
        try requireOpening(display.opening)
        return try capturePosition(perform(.read), intent: intent, order: order)
    }

    private func capturePosition(
        _ reading: ReadingSnapshot, intent: ProgressIntent, order: InputOrder?
    ) throws -> ProgressEdit {
        let record = ReadingRecord(
            order: InputOrder(intent, preservingFocusOf: order, revision: reading.revision),
            revision: reading.revision,
            passage: try reading.page.passage(at: reading.anchor), style: reading.style, mode: reading.mode)
        return ProgressEdit(
            window: id, permit: try permit(), document: reading.document, intent: intent, record: record,
            preferenceOrder: intent == .restoreWindow ? nil : order)
    }
}

extension LibraryStore {
    /// A sealed notice can survive revocation. A failed write never replaces earlier progress.
    func markPending(_ edit: ProgressEdit) throws {
        try CatalogDatabase.transaction(files, .write, permit: edit.permit) { db in
            if let file = edit.file {
                _ = try file.document(for: edit, in: db)
            } else {
                let revision = try db.document(edit.document).revision(edit.record.revision)
                guard revision.response.policy.allowsStorage else { throw ReadingError.restricted }
            }
            try db.put(Data(edit.document.uuidString.utf8), id: edit.id, kind: .recovery)
        }
    }

    public func save(_ edit: ProgressEdit) throws {
        try markPending(edit)
        try CatalogDatabase.transaction(files, .write, permit: edit.permit) { db in
            if let file = edit.file {
                var saved = try file.document(for: edit, in: db)
                let latest = saved.history.focused[edit.record.revision]?.order
                if edit.intent == .focusedNavigation, edit.record.order.follows(latest, by: \.focusedOrder) {
                    saved.lastRead = now()
                }
                saved.history.record(edit, allowText: file.allowsCopy)
                try db.save(saved)
                try db.follow(edit)
                try db.remove(edit.id, kind: .recovery)
                return
            }
            var document = try db.document(edit.document)
            let policy = try document.revision(edit.record.revision).response.policy
            guard policy.allowsStorage else { throw ReadingError.restricted }
            var history = document.history ?? ReadingHistory()
            history.record(edit, allowText: policy.allowsQuotedAnchors)
            document.history = history
            document.noteReading(edit, at: now())
            try db.save(document)
            try db.follow(edit)
            try db.remove(edit.id, kind: .recovery)
        }
    }
}
