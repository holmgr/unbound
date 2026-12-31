import AppKit
import UnboundFixtures
import XCTest

@MainActor
final class LocalReadingTests: XCTestCase {
    private let guide = "Guide-" + UUID().uuidString

    private func launch(
        _ appearance: String, data: Data = ReferenceManual.pdf(.original), openGuide: Bool = false
    ) throws -> XCUIApplication {
        let directory = try ordinaryFolder([guide + ".pdf": data])
        let app = XCUIApplication()
        app.launchArguments = [
            "-appearance", appearance, "-ApplePersistenceIgnoreState", "YES", "-readerStyle", "baseline",
            "-dimOriginal", "NO",
        ]
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
        addTeardownBlock { @MainActor in
            if app.state != .notRunning { app.terminate() }
        }
        if openGuide {
            app.open(directory.appending(component: guide + ".pdf"))
        } else {
            app.launch()
            XCTAssertTrue(app.staticTexts["welcome.title"].waitForExistence(timeout: 8))
        }
        return app
    }

    private func chooseManual(in app: XCUIApplication) throws {
        app.typeKey("o", modifierFlags: .command)
        let panel = app.sheets.firstMatch
        guard panel.waitForExistence(timeout: 5) else { throw Missing.sheet }
        let match = NSPredicate(
            format: "label BEGINSWITH %@ OR value BEGINSWITH %@ OR title BEGINSWITH %@", guide, guide, guide)
        let file = panel.textFields.matching(match).firstMatch
        guard file.waitForExistence(timeout: 8) else { throw Missing.guide }
        // In column view XCTest locates items in document coordinates, sometimes
        // far beyond the display. Use the panel's native keyboard type selection.
        app.typeText("Guide-")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(panel.waitForNonExistence(timeout: 6))
    }

    private enum Missing: Error { case sheet, guide, contents, chapter }

    func testOpenOrdinaryManualUsingTheFileMenuInLightMode() throws {
        try checkFileMenuOpen("light")
    }

    func testOpenOrdinaryManualUsingTheFileMenuInDarkMode() throws {
        try checkFileMenuOpen("dark")
    }

    private func checkFileMenuOpen(_ name: String) throws {
        let app = try launch(name)
        guard app.buttons["welcome.open"].waitForExistence(timeout: 3) else {
            return XCTFail("Missing Open PDF action")
        }
        try chooseManual(in: app)
        let passage = app.textViews["reader.passage"]
        guard passage.waitForExistence(timeout: 8) else { return XCTFail("Missing Reader") }
        XCTAssertTrue((passage.value as? String)?.contains("A Field Guide to Tides") == true)
        XCTAssertFalse(app.staticTexts["welcome.title"].exists)
        let screenshot = try app.windows.firstMatch.ordinaryScreenshot()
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
        // Confirm keyboard delivery immediately after dismissing the real Open panel.
        app.typeKey(.downArrow, modifierFlags: [.command, .option])
        let second = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND value == %@", "page.current", "2 of 4")
        ).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        // Command-Up needs focus in the native passage.
        app.typeKey(.upArrow, modifierFlags: .command)
        let first = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND value == %@", "page.current", "1 of 4")
        ).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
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

    func testReadingAppearanceFromTheViewMenu() throws {
        let app = try launch("dark", openGuide: true)
        XCTAssertTrue(app.textViews["reader.passage"].waitForExistence(timeout: 8))
        let view = app.menuBars.menuBarItems["View"]
        view.click()
        view.menuItems["Reading Appearance…"].click()
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(sheet.sliders["type.width"].exists)
        XCTAssertTrue(sheet.sliders["type.spacing"].exists)
        sheet.buttons["palette.paper"].click()
        sheet.buttons["type.done"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.textViews["reader.passage"].exists)
    }

    func testReadingAppearanceInDarkMode() throws { try checkAppearance("dark") }
    func testReadingAppearanceInLightMode() throws { try checkAppearance("light") }

    private func checkAppearance(_ scheme: String) throws {
        let app = try launch(scheme, openGuide: true)
        let button = app.buttons["toolbar.typography"]
        guard button.waitForExistence(timeout: 5) else { return XCTFail("Missing appearance control") }
        app.typeKey("=", modifierFlags: .command)
        button.click()
        let current = app.staticTexts["type.size"]
        guard current.waitForExistence(timeout: 5) else { return XCTFail("Missing type size") }
        XCTAssertEqual(current.label, "Text size")
        XCTAssertEqual(current.value as? String, "20 points")
        let picker = app.popovers.firstMatch
        guard picker.waitForExistence(timeout: 4) else { return XCTFail("Missing reading controls") }
        app.buttons["palette.sepia"].click()
        let capture = try XCTAttachment(screenshot: picker.ordinaryScreenshot())
        capture.name = "Appearance-\(scheme)"
        capture.lifetime = .keepAlways
        add(capture)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        let image = try XCTUnwrap(
            NSBitmapImageRep(data: app.windows.firstMatch.ordinaryScreenshot().pngRepresentation))
        let paper = try image.measuredRGB(x: image.pixelsWide / 20, y: image.pixelsHigh * 2 / 3)
        XCTAssertGreaterThan(paper.redComponent, 0.88)
        XCTAssertGreaterThan(paper.redComponent - paper.blueComponent, 0.11)
        button.click()
        let resetButton = app.buttons["type.reset"]
        guard resetButton.waitForExistence(timeout: 5) else { return XCTFail("Missing Reset button") }
        resetButton.click()
        XCTAssertEqual(current.value as? String, "19 points")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        let reset = try XCTUnwrap(
            NSBitmapImageRep(data: app.windows.firstMatch.ordinaryScreenshot().pngRepresentation))
        let canvas = try reset.measuredRGB(x: reset.pixelsWide / 20, y: reset.pixelsHigh * 2 / 3)
        XCTAssertTrue(
            scheme == "dark" ? canvas.brightnessComponent < 0.26 : canvas.brightnessComponent > 0.92)
    }
}

extension LocalReadingTests {
    func testFindGapOpensOriginalOnlyAfterActivation() throws {
        let app = try launch("dark", data: FindManual.pdf(withText: true), openGuide: true)
        guard app.textViews["reader.passage"].waitForExistence(timeout: 8) else {
            return XCTFail("Missing Reader")
        }
        app.typeKey("f", modifierFlags: .command)
        let field = app.textFields["find.query"]
        guard field.waitForExistence(timeout: 5) else { return XCTFail("Missing search field") }
        app.typeText("A second impression")
        app.typeKey(.return, modifierFlags: [])
        let status = app.staticTexts["find.status"]
        guard status.waitForExistence(timeout: 5) else { return XCTFail("Missing Find status") }
        XCTAssertEqual(status.label, "Find status")
        XCTAssertEqual(status.value as? String, "No matches · 1 page not fully searchable")
        let page = app.staticTexts["page.current"]
        XCTAssertEqual(page.value as? String, "1 of 2")
        let inspect = app.buttons["find.inspect-original"]
        XCTAssertEqual(inspect.label, "View page 2 in Original")
        inspect.click()
        XCTAssertTrue(app.descendants(matching: .any)["original.pages"].waitForExistence(timeout: 4))
        XCTAssertEqual(page.value as? String, "2 of 2")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    }

    func testKeyboardFindAndWrap() throws {
        let app = try launch("dark", openGuide: true)
        guard app.textViews["reader.passage"].waitForExistence(timeout: 8) else {
            return XCTFail("Missing Reader")
        }
        app.typeKey("f", modifierFlags: .command)
        let field = app.textFields["find.query"]
        guard field.waitForExistence(timeout: 5) else { return XCTFail("Missing search field") }
        app.typeText("Compare the two readings")
        guard field.exists else { return XCTFail("Typing dismissed the search field") }
        XCTAssertEqual(field.value as? String, "Compare the two readings")
        app.typeKey(.return, modifierFlags: [])
        func checkStatus(_ value: String, line: UInt = #line) {
            let result = app.staticTexts.matching(
                NSPredicate(
                    format: "identifier == %@ AND label == %@ AND value == %@", "find.status", "Find status",
                    value))
            XCTAssertTrue(result.firstMatch.waitForExistence(timeout: 5), "Expected " + value, line: line)
        }
        checkStatus("Page 2")
        app.typeKey("g", modifierFlags: .command)
        checkStatus("Wrapped to page 2")
        let capture = try XCTAttachment(screenshot: app.windows.firstMatch.ordinaryScreenshot())
        capture.name = "Find-dark"
        capture.lifetime = .keepAlways
        add(capture)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        func checkPage(_ number: Int, line: UInt = #line) {
            let page = app.staticTexts.matching(
                NSPredicate(
                    format: "identifier == %@ AND label == %@ AND value == %@", "page.current",
                    "Current page", "\(number) of 4"))
            XCTAssertTrue(page.firstMatch.waitForExistence(timeout: 4), "Expected page \(number)", line: line)
        }
        checkPage(2)
        app.typeKey(.upArrow, modifierFlags: .command)
        checkPage(1)
    }
}

extension LocalReadingTests {
    private func contents(in app: XCUIApplication, appearance: String) throws -> XCUIElement {
        let button = app.buttons["toolbar.contents"]
        guard button.waitForExistence(timeout: 5) else { throw Missing.contents }
        if appearance == "dark" {
            app.typeKey("l", modifierFlags: .command)
        } else {
            button.click()
        }
        let field = app.textFields["contents.page"]
        guard field.waitForExistence(timeout: 5) else { throw Missing.contents }
        let chapter = app.buttons["contents.chapter.3"]
        guard chapter.waitForExistence(timeout: 5) else { throw Missing.chapter }
        XCTAssertEqual(chapter.label, "A second observation")
        let capture = try XCTAttachment(screenshot: app.sheets.firstMatch.ordinaryScreenshot())
        capture.name = "Contents-\(appearance)"
        capture.lifetime = .keepAlways
        add(capture)
        return field
    }

    func testGoToPageByKeyboard() throws {
        let app = try launch("dark", openGuide: true)
        let field = try contents(in: app, appearance: "dark")
        app.typeText("5")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["contents.error"].waitForExistence(timeout: 4))
        app.typeKey("a", modifierFlags: .command)
        app.typeText("3")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["page.current"].value as? String, "3 of 4")
    }

    func testOpenChapterFromTheToolbar() throws {
        let app = try launch("light", openGuide: true)
        let field = try contents(in: app, appearance: "light")
        app.buttons["contents.chapter.3"].click()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["page.current"].value as? String, "2 of 4")
    }

    func testChooseChapterUsingArrowKeys() throws {
        let app = try launch("dark", openGuide: true)
        let field = try contents(in: app, appearance: "dark")
        XCTAssertEqual(field.label, "Go to page")
        for _ in 0..<4 { app.typeKey(.downArrow, modifierFlags: []) }
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey(.downArrow, modifierFlags: [])
        let capture = try XCTAttachment(screenshot: app.sheets.firstMatch.ordinaryScreenshot())
        capture.name = "Keyboard-contents"
        capture.lifetime = .keepAlways
        add(capture)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["page.current"].value as? String, "2 of 4")
    }
}

extension LocalReadingTests {
    func testKeyboardSwitchesBetweenTheDiagramAndReading() throws {
        let app = try launch("light", openGuide: true)
        let text = app.textViews["reader.passage"]
        guard text.waitForExistence(timeout: 6) else { return XCTFail("Missing Reader") }
        func expectPage(_ index: Int, line: UInt = #line) {
            let item = app.staticTexts.matching(
                NSPredicate(
                    format: "identifier == %@ AND value == %@", "page.current", "\(index) of 4"))
            XCTAssertTrue(item.firstMatch.waitForExistence(timeout: 4), "Expected \(index)", line: line)
        }
        let turn: XCUIElement.KeyModifierFlags = [.command, .option]
        app.typeKey(.downArrow, modifierFlags: turn)
        expectPage(2)
        app.typeKey(.downArrow, modifierFlags: turn)
        expectPage(3)
        app.typeKey("2", modifierFlags: .command)
        guard text.waitForNonExistence(timeout: 5) else { return XCTFail("Still in Reader") }
        expectPage(3)
        let original = app.descendants(matching: .any)["original.pages"]
        XCTAssertTrue(original.waitForExistence(timeout: 4))
        let capture = try XCTAttachment(screenshot: app.windows.firstMatch.ordinaryScreenshot())
        capture.name = "Keyboard-Original"
        capture.lifetime = .keepAlways
        add(capture)
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        expectPage(3)
        app.typeKey(.upArrow, modifierFlags: turn)
        expectPage(2)
    }
}

extension LocalReadingTests {
    func testOriginalZoomShortcutsFollowTheFocusedMode() throws {
        let app = try launch("dark", openGuide: true)
        let text = app.textViews["reader.passage"]
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        app.typeKey(.downArrow, modifierFlags: [.command, .option])
        let page = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND value == %@", "page.current", "2 of 4")
        ).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(app.descendants(matching: .any)["original.pages"].waitForExistence(timeout: 5))
        let view = app.menuBars.menuBarItems["View"]
        func check(_ title: String, enabled: Bool, line: UInt = #line) {
            view.click()
            let item = view.menuItems[title]
            XCTAssertTrue(item.exists, line: line)
            if item.exists { XCTAssertEqual(item.isEnabled, enabled, line: line) }
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(page.exists, line: line)
        }
        check("Zoom to Fit", enabled: false)
        app.typeKey("=", modifierFlags: .command)
        check("Zoom to Fit", enabled: true)
        app.typeKey("0", modifierFlags: .command)
        check("Actual Size", enabled: false)
        app.typeKey("-", modifierFlags: .command)
        check("Actual Size", enabled: true)
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        check("Larger Text", enabled: true)
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(text.waitForNonExistence(timeout: 5))
        check("Zoom to Fit", enabled: true)
        app.typeKey("9", modifierFlags: .command)
        check("Zoom to Fit", enabled: false)
    }
}

extension LocalReadingTests {
    func testKeyboardBackAndForwardAfterFind() throws {
        let app = try launch("light", openGuide: true)
        let text = app.textViews["reader.passage"]
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        func expectPage(_ index: Int, line: UInt = #line) {
            let item = app.staticTexts.matching(
                NSPredicate(format: "identifier == %@ AND value == %@", "page.current", "\(index) of 4"))
            XCTAssertTrue(item.firstMatch.waitForExistence(timeout: 5), "Expected \(index)", line: line)
        }
        let menu = app.menuBars.menuBarItems["Go"]
        menu.click()
        XCTAssertFalse(menu.menuItems["Back"].isEnabled)
        XCTAssertFalse(menu.menuItems["Forward"].isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey("f", modifierFlags: .command)
        let field = app.textFields["find.query"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.typeText("station log")
        app.typeKey(.return, modifierFlags: [])
        expectPage(4)
        app.typeKey("[", modifierFlags: .command)
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        expectPage(1)
        app.typeKey("]", modifierFlags: .command)
        expectPage(4)
        // Command-Up only scrolls the passage if the reader regained keyboard focus.
        app.typeKey(.upArrow, modifierFlags: .command)
        expectPage(1)
    }
}
