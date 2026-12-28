import AppKit
import UnboundFixtures
import XCTest

@MainActor
final class BookmarkTests: XCTestCase {
    func testQuickAddsKeepReadingAndTheToolbarOpensTheList() throws {
        let directory = try ordinaryFolder(["Coast.pdf": ReferenceManual.pdf(.original)])
        let app = XCUIApplication()
        app.launchArguments = ["-appearance", "dark", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
        defer { if app.state != .notRunning { app.terminate() } }
        app.open(directory.appending(component: "Coast.pdf"))
        guard app.buttons["file.remember"].waitForExistence(timeout: 8) else {
            return XCTFail("No ordinary PDF")
        }
        app.typeKey("s", modifierFlags: .command)
        let remember = app.buttons["Remember PDF"]
        guard remember.waitForExistence(timeout: 4) else { return XCTFail("Missing consent") }
        app.typeKey(.return, modifierFlags: [])
        guard remember.waitForNonExistence(timeout: 4) else {
            return XCTFail("Remember PDF did not dismiss")
        }
        guard app.buttons["file.saved"].waitForExistence(timeout: 6) else { return XCTFail("Not saved") }
        app.typeKey("d", modifierFlags: .command)
        let feedback = app.staticTexts["bookmarks.feedback"]
        XCTAssertTrue(feedback.waitForExistence(timeout: 4))
        XCTAssertTrue(app.textViews["reader.passage"].exists)
        XCTAssertFalse(app.buttons["bookmarks.done"].exists)
        let page = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND value == %@", "page.current", "2 of 4")
        ).firstMatch
        app.typeKey(.downArrow, modifierFlags: [.command, .option])
        guard page.waitForExistence(timeout: 4) else { return XCTFail("No page turn") }
        XCTAssertTrue(feedback.waitForNonExistence(timeout: 5))
        app.typeKey("d", modifierFlags: .command)
        guard feedback.waitForExistence(timeout: 4) else { return XCTFail("No add feedback") }
        app.buttons["toolbar.bookmarks"].click()
        let older = app.buttons["bookmarks.visit.1"]
        guard older.waitForExistence(timeout: 5) else { return XCTFail("Missing earlier bookmark") }
        XCTAssertTrue(older.label.contains("Page 1"))
        XCTAssertTrue(app.buttons["bookmarks.visit.0"].label.contains("Page 2"))
        app.typeKey(.downArrow, modifierFlags: [])
        for key in [XCUIKeyboardKey.return, .escape] {
            app.typeKey(.delete, modifierFlags: [])
            let target = app.staticTexts["bookmarks.target"]
            guard target.waitForExistence(timeout: 4) else { return XCTFail("No removal target") }
            XCTAssertTrue((target.value as? String)?.contains("Page 1") == true)
            app.typeKey(key, modifierFlags: [])
            guard older.waitForExistence(timeout: 4) else { return XCTFail("Lost the selected bookmark") }
        }
        app.typeKey(.return, modifierFlags: [])
        let first = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND value == %@", "page.current", "1 of 4")
        ).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
    }

    func testBookmarkRoundTripByKeyboard() throws {
        let bytes = ReferenceManual.pdf(.original)
        let directory = try ordinaryFolder(["Coast.pdf": bytes])
        let source = directory.appending(component: "Coast.pdf")
        let app = XCUIApplication()
        app.launchArguments = ["-appearance", "light", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
        defer { if app.state != .notRunning { app.terminate() } }
        app.open(source)

        func atPage(_ page: Int) -> Bool {
            app.staticTexts.matching(
                NSPredicate(format: "identifier == %@ AND value == %@", "page.current", "\(page) of 4")
            ).firstMatch.waitForExistence(timeout: 5)
        }

        let go = app.menuBars.menuBarItems["Go"]
        let passage = app.textViews["reader.passage"]
        guard passage.waitForExistence(timeout: 8) else { return XCTFail("No ordinary reader") }
        XCTAssertTrue(go.menuItems["Add Bookmark"].isEnabled)
        XCTAssertTrue(app.buttons["toolbar.bookmarks"].exists)
        app.typeKey(.downArrow, modifierFlags: [.command, .option])
        guard atPage(2) else { return XCTFail("No second page") }
        app.typeKey("d", modifierFlags: .command)
        let remember = app.buttons["bookmarks.remember"]
        guard remember.waitForExistence(timeout: 5) else { return XCTFail("Missing file consent") }
        XCTAssertFalse(go.menuItems["Add Bookmark"].isEnabled)
        XCTAssertFalse(passage.exists)
        app.typeKey(.return, modifierFlags: [])
        let row = app.buttons["bookmarks.visit.0"]
        guard row.waitForExistence(timeout: 6) else { return XCTFail("Missing saved position") }
        XCTAssertTrue(row.label.contains("Page 2"))
        app.typeKey(.escape, modifierFlags: [])
        guard passage.waitForExistence(timeout: 5) else { return XCTFail("Panel remained open") }
        // Command-Up acts on the native reader only if it got keyboard focus back.
        app.typeKey(.upArrow, modifierFlags: .command)
        guard atPage(1) else { return XCTFail("Reader did not recover focus") }
        app.typeKey("b", modifierFlags: [.command, .shift])
        guard row.waitForExistence(timeout: 5) else { return XCTFail("Missing bookmark list") }
        app.typeKey(.return, modifierFlags: [])
        guard atPage(2) else { return XCTFail("Return did not visit the bookmark") }
        app.typeKey("b", modifierFlags: [.command, .shift])
        guard row.waitForExistence(timeout: 5) else { return XCTFail("Missing saved bookmark") }
        app.typeKey(.delete, modifierFlags: [])
        let confirm = app.buttons["bookmarks.confirm"]
        guard confirm.waitForExistence(timeout: 4) else { return XCTFail("Missing confirmation") }
        app.typeKey(.return, modifierFlags: [])
        guard row.waitForExistence(timeout: 4) else { return XCTFail("Return must cancel") }
        app.typeKey(.delete, modifierFlags: [])
        guard confirm.waitForExistence(timeout: 4) else { return XCTFail("Lost list selection") }
        app.typeKey(.escape, modifierFlags: [])
        guard row.waitForExistence(timeout: 4) else { return XCTFail("Cancel lost the bookmark") }
        app.typeKey(.delete, modifierFlags: [])
        guard confirm.waitForExistence(timeout: 4) else { return XCTFail("Lost list selection") }
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["bookmarks.empty"].waitForExistence(timeout: 5))
        XCTAssertFalse(row.exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(passage.waitForExistence(timeout: 5))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }
}
