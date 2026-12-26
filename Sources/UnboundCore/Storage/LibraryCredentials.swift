import CryptoKit
import Foundation

extension LibraryStore {
    func credentialLease() throws -> PrivateLibraryLease {
        try PrivateLibraryLease(files, exclusive: false)
    }

    /// A missing credential never authorizes replacing a lost key. Even an unknown
    /// entry or an interrupted write is a reason to stop and offer recovery.
    func enrollIfEmpty(_ enroll: @Sendable () async throws -> Void) async throws {
        guard scope == .protected else { throw ReadingError.restricted }
        try Task.checkCancellation()
        let lease = try DirectoryLease(files, exclusive: true)
        defer { withExtendedLifetime(lease) {} }
        let items = try FileManager.default.contentsOfDirectory(atPath: files.directory.path)
        guard items.isEmpty else { throw ReadingError.authenticationFailed }
        try Task.checkCancellation()
        try await enroll()
    }

    /// Check the encrypted catalog proof before an authenticated session becomes usable.
    func validateKey(_ key: SymmetricKey) throws {
        guard scope == .protected else { throw ReadingError.restricted }
        guard key.bitCount == 256 else { throw ReadingError.authenticationFailed }
        try Task.checkCancellation()
        let lease = try DirectoryLease(files, exclusive: false)
        defer { withExtendedLifetime(lease) {} }
        let grant = SessionPermit(key: key)
        defer { grant.revoke() }
        try CatalogDatabase.transaction(files, .read, permit: grant) { _ in }
    }
}
