import AppKit
import UnboundFixtures
import XCTest

@MainActor
final class FileEventTests: XCTestCase {
    func testOpeningAFileFromOutsideTheApp() throws {
        let directory = try ordinaryFolder([
            "Tides and light.pdf": ReferenceManual.pdf(.original),
            "Truncated.pdf": Data("%PDF".utf8),
        ])
        let app = XCUIApplication()
        app.launchArguments = ["-appearance", "dark", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
        defer { if app.state != .notRunning { app.terminate() } }
        app.open(directory.appending(component: "Tides and light.pdf"))
        let text = app.textViews["reader.passage"]
        guard text.waitForExistence(timeout: 8) else { return XCTFail("Missing Reader") }
        XCTAssertEqual(app.windows.count, 1)
        XCTAssertTrue((text.value as? String)?.contains("A Field Guide to Tides") == true)
        XCTAssertFalse(app.sheets.firstMatch.exists)
        app.terminate()
        app.open(directory.appending(component: "Truncated.pdf"))
        XCTAssertTrue(app.buttons["open.retry"].waitForExistence(timeout: 8))
        XCTAssertFalse(text.exists)
    }
}
