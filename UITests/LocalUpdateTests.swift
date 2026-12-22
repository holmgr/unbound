import AppKit
import UnboundFixtures
import XCTest

@MainActor
final class LocalUpdateTests: XCTestCase {
    func testChangingAFileBetweenLaunchesRequiresAnotherDecision() throws {
        let directory = try ordinaryFolder(["The shore.pdf": ReferenceManual.pdf(.original)])
        let file = directory.appending(component: "The shore.pdf")
        let app = XCUIApplication()
        app.launchArguments = ["-appearance", "light", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
        defer { if app.state != .notRunning { app.terminate() } }
        app.open(file)
        guard app.buttons["file.remember"].waitForExistence(timeout: 8) else {
            return XCTFail("No retention control")
        }
        app.typeKey(.downArrow, modifierFlags: [.option, .command])
        let target = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND value == %@", "page.current", "2 of 4")
        ).firstMatch
        guard target.waitForExistence(timeout: 4) else { return XCTFail("No page turn") }
        app.typeKey("s", modifierFlags: .command)
        let confirm = app.buttons["Remember PDF"]
        guard confirm.waitForExistence(timeout: 5) else { return XCTFail("No explanation") }
        confirm.click()
        guard app.buttons["file.saved"].waitForExistence(timeout: 6) else { return XCTFail("No save") }
        app.terminate()
        try ReferenceManual.pdf(.inserted).write(to: file)
        app.launch()
        let recent = app.buttons["resume.file.0"]
        let accept = app.buttons["saved.accept"]
        for key in [XCUIKeyboardKey.escape, .return] {
            guard recent.waitForExistence(timeout: 6) else { return XCTFail("Missing recent file") }
            recent.click()
            guard accept.waitForExistence(timeout: 6) else { return XCTFail("Missing update decision") }
            XCTAssertFalse(app.textViews["reader.passage"].exists)
            app.typeKey(key, modifierFlags: [])
            XCTAssertTrue(accept.waitForNonExistence(timeout: 4))
        }
        let result = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND value == %@", "page.current", "3 of 5")
        ).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 8))
    }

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
        let deferred = app.buttons["change.deferred"]
        guard deferred.waitForExistence(timeout: 4) else { return XCTFail("No deferred update") }
        XCTAssertTrue(deferred.isEnabled)
        app.menuBars.menuBarItems["File"].click()
        let check = app.menuItems["Check for Changes"]
        guard check.waitForExistence(timeout: 4) else { return XCTFail("Missing refresh command") }
        XCTAssertTrue(check.isEnabled)
        let update = app.menuItems["View Update"]
        guard update.waitForExistence(timeout: 4) else { return XCTFail("Missing File menu command") }
        XCTAssertTrue(update.isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey("r", modifierFlags: [.shift, .command])
        let after = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND value == %@", "page.current", "3 of 5")
        ).firstMatch
        XCTAssertTrue(after.waitForExistence(timeout: 8))
        XCTAssertFalse(later.exists)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }
}
