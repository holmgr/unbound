import AppKit
import UnboundFixtures
import XCTest

@MainActor
final class LibraryTests: XCTestCase {
    func testLibraryAndContinueReadingAccessibility() throws {
        let names = ["Pier log.pdf", "Harbor tables.pdf"]
        let folder = try ordinaryFolder([
            names[0]: ReferenceManual.pdf(.original), names[1]: ReferenceManual.pdf(.inserted),
        ])
        let app = XCUIApplication()
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = folder.path
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        defer { if app.state != .notRunning { app.terminate() } }
        for name in names {
            app.open(folder.appending(component: name))
            guard app.textViews["reader.passage"].waitForExistence(timeout: 8) else {
                return XCTFail("No reader")
            }
            guard app.buttons["file.remember"].waitForExistence(timeout: 8) else {
                return XCTFail("No retention control")
            }
            app.typeKey("s", modifierFlags: .command)
            guard app.buttons["Remember PDF"].waitForExistence(timeout: 4) else {
                return XCTFail("Missing consent")
            }
            app.typeKey(.return, modifierFlags: [])
            guard app.buttons["file.saved"].waitForExistence(timeout: 6) else {
                return XCTFail("PDF not saved")
            }
            app.terminate()
        }
        func audit(_ name: String) throws {
            let window = app.windows.firstMatch
            try window.requirePrimaryDisplay()
            // Keep the pointer over blank space so hover help can't cover a result.
            window.coordinate(withNormalizedOffset: .init(dx: 0.94, dy: 0.92)).hover()
            XCTAssertEqual(window.staticTexts.matching(identifier: "Unbound").count, 1)
            let capture = try XCTAttachment(screenshot: window.ordinaryScreenshot())
            capture.name = name
            capture.lifetime = .keepAlways
            add(capture)
            try window.requirePrimaryDisplay()
            try app.performAccessibilityAudit()
        }
        for mode in ["light", "dark"] {
            app.launchArguments = ["-appearance", mode, "-ApplePersistenceIgnoreState", "YES"]
            app.launch()
            let recent = app.buttons["resume.file.0"]
            guard app.buttons["resume.file.1"].waitForExistence(timeout: 8) else {
                return XCTFail("Missing recent PDFs")
            }
            XCTAssertEqual(recent.label, names[1])
            XCTAssertTrue((recent.value as? String)?.contains("Resume") == true)
            XCTAssertTrue(app.buttons["resume.all"].isEnabled)
            let window = app.windows.firstMatch
            try window.requirePrimaryDisplay()
            try assertTextContrast(window.staticTexts["Unbound"])
            try assertTextContrast(window.staticTexts["resume.drop"])
            try audit("Continue-\(mode)")
            app.typeKey("l", modifierFlags: [.command, .option])
            guard app.buttons["library.open.1"].waitForExistence(timeout: 5) else {
                return XCTFail("Missing saved PDFs")
            }
            XCTAssertFalse(recent.exists)
            XCTAssertEqual(app.popUpButtons["library.sort"].label, "Sort PDFs")
            XCTAssertEqual(app.buttons["library.open.0"].label, names[1])
            XCTAssertTrue(app.buttons["library.storage"].isEnabled)
            try assertTextContrast(window.staticTexts["Unbound"])
            try assertTextContrast(window.staticTexts["Availability"])
            try assertSearchPromptContrast(app.searchFields["library.search"])
            try audit("Library-\(mode)")
            app.terminate()
        }
    }

    private func assertSearchPromptContrast(_ search: XCUIElement) throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: search.ordinaryScreenshot().pngRepresentation))
        let scale = CGFloat(bitmap.pixelsWide) / search.frame.width
        let bounds = CGRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        // Restrict the sample to prompt text and its own background. The
        // magnifier can be darker than the default placeholder on macOS.
        let area = bounds.insetBy(dx: 30 * scale, dy: 5 * scale)
        let label = try XCTUnwrap(bitmap.cgImage?.cropping(to: area))
        XCTAssertGreaterThanOrEqual(try NSBitmapImageRep(cgImage: label).textContrast(), 4.5)
    }

    func testLibraryKeyboardReturnFollowsTheDocumentAcrossReadingAndSorting() throws {
        func appears(_ element: XCUIElement, within timeout: TimeInterval) -> Bool {
            // XCTest's wait polls even when the previous interaction already exposed the element.
            element.exists || element.waitForExistence(timeout: timeout)
        }

        let east = "B Station East.pdf"
        let west = "A Station West.pdf"
        let directory = try ordinaryFolder([
            east: ReferenceManual.pdf(.original), west: ReferenceManual.pdf(.inserted),
        ])
        let app = XCUIApplication()
        app.launchArguments = ["-appearance", "dark", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
        defer { if app.state != .notRunning { app.terminate() } }
        for name in [east, west] {
            app.open(directory.appending(component: name))
            guard appears(app.buttons["file.remember"], within: 8) else {
                return XCTFail("No retention control")
            }
            app.typeKey("s", modifierFlags: .command)
            guard appears(app.buttons["Remember PDF"], within: 4) else {
                return XCTFail("Missing consent")
            }
            app.typeKey(.return, modifierFlags: [])
            guard appears(app.buttons["file.saved"], within: 6) else {
                return XCTFail("PDF not saved")
            }
            app.terminate()
        }
        app.launch()
        guard appears(app.buttons["resume.all"], within: 6) else {
            return XCTFail("No recent PDFs")
        }
        let local = app.buttons["library.filter.local"]
        let search = app.searchFields["library.search"]
        let sort = app.popUpButtons["library.sort"]
        let first = app.buttons["library.open.0"]
        let second = app.buttons["library.open.1"]
        func selectedRow(_ index: Int) -> XCUIElement {
            app.outlineRows.matching(NSPredicate(format: "selected == YES"))
                .containing(.button, identifier: "library.open.\(index)").firstMatch
        }
        let page = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND value == %@", "page.current", "2 of 4")
        ).firstMatch
        let passage = app.windows[east].textViews["reader.passage"]

        app.typeKey("l", modifierFlags: [.command, .option])
        guard appears(local, within: 5) else { return XCTFail("Missing source filters") }
        // Start on Done, then visit search and all four source filters.
        for _ in 0..<5 { app.typeKey(.tab, modifierFlags: []) }
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(local.isSelected)
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(" ", modifierFlags: [])
        let title = app.menuItems["Title"]
        guard appears(title, within: 4) else {
            return XCTFail("Could not operate the sort menu from the keyboard")
        }
        app.typeKey(.escape, modifierFlags: [])
        guard title.waitForNonExistence(timeout: 4) else {
            return XCTFail("Escape did not dismiss the sort menu")
        }
        // Return through the four filters to Search once native menu tracking ends.
        for _ in 0..<5 { app.typeKey(.tab, modifierFlags: [.shift]) }
        app.typeText("station")
        guard search.value as? String == "station" else {
            return XCTFail("Keyboard input did not reach Search after dismissing Sort")
        }
        guard appears(second, within: 5), second.label == east else {
            return XCTFail("Missing older station result")
        }
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(appears(selectedRow(0), within: 3))
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(appears(selectedRow(1), within: 3))
        app.typeKey(.return, modifierFlags: [])
        guard appears(passage, within: 6) else { return XCTFail("Wrong keyboard result") }
        app.typeKey(.downArrow, modifierFlags: [.command, .option])
        guard appears(page, within: 5) else { return XCTFail("No second page") }
        app.typeKey("l", modifierFlags: [.command, .option])
        let moved = app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND label == %@", "library.open.0", east)
        ).firstMatch
        guard appears(moved, within: 6) else { return XCTFail("Reading order did not change") }
        XCTAssertEqual(app.windows.count, 1)
        XCTAssertTrue(local.isSelected)
        XCTAssertEqual(search.value as? String, "station")
        XCTAssertTrue(app.windows["Unbound"].exists)
        XCTAssertFalse(app.textViews["reader.passage"].exists)
        XCTAssertFalse(passage.exists)
        let selected = selectedRow(0)
        XCTAssertTrue(appears(selected, within: 4))
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(" ", modifierFlags: [])
        let cancel = app.buttons["forget.cancel"]
        guard appears(cancel, within: 5) else { return XCTFail("No confirmation") }
        XCTAssertEqual(app.staticTexts["forget.name"].value as? String, east)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 4))
        XCTAssertTrue(appears(selected, within: 4))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(appears(passage, within: 6))
        XCTAssertTrue(appears(page, within: 5))

        app.typeKey("l", modifierFlags: [.command, .option])
        guard appears(sort, within: 5) else { return XCTFail("Missing sort menu") }
        sort.click()
        app.menuItems["Title"].click()
        XCTAssertGreaterThan(first.frame.midY, second.frame.midY)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(appears(passage, within: 5))
        app.typeKey("l", modifierFlags: [.command, .option])
        guard appears(second, within: 5) else { return XCTFail("Lost Library") }
        XCTAssertGreaterThan(first.frame.midY, second.frame.midY)
        XCTAssertEqual(search.value as? String, "station")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(appears(passage, within: 6))
        XCTAssertTrue(appears(page, within: 5))
    }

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
            app.menuBars.menuBarItems["File"].click()
            app.menuItems["View Library"].click()
            guard heading.waitForExistence(timeout: 5) else { return XCTFail("Missing empty state") }
            app.buttons["library.open"].click()
            XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 5))
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(app.sheets.firstMatch.waitForNonExistence(timeout: 4))
            app.typeKey("l", modifierFlags: [.command, .option])
            app.buttons["library.link"].click()
            XCTAssertTrue(app.textFields["link.address"].waitForExistence(timeout: 4))
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(app.buttons["welcome.open"].waitForExistence(timeout: 4))
        }
    }

    func testOfflineAvailabilityShowsEmptyPinsAndReturnsToLibrary() throws {
        for mode in ["light", "dark"] {
            let directory = try ordinaryFolder([:])
            let app = XCUIApplication()
            app.launchArguments = ["-appearance", mode, "-ApplePersistenceIgnoreState", "YES"]
            app.launchEnvironment["UNBOUND_ORDINARY_FOLDER"] = directory.path
            defer { if app.state != .notRunning { app.terminate() } }
            app.launch()
            guard app.buttons["welcome.open"].waitForExistence(timeout: 6) else {
                return XCTFail("No welcome view")
            }
            app.typeKey("l", modifierFlags: [.command, .option])
            let check = app.buttons["library.checkOffline"]
            guard check.waitForExistence(timeout: 5) else { return XCTFail("Missing offline check") }
            app.searchFields["library.search"].click()
            // An empty wide Library keeps all four sidebar filters before the two open actions.
            if app.buttons["library.filter.all"].exists {
                for _ in 0..<4 { app.typeKey(.tab, modifierFlags: []) }
            }
            for _ in 0..<3 { app.typeKey(.tab, modifierFlags: []) }
            app.typeKey(.space, modifierFlags: [])
            let empty = app.staticTexts["offline.message"]
            guard empty.waitForExistence(timeout: 5) else { return XCTFail("Missing empty pin state") }
            XCTAssertEqual(empty.value as? String, "No Pinned PDFs")
            XCTAssertTrue(app.buttons["offline.back"].exists)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(check.waitForExistence(timeout: 5))
            app.typeKey(.space, modifierFlags: [])
            XCTAssertTrue(empty.waitForExistence(timeout: 5))
            app.typeKey(.escape, modifierFlags: [])
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(app.buttons["welcome.open"].waitForExistence(timeout: 5))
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
