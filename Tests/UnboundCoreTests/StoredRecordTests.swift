import CryptoKit
import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@MainActor
final class StorageOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@Test @MainActor
func protectedStorageBindsEachRecordToItsRoleAndObject() async throws {
    let credentials = StorageOwner()
    let owner = WindowSession(scope: .protected, authenticator: credentials)
    let peer = WindowSession(scope: .protected, authenticator: credentials)
    let unrelated = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await owner.unlock()
    try await peer.unlock()
    try await unrelated.unlock()
    let marker = UUID()
    let probe = MarkerCheck(marker)
    let message = Data(marker.uuidString.utf8)
    let id = UUID()
    let grant = try owner.permit()
    for purpose in [
        StoredRecord.library, .catalog(id), .local(id), .recovery(id), .chunk(id, 0), .end(id, 1),
    ] {
        let sealed = try grant.encode(message, for: purpose, in: .protected)
        let again = try grant.encode(message, for: purpose, in: .protected)
        let hidden = !probe.detects(sealed)
        let distinct = sealed != again
        #expect(hidden && distinct)
        let opened = try peer.permit().decode(sealed, for: purpose, in: .protected) == message
        #expect(opened)
    }
    let body = try grant.encode(Data("control".utf8), for: .chunk(id, 2), in: .protected)
    for wrong in [
        StoredRecord.library, .chunk(id, 1), .chunk(UUID(), 2), .end(id, 2), .recovery(id), .catalog(id),
        .local(id),
    ] {
        #expect(throws: StorageFailure.corrupt) { try grant.decode(body, for: wrong, in: .protected) }
    }
    #expect(throws: StorageFailure.corrupt) {
        try unrelated.permit().decode(body, for: .chunk(id, 2), in: .protected)
    }
    #expect(throws: StorageFailure.corrupt) {
        try grant.decode(body.dropLast(), for: .chunk(id, 2), in: .protected)
    }
    owner.lock()
    #expect(throws: ReadingError.stale) { try grant.decode(body, for: .chunk(id, 2), in: .protected) }
    #expect(throws: ReadingError.stale) { try grant.encode(Data(), for: .catalog(id), in: .ordinary) }
    _ = try peer.permit().decode(body, for: .chunk(id, 2), in: .protected)
}

@Test @MainActor
func storageNeverFallsBackToAnOrdinaryWrite() async throws {
    let privateWindow = WindowSession(scope: .protected, authenticator: StorageOwner())
    let ordinary = WindowSession(scope: .ordinary)
    try await privateWindow.unlock()
    let plain = try ordinary.permit()
    let protected = try privateWindow.permit()
    let record = StoredRecord.catalog(UUID())
    let input = Data("control".utf8)
    #expect(try plain.encode(input, for: record, in: .ordinary) == input)
    for (grant, scope) in [(plain, Protection.protected), (protected, .ordinary)] {
        #expect(throws: ReadingError.restricted) { try grant.require(scope) }
        #expect(throws: ReadingError.restricted) { try grant.encode(input, for: record, in: scope) }
        #expect(throws: ReadingError.restricted) { try grant.decode(input, for: record, in: scope) }
    }
}
