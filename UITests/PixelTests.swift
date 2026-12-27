import AppKit
import UnboundFixtures
import XCTest

final class PixelTests: XCTestCase {
    func testCaptureRequiresANonemptyFrameOnThePrimaryDisplay() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        XCTAssertTrue(canCapture(CGRect(x: 50, y: 80, width: 480, height: 420), on: display))
        XCTAssertFalse(canCapture(.zero, on: display))
        XCTAssertFalse(canCapture(CGRect(x: -10, y: 30, width: 480, height: 420), on: display))
        XCTAssertFalse(canCapture(CGRect(x: 1440, y: 0, width: 480, height: 420), on: display))
    }

    @MainActor
    func testReadPixelsInTheScreenshotsEmbeddedProfile() throws {
        for profile in [NSColorSpace.displayP3, .sRGB] {
            let buffer = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 4, bitsPerPixel: 32))
            let color = NSColor(srgbRed: 0.18, green: 0.36, blue: 0.62, alpha: 1)
            let wide = try XCTUnwrap(color.usingColorSpace(profile))
            var components = [wide.redComponent, wide.greenComponent, wide.blueComponent, 1]
                .map { Int(($0 * 255).rounded()) }
            buffer.setPixel(&components, atX: 0, y: 0)
            let image = try XCTUnwrap(buffer.retagging(with: profile))
            let sample = try image.measuredRGB(x: 0, y: 0)
            XCTAssertEqual(sample.redComponent, color.redComponent, accuracy: 0.01)
            XCTAssertEqual(sample.greenComponent, color.greenComponent, accuracy: 0.01)
            XCTAssertEqual(sample.blueComponent, color.blueComponent, accuracy: 0.01)
        }
    }
}
