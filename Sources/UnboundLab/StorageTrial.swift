import CryptoKit
import Foundation
import UnboundCore
import UnboundFixtures
import UnboundRendering

@MainActor
private final class TrialCredential: SessionAuthenticating {
    let key: SymmetricKey
    init(_ raw: Data) { key = SymmetricKey(data: raw) }
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

extension Experiment {
    static func storage(_ mode: String) async throws {
        let marker = try readMarker()
        let profile = try readMarker()
        guard let input = readLine(), let key = Data(base64Encoded: input), key.count == 32
        else { throw TrialError.setup }
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser
        let parent = home.appending(path: "Library/Application Support/StorageTrials")
        let root = parent.appending(component: profile.uuidString)
        guard
            root.resolvingSymlinksInPath().path.hasPrefix(
                home.path + "/Library/Application Support/StorageTrials/")
        else { throw TrialError.scope }
        if mode == "cleanup-storage" {
            if manager.fileExists(atPath: root.path) { try manager.removeItem(at: root) }
            print("LAB:verified")
            return
        }
        let owner = WindowSession(scope: .protected, authenticator: TrialCredential(key))
        defer { owner.close() }
        let store = LibraryStore(root: root, scope: .protected)
        guard (try? owner.permit()) == nil else { throw TrialError.isolation }
        try await owner.unlock()
        let grant = try owner.permit()
        switch mode {
        case "write-network-lock", "write-network-staging", "write-network-committed":
            try await network(mode, marker: marker, owner: owner, store: store)
        case "reopen-network-lock", "reopen-network-staging", "reopen-network-committed",
            "reopen-lock", "reopen-staging", "reopen-renamed", "reopen-committed", "reopen-large":
            try await inspect(marker: marker)
            let recovered = try await store.recover(permit: grant)
            guard recovered.stages == (mode.hasSuffix("-staging") ? 1 : 0),
                recovered.orphans == (mode == "reopen-renamed" ? 1 : 0),
                recovered.missing == 0
            else { throw TrialError.storage }
            let ids = try await store.documentIDs(permit: grant)
            if mode.hasSuffix("-committed") || mode == "reopen-large" {
                guard ids.count == 1, let id = ids.first else { throw TrialError.storage }
                let item = try await store.item(id, permit: grant)
                guard item.isPinned, item.reuse == .offline else { throw TrialError.storage }
                let reading = try await owner.openSaved(id, from: store)
                guard reading.document == id, reading.revision == item.revision,
                    reading.summary.title == marker.uuidString,
                    reading.summary.pageCount == (mode == "reopen-committed" ? 4 : 32),
                    mode != "reopen-network-committed" || reading.anchor.page == 16
                else { throw TrialError.storage }
                let host = window()
                defer { host.close() }
                let original = OriginalReader(frame: bounds, owner: owner)
                host.contentView = original
                let index = reading.summary.pageCount - 1
                try original.display(
                    reading.revision, at: SourcePosition(page: index, offset: 0), scheme: .dark)
                original.layoutSubtreeIfNeeded()
                guard original.pageIndex == index else { throw TrialError.original }
                owner.lock()
                guard original.pageIndex == nil else { throw TrialError.cleanup }
            } else if !ids.isEmpty {
                throw TrialError.storage
            }
            try await inspect(marker: marker)
        case "write-lock", "write-staging", "write-renamed", "write-committed", "write-large":
            let source = try PublisherURL("https://manuals.example.com/current?id=" + marker.uuidString)
            let time = Date()
            let response = Representation(
                effective: source,
                headers: ["Cache-Control": "private, max-age=60", "ETag": "\"\(marker.uuidString)\""],
                requested: time, received: time)
            let transfer = try await store.startLink(source, response: response, permit: grant)
            let large = mode == "write-large"
            let bytes = await Task.detached {
                large
                    ? ScaleManual.illustrated(sentinel: marker)
                    : ReferenceManual.pdf(.original, sentinel: marker)
            }.value
            let stride = large ? 128 * 1024 : 512
            var offset = 0
            while offset < bytes.count {
                let end = min(offset + stride, bytes.count)
                try await store.append(bytes[offset..<end], to: transfer.ticket)
                offset = end
                if offset == stride {
                    guard MarkerCheck(marker).detects(bytes.prefix(offset)) else { throw TrialError.setup }
                    try await inspect(marker: marker)
                    if mode == "write-lock" {
                        owner.lock()
                        do {
                            try await store.append(bytes[offset...], to: transfer.ticket)
                            throw TrialError.isolation
                        } catch ReadingError.stale {}
                        try await inspect(marker: marker)
                        print("LAB:verified")
                        return
                    }
                }
            }
            if mode == "write-staging" || mode == "write-renamed" {
                _ = try await store.seal(transfer.ticket)
                if mode == "write-renamed" {
                    let verified = try await store.verify(transfer.ticket)
                    try await store.install(verified)
                }
            } else {
                let saved = try await store.finishLink(transfer)
                let pinned = try await store.pin(saved.item.id, enabled: true, permit: grant)
                guard pinned.isPinned && pinned.byteCount == bytes.count else { throw TrialError.storage }
            }
            try await inspect(marker: marker)
            if !large {
                print("LAB:verified")
                fflush(nil)
                kill(getpid(), SIGKILL)
                throw TrialError.storage
            }
        default: throw TrialError.unsupported
        }
        print("LAB:verified")
    }
}
