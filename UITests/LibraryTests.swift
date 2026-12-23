import AppKit
import UnboundFixtures
import XCTest

@MainActor
final class LibraryTests: XCTestCase {
    func testEmptyLibraryExplainsHowToSaveInBothAppearances() throws {
        for name in ["light", "dark"] {
            let directory = try ordinaryFolder([:])
            let app = XCUIApplication()
            app.launchArguments = ["-appearance", name, "-ApplePersistenceIgnoreState", "YES"]
            app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
            defer { if app.state != .notRunning { app.terminate() } }
            app.launch()
            guard app.buttons["welcome.open"].waitForExistence(timeout: 6) else {
                return XCTFail("No welcome view")
            }
            app.typeKey("l", modifierFlags: [.command, .option])
            let heading = app.staticTexts["library.empty"]
            guard heading.waitForExistence(timeout: 5) else { return XCTFail("Missing empty state") }
            try assertTextContrast(heading)
            let detail = app.staticTexts[
                "Open a PDF link or choose Remember This PDF while reading a local file."]
            try assertTextContrast(detail)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(app.buttons["welcome.open"].waitForExistence(timeout: 4))
        }
    }

    func testFileMenuReopensTheRememberedDocumentAfterRelaunch() throws {
        let name = "Harbor tables.pdf"
        let directory = try ordinaryFolder([name: ReferenceManual.pdf(.original)])
        let app = XCUIApplication()
        app.launchArguments = ["-appearance", "light", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
        defer { if app.state != .notRunning { app.terminate() } }
        app.open(directory.appending(component: name))
        let text = app.textViews["reader.passage"]
        guard text.waitForExistence(timeout: 8) else { return XCTFail("Missing initial reading") }
        app.typeKey("s", modifierFlags: .command)
        let remember = app.buttons["Remember PDF"]
        guard remember.waitForExistence(timeout: 4) else { return XCTFail("Missing explanation") }
        remember.click()
        let saved = app.buttons["file.saved"]
        guard saved.waitForExistence(timeout: 6) else { return XCTFail("PDF not saved") }
        app.terminate()
        app.launch()
        guard app.buttons["resume.file.0"].waitForExistence(timeout: 6) else {
            return XCTFail("No recent PDF")
        }
        app.menuBars.menuBarItems["File"].click()
        let recent = app.menuItems["Open Recent"]
        guard recent.isEnabled else { return XCTFail("Open Recent unavailable") }
        recent.hover()
        let choice = app.menuItems[name]
        guard choice.waitForExistence(timeout: 4) else { return XCTFail("Missing recent menu action") }
        choice.click()
        XCTAssertTrue(text.waitForExistence(timeout: 6))
        XCTAssertTrue(saved.waitForExistence(timeout: 4))
    }

    func testLibraryCoversCurrentReadingAndReopensTheSavedPDF() throws {
        let bytes = ReferenceManual.pdf(.original)
        let name = "Harbor charts.pdf"
        let directory = try ordinaryFolder([name: bytes])
        let source = directory.appending(component: name)
        let app = XCUIApplication()
        app.launchArguments = ["-appearance", "dark", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
        defer { if app.state != .notRunning { app.terminate() } }
        app.open(source)
        let text = app.textViews["reader.passage"]
        guard text.waitForExistence(timeout: 8) else { return XCTFail("Missing initial reading") }
        app.typeKey("s", modifierFlags: .command)
        let remember = app.buttons["Remember PDF"]
        guard remember.waitForExistence(timeout: 4) else { return XCTFail("Missing explanation") }
        remember.click()
        let saved = app.buttons["file.saved"]
        guard saved.waitForExistence(timeout: 6) else { return XCTFail("PDF not saved") }
        app.typeKey("l", modifierFlags: [.command, .option])
        let row = app.buttons["library.open.0"]
        guard row.waitForExistence(timeout: 6) else { return XCTFail("Missing library row") }
        XCTAssertEqual(row.label, name)
        XCTAssertTrue(app.buttons["library.forget.0"].exists)
        XCTAssertFalse(saved.exists)
        XCTAssertFalse(text.exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(row.waitForNonExistence(timeout: 4))
        XCTAssertTrue(text.waitForExistence(timeout: 4))
        app.terminate()
        app.launch()
        let show = app.buttons["resume.all"]
        guard show.waitForExistence(timeout: 6) else { return XCTFail("Missing library control") }
        try assertTextContrast(show)
        show.click()
        guard row.waitForExistence(timeout: 6) else { return XCTFail("Missing file after launch") }
        row.click()
        XCTAssertTrue(text.waitForExistence(timeout: 6))
        XCTAssertTrue(saved.waitForExistence(timeout: 4))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }
}
