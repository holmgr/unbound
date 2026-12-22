import Foundation

protocol StagedResponse: Sendable {
    var ticket: TransferTicket { get }
}
extension LinkTransfer: StagedResponse {}

/// The headers decide whether a transfer may create a file. The online body has a single
/// consumer and the same byte ceiling as the network and PDF workers.
actor PDFResponse<Stage: StagedResponse> {
    enum Body: Sendable {
        case stored(Stage)
        case online(Representation, Data)
    }

    private let store: LibraryStore
    private let permit: SessionPermit
    private let progress: @Sendable (TransferProgress) async -> Void
    private let stage: @Sendable (Representation) async throws -> Stage
    private var file: Stage?
    private var memory = Data()
    private var online: Representation?
    private var total: Int?
    private var count = 0

    init(
        store: LibraryStore, permit: SessionPermit,
        progress: @escaping @Sendable (TransferProgress) async -> Void,
        stage: @escaping @Sendable (Representation) async throws -> Stage
    ) {
        self.store = store
        self.permit = permit
        self.progress = progress
        self.stage = stage
    }

    func consume(_ part: HTTPPart) async throws {
        try permit.check()
        try Task.checkCancellation()
        switch part {
        case .response(let result):
            guard result.head.status == 200, file == nil, online == nil else {
                throw TransportFailure.invalidResponse
            }
            let response = Representation(
                effective: result.destination, headers: result.head.fields,
                requested: result.requested, received: result.received)
            total = result.head.expectedBytes
            if response.policy.allowsStorage {
                file = try await stage(response)
            } else {
                online = response
            }
        case .chunk(let bytes):
            guard bytes.count <= SourcePDF.byteLimit - count else { throw TransportFailure.tooLarge }
            if let file {
                try await store.append(bytes, to: file.ticket)
            } else if online != nil {
                memory.append(bytes)
            } else {
                throw TransportFailure.invalidResponse
            }
            count += bytes.count
        }
        try permit.check()
        try Task.checkCancellation()
        await progress(.receiving(bytes: count, total: total))
    }

    func finish() async throws -> Body {
        try permit.check()
        try Task.checkCancellation()
        guard count > 0 else { throw TransportFailure.truncated }
        await progress(.verifying)
        try permit.check()
        try Task.checkCancellation()
        if let file { return .stored(file) }
        guard let online else { throw TransportFailure.invalidResponse }
        defer {
            memory = Data()
            self.online = nil
        }
        return .online(online, memory)
    }

    func cancel() async {
        if let file { await store.cancel(file.ticket) }
        file = nil
        online = nil
        memory = Data()
    }
}
