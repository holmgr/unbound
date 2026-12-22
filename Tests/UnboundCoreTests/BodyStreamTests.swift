import CryptoKit
import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

private func open(_ input: Data, receipt: BodyReceipt, grant: SessionPermit) throws -> Data {
    var data = input[...]
    return try receipt.open(permit: grant) { count in
        let part = data.prefix(count)
        data = data.dropFirst(part.count)
        return Data(part)
    }
}

@Test @MainActor
func firstByteIsSealedAndReadingRequiresCompleteOrderedFrames() async throws {
    let source = StorageOwner()
    let owner = WindowSession(scope: .protected, authenticator: source)
    try await owner.unlock()
    let grant = try owner.permit()
    let token = UUID()
    let check = MarkerCheck(token)
    let manual = ReferenceManual.pdf(.original, sentinel: token)
    let bytes = manual + Data(repeating: 1, count: BodyStream.chunkSize * 2)
    var stream = BodyStream(scope: .protected, limit: bytes.count)
    var frames: [Data] = []
    try stream.append(manual, permit: grant) { frames.append($0) }
    try #require(frames.count == 1)
    let hidden = !check.detects(frames[0])
    #expect(hidden)
    try stream.append(bytes.dropFirst(manual.count), permit: grant) { frames.append($0) }
    let receipt = try stream.finish(permit: grant) { frames.append($0) }
    try #require(frames.count == 4)
    #expect(receipt.byteCount == bytes.count)
    #expect(receipt.digest == Data(SHA256.hash(data: bytes)))
    let body = frames.reduce(Data(), +)
    let intact = try open(body, receipt: receipt, grant: grant) == bytes
    #expect(intact)
    func joined(_ indices: [Int]) -> Data {
        indices.reduce(into: Data()) { $0.append(frames[$1]) }
    }
    let invalid: [Data] = [
        Data(body.dropLast()), body + Data([0]), Data(body.dropFirst(1)),
        joined([1, 0, 2, 3]),
        joined([0, 1, 1, 3]),
        joined([0, 1, 2]),
        Data([255, 255, 255, 255]) + Data(body.dropFirst(4)),
    ]
    for bad in invalid {
        #expect(throws: StorageFailure.corrupt) { try open(bad, receipt: receipt, grant: grant) }
    }
    #expect(throws: StorageFailure.conflict) { try stream.append(Data([1]), permit: grant) { _ in } }
    #expect(throws: StorageFailure.conflict) { try stream.finish(permit: grant) { _ in } }
    owner.lock()
    #expect(throws: ReadingError.stale) { try open(body, receipt: receipt, grant: grant) }
}

@Test @MainActor
func partialFailureRevocationAndSizeLimitsStopTheStream() async throws {
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await owner.unlock()
    let grant = try owner.permit()
    var limited = BodyStream(scope: .protected, limit: 3)
    var writes = 0
    #expect(throws: StorageFailure.tooLarge) {
        try limited.append(Data([1, 2, 3, 4]), permit: grant) { _ in writes += 1 }
    }
    #expect(writes == 0)
    var interrupted = BodyStream(scope: .protected, limit: 96)
    #expect(throws: StorageFailure.outOfSpace) {
        try interrupted.append(Data([1]), permit: grant) { _ in throw StorageFailure.outOfSpace }
    }
    #expect(throws: StorageFailure.conflict) { try interrupted.finish(permit: grant) { _ in } }
    var stream = BodyStream(scope: .protected, limit: SourcePDF.byteLimit)
    var count = 0
    #expect(throws: ReadingError.stale) {
        try stream.append(Data(repeating: 2, count: BodyStream.chunkSize + 1), permit: grant) { _ in
            count += 1
            owner.lock()
        }
    }
    #expect(count == 1)
    #expect(throws: ReadingError.stale) { try stream.finish(permit: grant) { _ in } }
}

@Test @MainActor
func ordinaryStreamsAlsoVerifyContentAndRejectCancellation() async throws {
    let owner = WindowSession(scope: .ordinary)
    let grant = try owner.permit()
    var stream = BodyStream(scope: .ordinary, limit: 10)
    var data = Data()
    try stream.append(Data([1, 2, 3]), permit: grant) { data.append($0) }
    let receipt = try stream.finish(permit: grant) { data.append($0) }
    #expect(try open(data, receipt: receipt, grant: grant) == Data([1, 2, 3]))
    try #require(data.count > 5)
    data[5] = 4
    #expect(throws: StorageFailure.corrupt) { try open(data, receipt: receipt, grant: grant) }
    let cancelled = Task { @MainActor in
        var operation = BodyStream(scope: .ordinary, limit: 300)
        try operation.append(Data([1]), permit: grant) { _ in }
    }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    owner.close()
}
