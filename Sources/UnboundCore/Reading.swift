import Foundation

public enum ReadingMode: String, Sendable, Codable {
    case reader, original
}

public enum ReadingOrigin: Sendable { case local, linked, onlineOnly }

public struct OpenPDF: Sendable {
    var origin: ReadingOrigin = .local
    var local: LocalSource?
    var remembered: LocalAccess?
    var localChange: LocalChange?
    var style: ReaderStyle?
    var activation: RevisionActivation?
    var firstView: FirstLinkView?
    var cachedAccess: CachedAccess?
    var onlineAccess: OnlineAccess?
    public let data: Data
    public let document: UUID
    public let revision: UUID
    public let position: SourcePosition?
    public let mode: ReadingMode?

    public init(
        data: Data, document: UUID = UUID(), revision: UUID = UUID(), position: SourcePosition? = nil,
        mode: ReadingMode? = nil
    ) {
        self.data = data
        self.document = document
        self.revision = revision
        self.position = position
        self.mode = mode
    }
}

public struct ReadingSnapshot: Sendable {
    public internal(set) var origin: ReadingOrigin = .local
    /// An eligible disk open needs a separate freshness check. A body just
    /// obtained or validated with the publisher must not be fetched twice.
    var reopenedOffline = false
    public let summary: PDFSummary
    public let document: UUID
    public let revision: UUID
    public internal(set) var page: ReadingPage
    public internal(set) var anchor: SourcePosition
    public internal(set) var mode: ReadingMode
    public internal(set) var style = ReaderStyle()
    public internal(set) var appearance: Appearance = .system
}

public struct OpenTicket: Sendable {
    let id = UUID()
}

@MainActor
final class WindowContent {
    let id = UUID()
    let source: SourcePDF
    let bytes: Data
    let local: LocalSource?
    // Keep only the identity of the installed grant, never a second bookmark.
    var localGrant: (store: LibraryStore, generation: UUID)?
    var localLibrary: LibraryStore? { localGrant?.store }
    var linkedLibrary: LibraryStore?
    // A round trip to the same anchor is still navigation. Count only
    // accepted changes, never an attempted jump or a redraw.
    private(set) var positionVersion: UInt64 = 0
    // Revision answers also expire on a change of mode or an explicit
    // selection of the same passage, even without a presentation attached.
    private(set) var reviewVersion: UInt64 = 0
    // A preference can change at a fixed passage without superseding Find.
    private(set) var preferenceVersion: UInt64 = 0
    var reading: ReadingSnapshot {
        didSet {
            if reading.anchor != oldValue.anchor { positionVersion &+= 1 }
            if reading.anchor != oldValue.anchor || reading.mode != oldValue.mode { retireReview() }
            if reading.mode != oldValue.mode || reading.style != oldValue.style { preferenceVersion &+= 1 }
        }
    }

    func retireReview() {
        reviewVersion &+= 1
    }

    init(source: SourcePDF, bytes: Data, local: LocalSource?, reading: ReadingSnapshot) {
        self.source = source
        self.bytes = bytes
        self.local = local
        self.reading = reading
    }
}

extension ReadingPage {
    var start: SourcePosition {
        blocks.first?.id ?? SourcePosition(page: index, offset: 0)
    }

    func contains(_ position: SourcePosition) -> Bool {
        guard position.page == index else { return false }
        return position.offset == 0 || blocks.contains { $0.offset(of: position) != nil }
    }
}
