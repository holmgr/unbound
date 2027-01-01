import AppKit
import UnboundFixtures
import XCTest

final class WelcomeTests: XCTestCase {
    @MainActor
    func testWelcomeInBothAppearances() throws {
        for name in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-appearance", name, "-ApplePersistenceIgnoreState", "YES"]
            app.launch()
            let heading = app.staticTexts["welcome.title"]
            XCTAssertTrue(heading.waitForExistence(timeout: 8))
            XCTAssertEqual(heading.label, "Unbound")
            let window = app.windows.firstMatch
            XCTAssertTrue(window.exists)
            let screenshot = try window.ordinaryScreenshot()
            let image = try XCTUnwrap(NSBitmapImageRep(data: screenshot.pngRepresentation))
            let surface = try image.measuredRGB(x: image.pixelsWide / 5, y: image.pixelsHigh / 2)
            if name == "dark" {
                XCTAssertLessThan(surface.brightnessComponent, 0.4)
            } else {
                XCTAssertGreaterThan(surface.brightnessComponent, 0.7)
            }
            let subtitle = app.staticTexts["PDFs, made for reading."]
            try assertTextContrast(subtitle)
            let capture = XCTAttachment(screenshot: screenshot)
            capture.name = "Welcome-\(name)"
            capture.lifetime = .keepAlways
            add(capture)
            app.terminate()
        }
    }

    @MainActor
    func testNativeSettingsKeyboardShortcut() throws {
        for name in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-appearance", name, "-ApplePersistenceIgnoreState", "YES"]
            app.launch()
            XCTAssertTrue(app.staticTexts["welcome.title"].waitForExistence(timeout: 8))
            app.typeKey(",", modifierFlags: .command)
            let settings = app.windows.containing(.any, identifier: "settings.appearance").firstMatch
            XCTAssertTrue(settings.waitForExistence(timeout: 5))
            let capture = try XCTAttachment(screenshot: settings.ordinaryScreenshot())
            capture.name = "Settings-\(name)"
            capture.lifetime = .keepAlways
            add(capture)
            app.typeKey("w", modifierFlags: .command)
            XCTAssertTrue(app.staticTexts["welcome.title"].waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    @MainActor
    func testWelcomeAccessibilityWhileHoveringOpen() throws {
        for name in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-appearance", name, "-ApplePersistenceIgnoreState", "YES"]
            app.launch()
            let open = app.buttons["welcome.open"]
            guard open.waitForExistence(timeout: 8) else { return XCTFail("Missing Open PDF") }
            open.hover()
            // Hover help appears asynchronously and is part of the window audit.
            if app.helpTags.firstMatch.waitForExistence(timeout: 2) {
                XCTAssertFalse(app.helpTags.firstMatch.label.isEmpty)
            }
            XCTAssertEqual(open.label, "Open PDF…")
            try app.windows.firstMatch.requirePrimaryDisplay()
            try app.performAccessibilityAudit()
            app.terminate()
        }
    }

    @MainActor
    func testWelcomeAccessibility() throws {
        for name in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-appearance", name, "-ApplePersistenceIgnoreState", "YES"]
            app.launch()
            XCTAssertTrue(app.staticTexts["welcome.title"].waitForExistence(timeout: 8))
            let window = app.windows.firstMatch
            // AppKit inserts and removes auxiliary title bar groups while
            // the window gains focus. Check every element in one tree so
            // a live query index cannot move between the label and frame.
            let snapshot = try window.snapshot()
            var pending = snapshot.children
            var groups: [any XCUIElementSnapshot] = []
            var images: [any XCUIElementSnapshot] = []
            while let element = pending.popLast() {
                if element.elementType == .group { groups.append(element) }
                if element.elementType == .image { images.append(element) }
                pending.append(contentsOf: element.children)
            }
            XCTAssertTrue(groups.contains { $0.label == "Welcome" })
            XCTAssertTrue(groups.contains { $0.label == "Reader window" })
            for group in groups where group.frame.width == snapshot.frame.width {
                XCTAssertFalse(group.label.isEmpty, "A full-width group needs a purpose")
            }
            XCTAssertFalse(images.contains { $0.frame.width > 32 }, "Only announce the Unbound heading")
            XCTAssertEqual(window.staticTexts.matching(identifier: "welcome.title").count, 1)
            XCTAssertTrue(window.buttons["welcome.open"].isEnabled)
            XCTAssertTrue(window.buttons["welcome.link"].isEnabled)
            try assertTextContrast(window.staticTexts["welcome.drop"], minimum: 9)
            try app.windows.firstMatch.requirePrimaryDisplay()
            try app.performAccessibilityAudit()
            app.terminate()
        }
    }
}
