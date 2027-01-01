import AppKit
import XCTest

/// Never submit a public address from a system UI test. Synthetic loopback
/// transfers run through the same command in the hosted reader tests.
final class LinkEntryTests: XCTestCase {
    @MainActor
    func testAddressCommandsAreAvailableFromWelcome() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-appearance", "light", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        defer { app.terminate() }
        let welcome = app.buttons["welcome.link"]
        guard welcome.waitForExistence(timeout: 8) else { return XCTFail("Missing Open URL") }
        let file = app.menuBars.menuBarItems["File"]
        XCTAssertTrue(file.menuItems["Open URL in Private Window…"].isEnabled)
        XCTAssertTrue(file.menuItems["Open in Private Window…"].isEnabled)
        let ordinary = file.menuItems["Open URL…"]
        XCTAssertTrue(ordinary.isEnabled)
        file.click()
        ordinary.click()
        let field = app.textFields["link.address"]
        guard field.waitForExistence(timeout: 5) else { return XCTFail("Expected address entry") }
        XCTAssertFalse(file.menuItems["Open URL…"].isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(welcome.waitForExistence(timeout: 4))
        XCTAssertTrue(file.menuItems["Open URL…"].isEnabled)
    }

    @MainActor
    func testAddressPanelAccessibility() throws {
        for name in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-appearance", name, "-ApplePersistenceIgnoreState", "YES"]
            app.launch()
            defer { app.terminate() }
            let welcome = app.buttons["welcome.link"]
            guard welcome.waitForExistence(timeout: 8) else { return XCTFail("Missing Open URL") }
            welcome.click()
            let panel = app.windows.firstMatch.groups["link.panel"]
            guard panel.textFields["link.address"].waitForExistence(timeout: 5) else {
                return XCTFail("Missing link field")
            }
            XCTAssertEqual(panel.label, "Open URL")
            XCTAssertEqual(panel.textFields.count, 1)
            XCTAssertTrue(panel.textFields["link.address"].isHittable)
            XCTAssertFalse(welcome.exists)
            try app.windows.firstMatch.requirePrimaryDisplay()
            try app.performAccessibilityAudit()
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(panel.waitForNonExistence(timeout: 4))
        }
    }

    @MainActor
    func testOpenURLShortcutAndValidationInLightMode() throws {
        try enterAddress("light")
    }

    @MainActor
    func testOpenURLShortcutAndValidationInDarkMode() throws {
        try enterAddress("dark")
    }

    @MainActor
    private func enterAddress(_ name: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-appearance", name, "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        defer { app.terminate() }
        let welcome = app.buttons["welcome.link"]
        guard welcome.waitForExistence(timeout: 8) else { return XCTFail("Missing Open URL") }
        XCTAssertEqual(welcome.label, "Open URL…")
        app.typeKey("o", modifierFlags: [.command, .shift])
        let panel = app.windows.firstMatch.groups["link.panel"]
        let field = panel.textFields["link.address"]
        guard field.waitForExistence(timeout: 5) else { return XCTFail("Missing link field") }
        XCTAssertEqual(field.label, "PDF address")
        XCTAssertFalse(panel.buttons["link.submit"].isEnabled)
        // The empty state exposes both hints before validation replaces the publisher text.
        for id in ["link.instructions", "link.publisherHint", "link.schedule", "link.storageHint"] {
            let run = panel.staticTexts[id]
            XCTAssertTrue(run.exists)
            let sample = try assertTextContrast(run)
            print("Link contrast \(name) \(id) \(sample.scale)x \(sample.ratio)")
        }
        // Targeting the field makes XCTest require keyboard focus without clicking
        // to repair it. Keep unexpected field contents out of assertion messages.
        let insecure = "http://manuals.example.com/book"
        field.typeText(insecure)
        guard field.value as? String == insecure else { return XCTFail("Incorrect initial address input") }
        field.typeKey(.return, modifierFlags: [])
        let error = panel.staticTexts["link.error"]
        guard error.waitForExistence(timeout: 4) else { return XCTFail("Missing HTTPS guidance") }
        XCTAssertEqual(error.label, "Address error")
        XCTAssertEqual(error.value as? String, "Use a secure link beginning with https://")
        try assertTextContrast(error)
        let secure = "https://manuals.example.com/book"
        field.typeKey("a", modifierFlags: .command)
        field.typeText(secure)
        // Charge the input check to the existing four-second publisher budget.
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        guard field.value as? String == secure else { return XCTFail("Incorrect replacement address input") }
        let publisher = panel.staticTexts["link.host"]
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else { return XCTFail("Address inspection exhausted the publisher deadline") }
        guard publisher.waitForExistence(timeout: remaining) else { return XCTFail("Missing publisher") }
        XCTAssertTrue(field.value as? String == secure, "Address changed during publisher preview")
        XCTAssertEqual(publisher.label, "Publisher")
        XCTAssertEqual(publisher.value as? String, "manuals.example.com")
        XCTAssertFalse(error.exists)
        try assertTextContrast(publisher)
        let permission = panel.checkBoxes["link.automatic"]
        XCTAssertTrue(try XCTUnwrap(permission.value as? Int) == 1)
        let disclosure = panel.staticTexts["link.schedule"]
        XCTAssertEqual(disclosure.label, "Update schedule")
        XCTAssertEqual(
            disclosure.value as? String,
            "For new links, Unbound contacts the publisher on open and about once a day while the app is running."
        )
        try assertTextContrast(disclosure)
        let capture = try XCTAttachment(screenshot: panel.ordinaryScreenshot())
        capture.name = "LinkEntry-\(name)"
        capture.lifetime = .keepAlways
        add(capture)
        permission.click()
        XCTAssertTrue(try XCTUnwrap(permission.value as? Int) == 0)
        XCTAssertEqual(disclosure.label, "Update schedule")
        XCTAssertEqual(
            disclosure.value as? String, "For new links, check manually with Check for Changes (⌘R).")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(panel.waitForNonExistence(timeout: 4))
        XCTAssertTrue(welcome.isEnabled)
        welcome.click()
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        XCTAssertTrue(field.value as? String == "", "Reopened address field was not empty")
        panel.buttons["link.cancel"].click()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 4))
    }
}
