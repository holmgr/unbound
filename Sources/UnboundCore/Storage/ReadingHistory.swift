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

    @MainActor init(_ intent: ProgressIntent, preservingFocusOf input: InputOrder? = nil) {
        // A mapped position includes any intervening style edits, so it is
        // current for this window. Its original focus order must still yield
        // to a newer navigation in another window.
        Self.restoration += 1
        if intent == .focusedNavigation && input == nil { Self.navigation += 1 }
        process = Self.launch
        windowOrder = Self.restoration
        focusedOrder = input?.focusedOrder ?? Self.navigation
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
struct PassagePreference: Sendable {
    let order: InputOrder
    let style: ReaderStyle
    let mode: ReadingMode

    init(_ edit: ProgressEdit) {
        order = edit.preferenceOrder ?? edit.record.order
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
        // A peer may have changed the shared passage since this window
        // opened. Only the writer knows which exact position to match.
        guard var current = focused[record.revision] else { return }
        let position = current.passage.position
        if edit.intent == .focusedPreferences && position == record.passage.position {
            PassagePreference(edit).apply(to: &current)
        }
        edit.coalesced[position]?.apply(to: &current)
        focused[record.revision] = current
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
        let record = ReadingRecord(
            order: InputOrder(intent, preservingFocusOf: order), revision: reading.revision,
            passage: try reading.page.passage(at: reading.anchor), style: reading.style, mode: reading.mode)
        let file = try? localOpening().file
        return ProgressEdit(
            window: id, permit: try permit(), document: reading.document, intent: intent, record: record,
            file: file.map { .init(digest: $0.digest, allowsCopy: reading.summary.allowsCopy) },
            preferenceOrder: intent == .restoreWindow ? nil : order,
            outgoingOrder: fileResume?.outgoing)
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
