import AppKit
import UnboundFixtures
import XCTest

@MainActor
final class LocalUpdateTests: XCTestCase {
    func testDeferAndAcceptAReplacementFromTheKeyboard() throws {
        let directory = try ordinaryFolder(["The shore.pdf": ReferenceManual.pdf(.original)])
        let file = directory.appending(component: "The shore.pdf")
        let app = XCUIApplication()
        app.launchArguments = [
            "-appearance", "dark", "-ApplePersistenceIgnoreState", "YES", "-readerStyle", "baseline",
        ]
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
        defer { if app.state != .notRunning { app.terminate() } }
        app.open(file)
        guard app.textViews["reader.passage"].waitForExistence(timeout: 8) else {
            return XCTFail("No Reader")
        }
        app.typeKey(.downArrow, modifierFlags: [.option, .command])
        let prior = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND value == %@", "page.current", "2 of 4")
        ).firstMatch
        guard prior.waitForExistence(timeout: 4) else { return XCTFail("Missing initial position") }
        let bytes = ReferenceManual.pdf(.inserted)
        var failure: NSError?
        var written: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &failure) {
            location in
            written = Result { try bytes.write(to: location, options: .atomic) }
        }
        if let failure { throw failure }
        try XCTUnwrap(written).get()
        let later = app.buttons["change.later"]
        guard later.waitForExistence(timeout: 8) else { return XCTFail("No update offer") }
        XCTAssertTrue(prior.exists)
        later.click()
        XCTAssertTrue(later.waitForNonExistence(timeout: 4))
        XCTAssertTrue(prior.exists)
        app.typeKey("r", modifierFlags: [.shift, .command])
        let after = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND value == %@", "page.current", "3 of 5")
        ).firstMatch
        XCTAssertTrue(after.waitForExistence(timeout: 8))
        XCTAssertFalse(later.exists)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }
}
