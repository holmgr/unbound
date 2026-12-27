import AppKit
import UnboundFixtures
import XCTest

@MainActor
final class RememberedReadingTests: XCTestCase {
    func testRememberAndResumeInDarkMode() throws { try resume("dark") }
    func testRememberAndResumeInLightMode() throws { try resume("light") }

    func testQuitAfterClosingAWindowKeepsTheLastPage() throws {
        let directory = try ordinaryFolder(["The coast.pdf": ReferenceManual.pdf(.original)])
        let app = XCUIApplication()
        app.launchArguments = ["-appearance", "light", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
        defer { if app.state != .notRunning { app.terminate() } }
        app.open(directory.appending(component: "The coast.pdf"))
        guard app.buttons["file.remember"].waitForExistence(timeout: 6) else {
            return XCTFail("No retention control")
        }
        app.typeKey("s", modifierFlags: .command)
        let confirm = app.buttons["Remember PDF"]
        guard confirm.waitForExistence(timeout: 5) else { return XCTFail("Missing explanation") }
        confirm.click()
        guard app.buttons["file.saved"].waitForExistence(timeout: 6) else {
            return XCTFail("Position missing")
        }
        let page = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND value == %@", "page.current", "2 of 4")
        ).firstMatch
        app.typeKey(.downArrow, modifierFlags: [.option, .command])
        guard page.waitForExistence(timeout: 4) else { return XCTFail("No page turn") }
        app.typeKey("w", modifierFlags: .command)
        app.typeKey("q", modifierFlags: .command)
        guard app.wait(for: .notRunning, timeout: 6) else { return XCTFail("Application did not quit") }
        app.launch()
        let recent = app.buttons["resume.file.0"]
        guard recent.waitForExistence(timeout: 6) else { return XCTFail("Missing recent file") }
        recent.click()
        XCTAssertTrue(page.waitForExistence(timeout: 6))
    }

    func testLocatePDFRenewsAccessThroughTheFilePanel() throws {
        let bytes = ReferenceManual.pdf(.original)
        let directory = try ordinaryFolder(["From the harbor.pdf": bytes])
        let source = directory.appending(component: "From the harbor.pdf")
        let name = "Relocated-" + UUID().uuidString
        let destination = directory.appending(component: name + ".pdf")
        let app = XCUIApplication()
        app.launchArguments = ["-appearance", "dark", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
        defer { if app.state != .notRunning { app.terminate() } }
        app.open(source)
        guard app.buttons["file.remember"].waitForExistence(timeout: 6) else {
            return XCTFail("No retention control")
        }
        app.typeKey("s", modifierFlags: .command)
        let confirm = app.buttons["Remember PDF"]
        guard confirm.waitForExistence(timeout: 5) else { return XCTFail("Missing explanation") }
        confirm.click()
        let saved = app.buttons["file.saved"]
        guard saved.waitForExistence(timeout: 6) else { return XCTFail("Position missing") }
        app.terminate()
        try bytes.write(to: destination, options: .withoutOverwriting)
        try FileManager.default.removeItem(at: source)
        app.launch()
        let recent = app.buttons["resume.file.0"]
        guard recent.waitForExistence(timeout: 6) else { return XCTFail("Missing recent file") }
        recent.click()
        let locate = app.buttons["open.relink"]
        guard locate.waitForExistence(timeout: 6) else { return XCTFail("Missing recovery") }
        locate.click()
        let panel = app.sheets.firstMatch
        guard panel.waitForExistence(timeout: 5) else { return XCTFail("Missing panel") }
        let match = NSPredicate(
            format: "label BEGINSWITH %@ OR value BEGINSWITH %@ OR title BEGINSWITH %@", name, name, name)
        guard panel.textFields.matching(match).firstMatch.waitForExistence(timeout: 6) else {
            return XCTFail("The selected folder is missing the new file")
        }
        app.typeText("Relocated-")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(saved.waitForExistence(timeout: 6))
        XCTAssertTrue(app.textViews["reader.passage"].waitForExistence(timeout: 5))
        XCTAssertFalse(locate.exists)
        XCTAssertEqual(try Data(contentsOf: destination), bytes)
    }

    private func capture(_ view: XCUIElement, _ name: String) throws {
        let attachment = try XCTAttachment(screenshot: view.ordinaryScreenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func resume(_ appearance: String) throws {
        let name = "At the Harbor • A Field Guide to Tides.pdf"
        let bytes = ReferenceManual.pdf(.original)
        let directory = try ordinaryFolder([name: bytes])
        let source = directory.appending(component: name)
        let app = XCUIApplication()
        app.launchArguments = [
            "-appearance", appearance, "-ApplePersistenceIgnoreState", "YES",
            "-readerStyle", "baseline", "-dimOriginal", "NO",
        ]
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
        defer { if app.state != .notRunning { app.terminate() } }
        app.open(source)
        let text = app.textViews["reader.passage"]
        guard text.waitForExistence(timeout: 8) else { return XCTFail("Missing initial reading") }
        let remember = app.buttons["file.remember"]
        guard remember.waitForExistence(timeout: 4) else { return XCTFail("No retention control") }
        app.typeKey("s", modifierFlags: .command)
        let confirm = app.buttons["Remember PDF"]
        guard confirm.waitForExistence(timeout: 4) else { return XCTFail("No explanation") }
        try capture(app.windows.firstMatch, "Remember-" + appearance)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 4))
        XCTAssertTrue(remember.isEnabled)
        remember.click()
        guard confirm.waitForExistence(timeout: 4) else { return XCTFail("No second explanation") }
        confirm.click()
        let saved = app.buttons["file.saved"]
        guard saved.waitForExistence(timeout: 6) else { return XCTFail("Not saved") }
        app.typeKey(.downArrow, modifierFlags: [.option, .command])
        let target = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND value == %@", "page.current", "2 of 4")
        ).firstMatch
        guard target.waitForExistence(timeout: 4) else { return XCTFail("Expected page 2") }
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(app.descendants(matching: .any)["original.pages"].waitForExistence(timeout: 4))
        XCTAssertTrue(saved.waitForExistence(timeout: 4))
        try capture(app.windows.firstMatch, "Saved-" + appearance)
        app.terminate()
        app.launch()
        let recent = app.buttons["resume.file.0"]
        guard recent.waitForExistence(timeout: 6) else { return XCTFail("Missing recent file") }
        try capture(app.windows.firstMatch, "Resume-" + appearance)
        recent.click()
        XCTAssertTrue(target.waitForExistence(timeout: 6))
        XCTAssertTrue(app.descendants(matching: .any)["original.pages"].waitForExistence(timeout: 5))
        XCTAssertTrue(saved.waitForExistence(timeout: 4))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }
}
