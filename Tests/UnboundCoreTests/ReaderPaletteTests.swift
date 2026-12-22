import Foundation
import Testing
import UnboundCore

@Test func palettesKeepReadableContrastAndRespectOverrides() {
    for scheme in [Scheme.light, .dark] {
        for increased in [true, false] {
            for choice in ReaderStyle.Palette.allCases {
                let colors = choice.colors(system: scheme, increasedContrast: increased)
                let surface = luminance(colors.canvas)
                for ink in [colors.ink, colors.link, colors.secondary] {
                    let foreground = luminance(ink)
                    let ratio = (max(surface, foreground) + 0.05) / (min(surface, foreground) + 0.05)
                    #expect(ratio >= 4.5)
                }
                let dark = choice == .dark || (choice == .automatic && scheme == .dark)
                #expect((surface < 0.1) == dark)
            }
        }
    }
}

private func luminance(_ rgb: Int) -> Double {
    func linear(_ value: Int) -> Double {
        let v = Double(value & 255) / 255
        return v < 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(rgb >> 16) + 0.7152 * linear(rgb >> 8) + 0.0722 * linear(rgb)
}
