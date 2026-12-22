import AppKit
import UnboundFixtures
import XCTest

@MainActor
final class ForgetFileTests: XCTestCase {
    func testCancelAndConfirmForgettingAFileNeverEditsThePDF() throws {
        let bytes = ReferenceManual.pdf(.original)
        let directory = try ordinaryFolder(["The shore.pdf": bytes])
        let source = directory.appending(component: "The shore.pdf")
        let app = XCUIApplication()
        app.launchArguments = ["-appearance", "dark", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
        defer { if app.state != .notRunning { app.terminate() } }
        app.open(source)
        guard app.buttons["file.remember"].waitForExistence(timeout: 8) else {
            return XCTFail("Missing retention control")
        }
        app.typeKey("s", modifierFlags: .command)
        let remember = app.buttons["Remember PDF"]
        guard remember.waitForExistence(timeout: 4) else { return XCTFail("No explanation") }
        remember.click()
        let saved = app.buttons["file.saved"]
        guard saved.waitForExistence(timeout: 6) else { return XCTFail("File not remembered") }
        saved.click()
        let forget = app.buttons["file.forget"]
        guard forget.waitForExistence(timeout: 4) else { return XCTFail("No removal command") }
        forget.click()
        let confirm = app.buttons["forget.confirm"]
        guard confirm.waitForExistence(timeout: 4) else { return XCTFail("No confirmation") }
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 4))
        XCTAssertTrue(saved.exists)
        app.menuBars.menuBarItems["File"].click()
        app.menuItems["Forget This PDF…"].click()
        guard confirm.waitForExistence(timeout: 4) else { return XCTFail("No second confirmation") }
        confirm.click()
        XCTAssertTrue(app.buttons["welcome.open"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["resume.file.0"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["welcome.open"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["resume.file.0"].exists)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }
}
