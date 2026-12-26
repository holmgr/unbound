import AppKit

extension NSBitmapImageRep {
    /// A single, uniform text run and its background span the luminance extrema.
    public func textContrast() throws -> Double {
        func linear(_ s: CGFloat) -> Double {
            s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        var low = 1.0
        var high = 0.0
        for y in 0..<pixelsHigh {
            for x in 0..<pixelsWide {
                let color = try measuredRGB(x: x, y: y)
                let luma =
                    0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent)
                    + 0.0722 * linear(color.blueComponent)
                low = min(low, luma)
                high = max(high, luma)
            }
        }
        return (high + 0.05) / (low + 0.05)
    }

    public func measuredRGB(x: Int, y: Int) throws -> NSColor {
        // colorAt can tag Display P3 and sRGB components as Generic RGB.
        guard colorSpace.colorSpaceModel == .rgb, [8, 16].contains(bitsPerSample),
            !bitmapFormat.contains(.floatingPointSamples), (3...4).contains(samplesPerPixel)
        else { throw PixelError.unsupportedProfile }
        let maximum = (1 << bitsPerSample) - 1
        var pixel = [Int](repeating: maximum, count: 4)
        getPixel(&pixel, atX: x, y: y)
        let components = pixel.map { CGFloat($0) / CGFloat(maximum) }
        let color = NSColor(colorSpace: colorSpace, components: components, count: 4)
        guard let rgb = color.usingColorSpace(.sRGB) else { throw PixelError.unsupportedProfile }
        return rgb
    }
}

private enum PixelError: Error {
    case unsupportedProfile
}
