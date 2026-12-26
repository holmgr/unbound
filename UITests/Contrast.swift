import AppKit
import XCTest

/// Sample a single, uniform text run. Its foreground and background are the luminance extrema.
@MainActor
@discardableResult
func assertTextContrast(
    _ run: XCUIElement, minimum: Double = 4.5, file: StaticString = #filePath, line: UInt = #line
) throws -> (ratio: Double, scale: Double) {
    let image = try XCTUnwrap(NSBitmapImageRep(data: run.screenshot().pngRepresentation))
    func linear(_ s: CGFloat) -> Double {
        s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
    }
    var low = 1.0
    var high = 0.0
    for y in 0..<image.pixelsHigh {
        for x in 0..<image.pixelsWide {
            let color = try image.measuredRGB(x: x, y: y)
            let luma =
                0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent)
                + 0.0722 * linear(color.blueComponent)
            low = min(low, luma)
            high = max(high, luma)
        }
    }
    let ratio = (high + 0.05) / (low + 0.05)
    XCTAssertGreaterThanOrEqual(ratio, minimum, file: file, line: line)
    return (ratio, Double(image.pixelsWide) / run.frame.width)
}

extension NSBitmapImageRep {
    func measuredRGB(x: Int, y: Int) throws -> NSColor {
        // colorAt can tag Display P3 and sRGB components as Generic RGB.
        guard colorSpace.colorSpaceModel == .rgb, [8, 16].contains(bitsPerSample),
            !bitmapFormat.contains(.floatingPointSamples), (3...4).contains(samplesPerPixel)
        else { throw PixelError.unsupportedProfile }
        let maximum = (1 << bitsPerSample) - 1
        var pixel = [Int](repeating: maximum, count: 4)
        getPixel(&pixel, atX: x, y: y)
        let components = pixel.map { CGFloat($0) / CGFloat(maximum) }
        let color = NSColor(colorSpace: colorSpace, components: components, count: 4)
        return try XCTUnwrap(color.usingColorSpace(.sRGB))
    }
}

private enum PixelError: Error {
    case unsupportedProfile
}
