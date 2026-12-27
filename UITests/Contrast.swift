import AppKit
import UnboundFixtures
import XCTest

/// Sample a single, uniform text run. Its foreground and background are the luminance extrema.
@MainActor
@discardableResult
func assertTextContrast(
    _ run: XCUIElement, minimum: Double = 4.5, file: StaticString = #filePath, line: UInt = #line
) throws -> (ratio: Double, scale: Double) {
    let image = try XCTUnwrap(NSBitmapImageRep(data: run.ordinaryScreenshot().pngRepresentation))
    let ratio = try image.textContrast()
    XCTAssertGreaterThanOrEqual(ratio, minimum, file: file, line: line)
    return (ratio, Double(image.pixelsWide) / run.frame.width)
}

func canCapture(_ frame: CGRect, on display: CGRect) -> Bool {
    !frame.isEmpty && display.contains(frame)
}

extension XCUIElement {
    @MainActor
    func requirePrimaryDisplay() throws {
        let primary = CGMainDisplayID()
        guard CGDisplayIsActive(primary) != 0, CGDisplayIsAsleep(primary) == 0,
            canCapture(frame, on: CGDisplayBounds(primary))
        else { throw CaptureError.moveFixtureOntoActivePrimaryDisplay }
    }

    @MainActor
    func ordinaryScreenshot() throws -> XCUIScreenshot {
        try requirePrimaryDisplay()
        return screenshot()
    }

    private enum CaptureError: Error { case moveFixtureOntoActivePrimaryDisplay }
}
