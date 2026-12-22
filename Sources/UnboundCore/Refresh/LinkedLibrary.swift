import Foundation

public enum TransferProgress: Sendable, Equatable {
    case connecting
    case receiving(bytes: Int, total: Int?)
    case verifying
}

public struct LinkOpening: Sendable {
    public let item: LibraryItem?
    public let reading: ReadingSnapshot
}

public struct LinkedLibrary: Sendable {
    public let store: LibraryStore
    let http: PublisherHTTP
    let transportID: UUID?

    public init(store: LibraryStore) {
        self.store = store
        http = PublisherHTTP()
        transportID = nil
    }
    package init(
        store: LibraryStore, route: any PublisherRoute, timeout: TimeInterval = 30,
        limit: Int = SourcePDF.byteLimit
    ) {
        self.store = store
        http = PublisherHTTP(route: route, timeout: timeout, limit: limit)
        transportID = UUID()
    }
}

extension LinkedLibrary {
    func download(
        _ source: PublisherURL, permit: SessionPermit, ticket: OpenTicket, updates: UpdatePreference,
        progress: @escaping @Sendable (TransferProgress) async -> Void
    ) async throws -> (OpenPDF, LibraryItem?) {
        try permit.require(store.scope)
        try Task.checkCancellation()
        let sink = PDFResponse(store: store, permit: permit, progress: progress) { response in
            try await store.startLink(source, response: response, permit: permit, updates: updates)
        }
        do {
            await progress(.connecting)
            try await http.transfer(
                from: source, permit: permit, now: store.now, receive: { try await sink.consume($0) })
            switch try await sink.finish() {
            case .stored(let link):
                let installed = try await store.finishLink(link)
                var opening = installed.opening
                opening.origin = .linked
                opening.firstView = FirstLinkView(
                    permit: permit, ticket: ticket.id,
                    installation: .init(store: store, body: link.ticket.id, response: link.response))
                return (opening, installed.item)
            case .online(_, let bytes):
                _ = try await SourcePDF.validate(data: bytes, permit: permit)
                var opening = OpenPDF(data: bytes)
                opening.origin = .onlineOnly
                opening.firstView = FirstLinkView(permit: permit, ticket: ticket.id, installation: nil)
                return (opening, nil)
            }
        } catch {
            await sink.cancel()
            throw error
        }
    }
}

extension WindowSession {
    @discardableResult
    public func openLink(
        _ url: PublisherURL, using library: LinkedLibrary, updates: UpdatePreference = .automatic,
        progress: @escaping @Sendable (TransferProgress) async -> Void = { _ in }
    ) async throws -> LinkOpening {
        let grant = try permit()
        try grant.require(library.store.scope)
        let ticket = try beginOpen()
        let (request, item) = try await duringOpen(ticket) {
            try await library.download(
                url, permit: grant, ticket: ticket, updates: updates, progress: progress)
        }
        try Task.checkCancellation()
        try validate(grant)
        return try await LinkOpening(item: item, reading: open(request, ticket: ticket))
    }
}
