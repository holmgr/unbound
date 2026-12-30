import Foundation
import Observation

/// An entry belongs to a single authorization. Neither a retained sheet nor
/// an old Retry button may start a transfer after the next unlock.
public struct ApprovedLink: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    let source: PublisherURL
    let updates: UpdatePreference
    let approval: LinkApproval
    fileprivate let grant: SessionPermit
    public var host: String? { (try? grant.check()) != nil ? source.host : nil }
    public var description: String { "[approved link]" }
    public var debugDescription: String { description }

    @MainActor package func savedDocument(in store: LibraryStore, for session: WindowSession) async throws
        -> PublisherRegistration?
    {
        try validate(in: session)
        let document = try await store.approvedDocument(self)
        try validate(in: session)
        try Task.checkCancellation()
        return document
    }

    @MainActor public func validate(in session: WindowSession) throws(ReadingError) {
        try session.validate(grant)
    }
}

extension LibraryStore {
    package func accepts(_ input: ApprovedLink, permit: SessionPermit) -> Bool {
        guard input.grant === permit, (try? permit.require(scope)) != nil else { return false }
        return input.approval.isCurrent(in: files)
    }

    fileprivate func approvedDocument(_ input: ApprovedLink) throws -> PublisherRegistration? {
        guard accepts(input, permit: input.grant) else { throw ReadingError.stale }
        guard let record = try linkedRecord(for: input.source, permit: input.grant) else { return nil }
        return PublisherRegistration(record)
    }
}

/// Validation here is entirely local. No DNS, file, catalog or publisher
/// access is required to show the host and ask for the reader's decision.
@MainActor @Observable public final class LinkDraft: Identifiable, ReadingSurface {
    public let id = UUID()
    private var address = ""
    private var publisher: String?
    private var validationFailure: LinkFailure?
    private var preference = UpdatePreference.automatic
    public var text: String { canPresent ? address : "" }
    public var host: String? { canPresent ? publisher : nil }
    public var failure: LinkFailure? { canPresent ? validationFailure : nil }
    public var updates: UpdatePreference { canPresent ? preference : .automatic }

    @ObservationIgnored private weak var session: WindowSession?
    @ObservationIgnored private var grant: SessionPermit?
    @ObservationIgnored private weak var editor: (any ReadingSurface)?

    private var canPresent: Bool {
        guard let grant else { return false }
        return (try? grant.check()) != nil
    }

    public init(in session: WindowSession, text: String = "") throws(ReadingError) {
        self.session = session
        self.grant = try session.permit()
        session.bindWindow(self)
        try edit(text)
    }

    private func authorize() throws(ReadingError) -> SessionPermit {
        guard let session, let grant else { throw .stale }
        try session.validate(grant)
        return grant
    }

    public func edit(_ text: String) throws(ReadingError) {
        _ = try authorize()
        guard text.utf8.prefix(16_385).count <= 16_384 else {
            address = ""
            publisher = nil
            validationFailure = .invalidLink
            return
        }
        address = text
        publisher = try? PublisherURL(text).host
        validationFailure = nil
    }

    public func choose(_ preference: UpdatePreference) throws(ReadingError) {
        _ = try authorize()
        self.preference = preference
    }

    public func bindEditor(_ surface: any ReadingSurface) throws(ReadingError) {
        _ = try authorize()
        if editor !== surface { editor?.clearReading() }
        editor = surface
    }

    public func submit() throws -> ApprovedLink {
        let permit = try authorize()
        do {
            let input = try PublisherURL(text)
            let result = ApprovedLink(
                source: input, updates: preference, approval: LinkApproval(input), grant: permit)
            clearReading()
            return result
        } catch let error as LinkFailure {
            validationFailure = error
            throw error
        }
    }

    public func clearReading() {
        grant = nil
        session = nil
        address = ""
        publisher = nil
        validationFailure = nil
        preference = .automatic
        let control = editor
        editor = nil
        control?.clearReading()
    }
}
