import CryptoKit
import Darwin
import Foundation

public enum LocalFailure: String, Error, Sendable {
    case missing, permission, notRegular, tooLarge, changed, unavailable, staleGrant
}

protocol FileGrant: Sendable {
    func begin(_ url: URL) -> Bool
    func end(_ url: URL)
}

private struct SystemGrant: FileGrant {
    func begin(_ url: URL) -> Bool { url.startAccessingSecurityScopedResource() }
    func end(_ url: URL) { url.stopAccessingSecurityScopedResource() }
}

struct LocalSource: Sendable {
    let url: URL
    let digest: Data
    let stamp: FileStamp
}

/// Cheap evidence of a possible change on disk. A matching digest from a
/// coordinated read is still required to identify the actual revision.
struct FileStamp: Equatable, Sendable {
    private let volume: dev_t
    private let inode: ino_t
    private let size: off_t
    private let modified: Int
    private let modifiedFraction: Int
    private let changed: Int
    private let changedFraction: Int

    init(_ info: stat) {
        volume = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modified = info.st_mtimespec.tv_sec
        modifiedFraction = info.st_mtimespec.tv_nsec
        changed = info.st_ctimespec.tv_sec
        changedFraction = info.st_ctimespec.tv_nsec
    }

    static func read(at url: URL) -> FileStamp? {
        url.withUnsafeFileSystemRepresentation { path in
            var latest = stat()
            guard let path, lstat(path, &latest) == 0, latest.st_mode & S_IFMT == S_IFREG else {
                return nil
            }
            return FileStamp(latest)
        }
    }
}

struct LocalSnapshot: Sendable {
    let source: LocalSource
    let bytes: Data
}

/// Acquire read access for coordinated reads and the lifetime of a presenter.
/// Never map a mutable file or request access to a containing directory.
public actor LocalFiles {
    private let queue = DispatchSerialQueue(label: "com.holmgr.Unbound.file-access", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    private let scopes: any FileGrant
    public init() { self.scopes = SystemGrant() }
    init(scopes: any FileGrant) { self.scopes = scopes }

    func startPresenting(_ presenter: LocalPresenter, source: LocalSource, permit: SessionPermit) throws
        -> Bool
    {
        let url = source.url
        try permit.check()
        try Task.checkCancellation()
        try Self.validate(url)
        let acquired = scopes.begin(url)
        NSFileCoordinator.addFilePresenter(presenter)
        // Catch replacements during extraction, before this observer existed.
        if source.stamp != FileStamp.read(at: url) { presenter.presentedItemDidChange() }
        return acquired
    }

    /// Only the original presented file can be checked under the active grant.
    func currentStamp(_ presenter: LocalPresenter, at url: URL, permit: SessionPermit) throws -> FileStamp? {
        try permit.check()
        try Task.checkCancellation()
        guard presenter.presentedItemURL == url else { throw ReadingError.stale }
        let current = FileStamp.read(at: url)
        try permit.check()
        try Task.checkCancellation()
        guard presenter.presentedItemURL == url else { throw ReadingError.stale }
        return current
    }

    func stopPresenting(_ presenter: LocalPresenter, at url: URL, acquired: Bool) {
        NSFileCoordinator.removeFilePresenter(presenter)
        if acquired { scopes.end(url) }
    }

    static let maximumBookmarkBytes = 1_048_576

    func makeBookmark(for source: LocalSource, permit: SessionPermit) throws -> Data {
        try permit.check()
        try Task.checkCancellation()
        let url = source.url
        try Self.validate(url)
        let acquired = scopes.begin(url)
        defer { if acquired { scopes.end(url) } }
        guard
            let data = try? url.bookmarkData(
                options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                includingResourceValuesForKeys: nil, relativeTo: nil),
            !data.isEmpty, data.count <= Self.maximumBookmarkBytes
        else { throw LocalFailure.permission }
        try permit.check()
        try Task.checkCancellation()
        return data
    }

    static func validateResolved(_ file: URL, stale: Bool) throws {
        guard !stale else { throw LocalFailure.staleGrant }
        try validate(file)
    }

    func read(bookmark: Data, permit: SessionPermit) throws -> LocalSnapshot {
        try permit.check()
        try Task.checkCancellation()
        var stale = false
        guard !bookmark.isEmpty, bookmark.count <= Self.maximumBookmarkBytes,
            let url = try? URL(
                resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                relativeTo: nil, bookmarkDataIsStale: &stale)
        else { throw LocalFailure.staleGrant }
        try Self.validateResolved(url, stale: stale)
        return try read(url, permit: permit, explicitGrant: true)
    }

    package func webLocation(at file: URL, permit: SessionPermit) throws -> PublisherURL {
        try permit.check()
        try Task.checkCancellation()
        guard file.pathExtension.lowercased() == "webloc" else { throw LinkFailure.invalidLink }
        let snapshot = try read(file, permit: permit, byteLimit: PublisherURL.locationByteLimit)
        let destination = try PublisherURL(webLocation: snapshot.bytes)
        try permit.check()
        try Task.checkCancellation()
        return destination
    }

    func read(
        _ url: URL, permit: SessionPermit, explicitGrant: Bool = false, byteLimit: Int = SourcePDF.byteLimit
    ) throws -> LocalSnapshot {
        try permit.check()
        try Task.checkCancellation()
        try Self.validate(url)
        let acquired = scopes.begin(url)
        defer { if acquired { scopes.end(url) } }
        // A system picker can already have extended the sandbox. A bookmark
        // retrieved from our catalog must successfully acquire its own scope.
        guard acquired || !explicitGrant else { throw LocalFailure.staleGrant }
        var error: NSError?
        var result: Result<LocalSnapshot, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &error) {
            file in
            result = Result { try Self.readContents(file, permit: permit, byteLimit: byteLimit) }
        }
        try permit.check()
        try Task.checkCancellation()
        if let error {
            if error.domain == NSPOSIXErrorDomain { throw Self.failure(Int32(error.code)) }
            switch CocoaError.Code(rawValue: error.code) {
            case .fileNoSuchFile, .fileReadNoSuchFile: throw LocalFailure.missing
            case .fileReadNoPermission: throw LocalFailure.permission
            default: throw LocalFailure.unavailable
            }
        }
        guard let result else { throw LocalFailure.unavailable }
        return try result.get()
    }

    private static func validate(_ url: URL) throws {
        guard url.isFileURL, [nil, "", "localhost"].contains(url.host()),
            url.path(percentEncoded: true).hasPrefix("/"), !url.path(percentEncoded: false).utf8.contains(0)
        else { throw LocalFailure.notRegular }
    }

    private static func failure(_ code: Int32) -> LocalFailure {
        switch code {
        case ENOENT, ENOTDIR: .missing
        case EACCES, EPERM: .permission
        case ELOOP, EISDIR, ENXIO: .notRegular
        default: .unavailable
        }
    }

    private static func readContents(_ file: URL, permit: SessionPermit, byteLimit: Int) throws
        -> LocalSnapshot
    {
        try validate(file)
        try permit.check()
        try Task.checkCancellation()
        let fd = try file.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw LocalFailure.notRegular }
            let fd = Darwin.open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { throw failure(errno) }
            return fd
        }
        defer { Darwin.close(fd) }
        var initial = stat()
        guard fstat(fd, &initial) == 0 else { throw failure(errno) }
        guard initial.st_mode & S_IFMT == S_IFREG else { throw LocalFailure.notRegular }
        guard initial.st_size >= 0, initial.st_size <= min(byteLimit, SourcePDF.byteLimit) else {
            throw LocalFailure.tooLarge
        }
        var hash = SHA256()
        guard var bytes = try? SnapshotBuffer(count: Int(initial.st_size)) else {
            throw LocalFailure.unavailable
        }
        var buffer = [UInt8](repeating: 0, count: 256 * 1024)
        while true {
            try permit.check()
            try Task.checkCancellation()
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count == -1 && errno == EINTR { continue }
            guard count >= 0 else { throw failure(errno) }
            if count == 0 { break }
            guard bytes.count + count <= initial.st_size else { throw LocalFailure.changed }
            try buffer.withUnsafeBytes { region in
                let chunk = UnsafeRawBufferPointer(rebasing: region.prefix(count))
                hash.update(bufferPointer: chunk)
                try bytes.append(chunk)
            }
        }
        var end = stat()
        guard fstat(fd, &end) == 0 else { throw failure(errno) }
        guard bytes.count == initial.st_size, initial.st_size == end.st_size,
            initial.st_mtimespec.tv_sec == end.st_mtimespec.tv_sec,
            initial.st_mtimespec.tv_nsec == end.st_mtimespec.tv_nsec,
            initial.st_ctimespec.tv_sec == end.st_ctimespec.tv_sec,
            initial.st_ctimespec.tv_nsec == end.st_ctimespec.tv_nsec
        else { throw LocalFailure.changed }
        let source = LocalSource(url: file, digest: Data(hash.finalize()), stamp: FileStamp(end))
        return LocalSnapshot(source: source, bytes: try bytes.finish())
    }
}

package enum FileRetention: Sendable { case temporary, remembered, unavailable }

/// Identity of the remembered file found while opening an explicit selection.
/// A pending retry or replacement review cannot silently switch to a new grant.
package struct SavedFileMatch: Sendable, Equatable {
    package let document: UUID
    package let generation: UUID

    init(_ file: StoredFile) {
        document = file.id
        generation = file.access
    }
}

extension WindowSession {
    @discardableResult
    public func openFile(_ file: URL, using files: LocalFiles) async throws -> ReadingSnapshot {
        try await openSelection(file, using: files, matching: nil).reading
    }

    /// Use the grant the reader just provided. Only a known path and matching
    /// revision can resume an existing record. An identical copy is independent.
    package func openSelection(
        _ file: URL, using files: LocalFiles, matching store: LibraryStore?,
        expecting expected: SavedFileMatch? = nil, identified: @MainActor (SavedFileMatch) -> Void = { _ in }
    ) async throws -> (reading: ReadingSnapshot, retention: FileRetention) {
        let grant = try permit()
        if let store { try grant.require(store.scope) }
        let ticket = try beginOpen()
        let (snapshot, match, fallback) = try await duringOpen(ticket) {
            () async throws -> (LocalSnapshot, (StoredFile, ListingLifetime)?, FileRetention) in
            let snapshot = try await files.read(file, permit: grant)
            guard let store else { return (snapshot, nil, .temporary) }
            do {
                let match = try await store.replacementSource(nil, file: snapshot.source.url, permit: grant)
                return (snapshot, match, .temporary)
            } catch is StorageFailure where store.scope == .ordinary {
                // Storage trouble must not require a reader to import a local PDF.
                return (snapshot, nil, .unavailable)
            }
        }
        try validate(grant)
        if let expected, match.map({ SavedFileMatch($0.0) }) != expected { throw ReadingError.stale }
        guard let store, let (saved, lifetime) = match else {
            var request = OpenPDF(data: snapshot.bytes)
            request.local = snapshot.source
            return (try await open(request, ticket: ticket), fallback)
        }
        try requirePending(ticket)
        try Task.checkCancellation()
        guard lifetime.isCurrent else { throw ReadingError.stale }
        // Forget must withdraw retries even if the digest or saved style
        // prevents this selection from reaching installation.
        identified(SavedFileMatch(saved))
        let request = try saved.opening(snapshot, in: store, restoring: nil)
        return (try await open(request, ticket: ticket), .remembered)
    }
}
