import AppKit
import XCTest

/// Sample a single, uniform text run. Its foreground and background are the luminance extrema.
@MainActor
func assertTextContrast(
    _ run: XCUIElement, minimum: Double = 4.5, file: StaticString = #filePath, line: UInt = #line
) throws {
    let image = try XCTUnwrap(NSBitmapImageRep(data: run.screenshot().pngRepresentation))
    func linear(_ s: CGFloat) -> Double {
        s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
    }
    var low = 1.0
    var high = 0.0
    for y in 0..<image.pixelsHigh {
        for x in 0..<image.pixelsWide {
            let color = try XCTUnwrap(image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            let luma =
                0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent)
                + 0.0722 * linear(color.blueComponent)
            low = min(low, luma)
            high = max(high, luma)
        }
    }
    XCTAssertGreaterThanOrEqual((high + 0.05) / (low + 0.05), minimum, file: file, line: line)
}
