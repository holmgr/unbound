#if UNBOUND_AUDIT_PROBE
    import XCTest

    /// A diagnostic build only. Complete audits remain in WelcomeTests and LinkEntryTests.
    @MainActor
    final class AuditProbeTests: XCTestCase {
        func test_action() throws { try probe(.action) }
        func test_parentChild() throws { try probe(.parentChild) }
        func test_contrast() throws { try probe(.contrast) }
        func test_elementDetection() throws { try probe(.elementDetection) }
        func test_hitRegion() throws { try probe(.hitRegion) }
        func test_sufficientElementDescription() throws { try probe(.sufficientElementDescription) }

        private func probe(_ audit: XCUIAccessibilityAuditType) throws {
            for appearance in ["light", "dark"] {
                let app = XCUIApplication()
                app.launchArguments = ["-appearance", appearance, "-ApplePersistenceIgnoreState", "YES"]
                app.launch()
                defer { app.terminate() }
                guard app.staticTexts["welcome.title"].waitForExistence(timeout: 8) else {
                    return XCTFail("Missing ordinary welcome window")
                }
                print("UNBOUND-AUDIT \(appearance) start")
                try app.windows.firstMatch.requirePrimaryDisplay()
                try app.performAccessibilityAudit(for: audit)
                print("UNBOUND-AUDIT \(appearance) finish")
            }
        }
    }
#endif
