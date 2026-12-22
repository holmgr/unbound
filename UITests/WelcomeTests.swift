import AppKit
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
            let screenshot = window.screenshot()
            let image = try XCTUnwrap(NSBitmapImageRep(data: screenshot.pngRepresentation))
            let pixel = image.colorAt(x: image.pixelsWide / 5, y: image.pixelsHigh / 2)
            let surface = try XCTUnwrap(pixel?.usingColorSpace(.sRGB))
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
            let capture = XCTAttachment(screenshot: settings.screenshot())
            capture.name = "Settings-\(name)"
            capture.lifetime = .keepAlways
            add(capture)
            app.typeKey("w", modifierFlags: .command)
            XCTAssertTrue(app.staticTexts["welcome.title"].waitForExistence(timeout: 5))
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
            try app.performAccessibilityAudit()
            app.terminate()
        }
    }
}
