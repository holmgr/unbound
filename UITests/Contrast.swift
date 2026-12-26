import AppKit
import UnboundFixtures
import XCTest

/// Sample a single, uniform text run. Its foreground and background are the luminance extrema.
@MainActor
@discardableResult
func assertTextContrast(
    _ run: XCUIElement, minimum: Double = 4.5, file: StaticString = #filePath, line: UInt = #line
) throws -> (ratio: Double, scale: Double) {
    let image = try XCTUnwrap(NSBitmapImageRep(data: run.screenshot().pngRepresentation))
    let ratio = try image.textContrast()
    XCTAssertGreaterThanOrEqual(ratio, minimum, file: file, line: line)
    return (ratio, Double(image.pixelsWide) / run.frame.width)
}
