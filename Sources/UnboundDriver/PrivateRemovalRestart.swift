import CryptoKit
import Darwin
import Foundation
import UnboundCore
import UnboundFixtures

/// Model the existence of an injected credential across launches, never its bytes.
/// The inspector can finish deletion but cannot decrypt the abandoned catalog.
private actor RemovalFixtureOwner: OwnerChallenge {
    private let receipt: URL
    private var key: SymmetricKey?

    init(receipt: URL) {
        self.receipt = receipt
    }

    func confirmOwner() async throws {}
    func confirmRemoval() async throws {}
    func invalidate() {}

    func readKey() throws -> SymmetricKey? { key }

    func addKey() throws {
        try Data().write(to: receipt, options: .withoutOverwriting)
        key = SymmetricKey(size: .bits256)
    }

    func deleteKey() throws {
        guard unlink(receipt.path) == 0 || errno == ENOENT else { throw InputError.profileFailure }
        key = nil
    }
}

enum PrivateRemovalRestart {
    static let operations: [Operation] = [
        .recoverPrivateRename, .recoverPrivateKeyDeletion, .recoverPrivateCleanup,
    ]

    @MainActor
    static func worker(_ operation: Operation, _ phase: ColdRestart.Phase, profile: URL) async throws {
        let checkpoint: StorageCheckpoint
        switch operation {
        case .recoverPrivateRename: checkpoint = .renamedPrivateLibrary
        case .recoverPrivateKeyDeletion: checkpoint = .deletedPrivateKey
        case .recoverPrivateCleanup: checkpoint = .deletedPrivateEntry
        default: throw InputError.invalidInput
        }
        let root = profile.appending(component: operation.rawValue)
        let receipt = root.appending(component: "credential-present")
        let protected = root.appending(component: "Protected.noindex")
        let pending = root.appending(component: "RemovingProtected.noindex")
        let files = FileManager.default
        let challenge = RemovalFixtureOwner(receipt: receipt)
        if phase == .write {
            try files.createDirectory(at: root, withIntermediateDirectories: false)
            let store = LibraryStore(
                root: root, scope: .protected, now: { Date(timeIntervalSince1970: 1_700_000_000) },
                checkpoint: { if $0 == checkpoint { stopFixtureProcess() } })
            let session = WindowSession.privateWindow(store: store, visible: { true }, make: { challenge })
            try await session.setUpPrivateLibrary()
            let link = try PublisherURL("https://manuals.example.com/current")
            let instant = Date(timeIntervalSince1970: 1_700_000_000)
            let response = Representation(
                effective: link, headers: ["Cache-Control": "public"], requested: instant, received: instant)
            let transfer = try await store.startLink(link, response: response, permit: session.permit())
            try await store.append(ReferenceManual.pdf(.original), to: transfer.ticket)
            _ = try await store.finishLink(transfer)
            try await session.removePrivateLibrary(confirmed: true)
            throw InputError.profileFailure
        }

        guard !files.fileExists(atPath: protected.path),
            files.fileExists(atPath: receipt.path) == (operation == .recoverPrivateRename),
            try !files.contentsOfDirectory(atPath: pending.path).isEmpty
        else { throw InputError.profileFailure }

        let store = LibraryStore(root: root, scope: .protected)
        guard try await store.privateRemovalStatus() == .incomplete else {
            throw InputError.profileFailure
        }
        try await store.resumePrivateRemoval(using: challenge)
        guard try await store.privateRemovalStatus() == .ready,
            !files.fileExists(atPath: receipt.path), !files.fileExists(atPath: protected.path),
            !files.fileExists(atPath: pending.path)
        else { throw InputError.profileFailure }
        let session = WindowSession.privateWindow(store: store, visible: { true }, make: { challenge })
        defer { session.close() }
        try await session.setUpPrivateLibrary()
        session.lock()
        try await session.unlock()
        guard try await store.documentIDs(permit: session.permit()).isEmpty,
            files.fileExists(atPath: receipt.path)
        else { throw InputError.profileFailure }
    }
}
