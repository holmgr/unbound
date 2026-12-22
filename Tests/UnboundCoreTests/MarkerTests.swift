import Foundation
import Testing
import UnboundFixtures

@Test func probeRecognizesMemoryControlsInPlausiblePersistenceEncodings() throws {
    let token = UUID()
    let check = MarkerCheck(token)
    let encodings: [String.Encoding] = [.utf8, .utf16LittleEndian, .utf16BigEndian]
    for encoding in encodings {
        let marker = try #require(token.uuidString.data(using: encoding))
        let found = check.detects(marker)
        #expect(found)
    }
    for count in 0...2 {
        let prefix = String(repeating: "_", count: count)
        let encoded = Data((prefix + token.uuidString.lowercased() + "/tail").utf8).base64EncodedData()
        let found = check.detects(encoded)
        #expect(found)
    }
    let negative = check.detects(Data(UUID().uuidString.utf8))
    #expect(!negative)
}

@Test func probeReadsAcrossBoundariesWithoutFollowingLinksOutOfItsRoot() throws {
    // Public, fixed positive control used only in this throwaway directory.
    let canary = "11111111-2222-3333-4444-555555555555"
    let check = MarkerCheck(try #require(UUID(uuidString: canary)))
    let manager = FileManager.default
    let base = manager.temporaryDirectory.appending(component: UUID().uuidString)
    let root = base.appending(component: "inside")
    let journal = root.appending(path: "caches/index.sqlite-wal")
    try manager.createDirectory(at: journal.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: base) }
    let outside = base.appending(component: "ignore")
    try Data(canary.utf8).write(to: outside)
    try manager.createSymbolicLink(at: root.appending(component: "outside"), withDestinationURL: outside)
    try Data(repeating: 0, count: 65524).write(to: journal)
    #expect(try !check.detectsFiles(in: root))
    try (Data(repeating: 0, count: 65524) + Data(canary.utf8)).write(to: journal)
    #expect(try check.detectsFiles(in: root))
    #expect(throws: (any Error).self) { try check.detectsFiles(in: outside) }
}

@Test func interruptedTransfersIncludeThePositiveControlInTheirFirstBytes() {
    let token = UUID()
    let check = MarkerCheck(token)
    let guide = ReferenceManual.pdf(.original, sentinel: token)
    let atlas = ScaleManual.illustrated(sentinel: token)
    let shortPrefix = check.detects(guide.prefix(512))
    let networkPrefix = check.detects(atlas.prefix(64))
    let negative = check.detects(ReferenceManual.pdf(.original).prefix(512))
    #expect(shortPrefix && networkPrefix && !negative)
}
