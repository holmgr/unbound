import AppKit
import UnboundFixtures
import XCTest

@MainActor
final class LocalReadingTests: XCTestCase {
    func launch(_ appearance: String, data: Data = ReferenceManual.pdf(.original)) throws -> XCUIApplication {
        let directory = try ordinaryFolder(["Guide.pdf": data])
        let app = XCUIApplication()
        app.launchArguments = ["-appearance", appearance, "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
        app.launch()
        addTeardownBlock { @MainActor in
            if app.state != .notRunning { app.terminate() }
        }
        XCTAssertTrue(app.staticTexts["welcome.title"].waitForExistence(timeout: 8))
        return app
    }

    private func chooseManual(in app: XCUIApplication) throws {
        app.typeKey("o", modifierFlags: .command)
        let panel = app.sheets.firstMatch
        guard panel.waitForExistence(timeout: 5) else { return XCTFail("Missing open sheet") }
        let file = panel.staticTexts.matching(NSPredicate(format: "value == 'Guide.pdf' OR value == 'Guide'"))
            .firstMatch
        guard file.waitForExistence(timeout: 5) else {
            return XCTFail("Missing sample inside the isolated folder")
        }
        file.doubleClick()
    }

    func testOpenOrdinaryManualUsingTheFileMenuInBothAppearances() throws {
        for name in ["light", "dark"] {
            let app = try launch(name)
            guard app.buttons["welcome.open"].waitForExistence(timeout: 3) else {
                return XCTFail("Missing Open PDF action")
            }
            try chooseManual(in: app)
            let passage = app.textViews["reader.passage"]
            guard passage.waitForExistence(timeout: 8) else { return XCTFail("Missing Reader") }
            XCTAssertTrue((passage.value as? String)?.contains("A Field Guide to Tides") == true)
            XCTAssertFalse(app.staticTexts["welcome.title"].exists)
            let screenshot = app.windows.firstMatch.screenshot()
            let image = try XCTUnwrap(NSBitmapImageRep(data: screenshot.pngRepresentation))
            let canvas = try image.measuredRGB(x: image.pixelsWide / 20, y: image.pixelsHigh * 2 / 3)
            if name == "dark" {
                XCTAssertLessThan(canvas.brightnessComponent, 0.26)
            } else {
                XCTAssertGreaterThan(canvas.brightnessComponent, 0.92)
            }
            let capture = XCTAttachment(screenshot: screenshot)
            capture.name = "Reader-\(name)"
            capture.lifetime = .keepAlways
            add(capture)
            app.terminate()
        }
    }

    func testCancelAndInvalidInputReturnToAnAccessibleOpenAction() throws {
        let app = try launch("dark", data: Data("invalid synthetic document".utf8))
        let open = app.buttons["welcome.open"]
        guard open.waitForExistence(timeout: 3) else { return XCTFail("Missing Open PDF action") }
        open.click()
        XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 4))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.sheets.firstMatch.waitForNonExistence(timeout: 4))
        XCTAssertTrue(open.isEnabled)
        try chooseManual(in: app)
        let retry = app.buttons["open.retry"]
        guard retry.waitForExistence(timeout: 8) else { return XCTFail("Missing recovery") }
        XCTAssertTrue(open.isEnabled)
        app.buttons["open.dismiss"].click()
        XCTAssertTrue(retry.waitForNonExistence(timeout: 4))
        XCTAssertTrue(open.isEnabled)
    }
}
