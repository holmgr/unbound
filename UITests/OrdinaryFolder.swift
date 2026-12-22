import Foundation
import PDFKit
import UnboundFixtures
import XCTest

extension XCTestCase {
    /// Place only synthetic ordinary inputs in the scope of each panel test.
    @MainActor
    func ordinaryFolder(_ documents: [String: Data]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        for (name, data) in documents {
            let item = folder.appending(component: name)
            try data.write(to: item, options: .withoutOverwriting)
        }
        return folder
    }
}

final class FixtureTests: XCTestCase {
    @MainActor
    func testOrdinaryManualIsAvailableOnlyInTheFreshFolder() throws {
        let directory = try ordinaryFolder(["Guide.pdf": ReferenceManual.pdf(.original)])
        let items = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)
        XCTAssertEqual(items.count, 1)
        let document = try XCTUnwrap(PDFDocument(url: XCTUnwrap(items.first)))
        XCTAssertEqual(document.pageCount, 4)
    }
}
