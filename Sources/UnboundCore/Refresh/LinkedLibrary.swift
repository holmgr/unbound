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
        slot: PublisherChecks.ViewSlot? = nil, reviewIn window: UUID? = nil,
        approval: LinkApproval? = nil,
        identified: (@MainActor @Sendable (PublisherRegistration) -> Void)? = nil,
        progress: @escaping @Sendable (TransferProgress) async -> Void
    ) async throws -> (OpenPDF, LibraryItem?) {
        try permit.require(store.scope)
        try Task.checkCancellation()
        let first: FirstOpen
        switch try await store.firstTarget(source, permit: permit, approval: approval) {
        case .saved(let saved):
            let id = saved.id
            let generation = saved.generation
            if let slot {
                await identified?(saved)
                return (
                    try await explicitOpen(
                        id, permit: permit, ticket: ticket, slot: slot, generation: generation,
                        expecting: saved.revision, reviewIn: window, progress: progress),
                    nil
                )
            }
            // The direct transfer command explicitly requests a publisher
            // response, even for an offline-ready link. Keep its saved edition.
            let validation = try await validateView(
                id, permit: permit, ticket: ticket,
                intent: .transfer(revision: saved.revision, restoring: nil),
                generation: generation, progress: progress)
            let opening = try await store.reopen(
                id, permit: permit, validation: validation, generation: generation, expecting: saved.revision)
            return (opening, try await store.item(id, permit: permit))
        case .new(let registration): first = registration
        }
        defer { first.finish() }
        await progress(.connecting)
        let winner = try await first.enter()
        if let winner { await identified?(winner) }
        try await store.confirmFirstTarget(source, winner: winner?.id, permit: permit)
        if let winner {
            guard let slot else { throw StorageFailure.conflict }
            return (
                try await explicitOpen(
                    winner.id, permit: permit, ticket: ticket, slot: slot, generation: winner.generation,
                    expecting: winner.revision, reviewIn: window, progress: progress
                ), nil
            )
        }
        let sink = PDFResponse(store: store, permit: permit, progress: progress) { response in
            try await store.stageLink(
                source, response: response, permit: permit, updates: updates, registration: first)
        }
        do {
            try await http.transfer(
                from: source, permit: permit, now: store.now, receive: { try await sink.consume($0) })
            switch try await sink.finish() {
            case .stored(let link):
                let installed = try await store.finishLink(link)
                await identified?(.init(newDocument: installed.item.id, revision: installed.item.revision))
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
