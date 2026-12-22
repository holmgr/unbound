import Foundation
import Testing

@testable import UnboundCore

@Test
func snapshotAssemblyRequiresExactByteCountsAndRejectsOversizeWrites() throws {
    #expect(throws: SnapshotBuffer.Failure.invalidSize) { try SnapshotBuffer(count: -1) }
    #expect(throws: SnapshotBuffer.Failure.invalidSize) { try SnapshotBuffer(count: SourcePDF.byteLimit + 1) }
    #expect(try SnapshotBuffer(count: 0).finish().isEmpty)
    var buffer = try SnapshotBuffer(count: 4)
    try Data([1, 2, 3]).withUnsafeBytes { try buffer.append($0) }
    #expect(throws: SnapshotBuffer.Failure.incomplete) { try buffer.finish() }
    #expect(throws: SnapshotBuffer.Failure.invalidSize) {
        try Data([4, 5]).withUnsafeBytes { try buffer.append($0) }
    }
    try Data([6]).withUnsafeBytes { try buffer.append($0) }
    #expect(try buffer.finish() == Data([1, 2, 3, 6]))
}

@Test
func largeSnapshotsKeepTheirBytesIndependentThroughHandoffAndRelease() throws {
    let source = Data((0..<65536).map { UInt8(truncatingIfNeeded: $0) })
    let count = source.count * 32
    let retained: Data
    do {
        var buffer = try SnapshotBuffer(count: count)
        try source.withUnsafeBytes { chunk in
            for _ in 0..<32 { try buffer.append(chunk) }
        }
        retained = try buffer.finish()
    }
    try #require(retained.count == count)
    for position in stride(from: 0, to: count, by: source.count) {
        let intact = retained[position..<(position + source.count)] == source
        #expect(intact)
    }
    var changed = retained
    changed[0] = 45
    #expect(retained[0] == 0)
}
