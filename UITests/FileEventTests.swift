import AppKit
import UnboundFixtures
import XCTest

@MainActor
final class FileEventTests: XCTestCase {
    func testOpeningAWebLocationReviewsTheHostWithoutConnecting() throws {
        let directory = try ordinaryFolder([:])
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Review", withExtension: "webloc"))
        let app = XCUIApplication()
        app.launchArguments = ["-appearance", "light", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
        defer { if app.state != .notRunning { app.terminate() } }
        app.open(file)
        let panel = app.groups["link.panel"]
        let host = panel.staticTexts["link.host"]
        guard host.waitForExistence(timeout: 8) else { return XCTFail("Missing address preview") }
        XCTAssertEqual(app.windows.count, 1)
        XCTAssertEqual(host.value as? String, "manuals.example.com")
        XCTAssertEqual(
            panel.textFields["link.address"].value as? String, "https://manuals.example.com/current")
        XCTAssertFalse(app.buttons["open.cancel"].exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.buttons["welcome.link"].waitForExistence(timeout: 5))
    }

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

extension FileEventTests {
    func testOpeningMultiplePDFsKeepsTheExistingReader() async throws {
        let directory = try ordinaryFolder([
            "First.pdf": ReferenceManual.pdf(.original),
            "Second.pdf": ReferenceManual.pdf(.inserted),
            "Third.pdf": ReferenceManual.pdf(.deleted),
        ])
        let app = XCUIApplication()
        app.launchArguments = ["-appearance", "light", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
        defer { if app.state != .notRunning { app.terminate() } }
        app.open(directory.appending(component: "First.pdf"))
        let views = app.textViews.matching(identifier: "reader.passage")
        guard views.firstMatch.waitForExistence(timeout: 8) else { return XCTFail("Missing first PDF") }
        let fixtures = NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.holmgr.Unbound.UIFixture")
        guard fixtures.count == 1, let target = fixtures.first, let path = target.bundleURL
        else { return XCTFail("Expected isolated test app") }
        let options = NSWorkspace.OpenConfiguration()
        options.addsToRecentItems = false
        options.promptsUserIfNeeded = false
        let sent = try await NSWorkspace.shared.open(
            ["Second.pdf", "Third.pdf"].map { directory.appending(component: $0) },
            withApplicationAt: path, configuration: options)
        XCTAssertEqual(sent.processIdentifier, target.processIdentifier)
        XCTAssertTrue(views.element(boundBy: 2).waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts.matching(identifier: "welcome.title").count, 0)
        XCTAssertEqual(views.count, 3)
        XCTAssertEqual(app.windows.count, 3)
        for name in ["First.pdf", "Second.pdf", "Third.pdf"] {
            XCTAssertEqual(app.windows.matching(NSPredicate(format: "title == %@", name)).count, 1)
            XCTAssertTrue(app.windows[name].textViews["reader.passage"].exists, "Missing \(name)")
        }
        let file = app.menuBars.menuBarItems["File"]
        let close = file.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "Close")).firstMatch
        XCTAssertTrue(close.exists && close.isEnabled, "File must keep its native Close command")
        XCTAssertTrue(file.menuItems["Open URL…"].isEnabled)
        XCTAssertTrue(file.menuItems["Open URL in Private Window…"].isEnabled)
        XCTAssertTrue(file.menuItems["Check for Changes"].exists)
        XCTAssertTrue(file.menuItems["Remember This PDF…"].exists)
        for _ in 0..<3 { app.typeKey("w", modifierFlags: .command) }
        guard app.windows.firstMatch.waitForNonExistence(timeout: 5) else {
            return XCTFail("Expected all windows to close")
        }
        let reopened = try await NSWorkspace.shared.open(
            [directory.appending(component: "Third.pdf")], withApplicationAt: path, configuration: options)
        XCTAssertEqual(reopened.processIdentifier, target.processIdentifier)
        XCTAssertTrue(app.windows["Third.pdf"].textViews["reader.passage"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.windows.count, 1)
    }
}
