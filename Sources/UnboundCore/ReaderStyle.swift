import Foundation

public struct ReaderStyle: Equatable, Codable, Sendable {
    public enum Face: String, Codable, CaseIterable, Sendable {
        case serif, sans
    }

    public enum Palette: String, Codable, CaseIterable, Sendable {
        case automatic, light, paper, sepia, dark
    }

    public var pointSize = 19
    public var measure = 660
    public var lineHeight = 1.5
    public var face: Face = .serif
    public var palette: Palette = .automatic

    public init() {}

    public var isValid: Bool {
        (13...38).contains(pointSize) && (380...920).contains(measure)
            && lineHeight.isFinite && (1.15...2.0).contains(lineHeight)
    }
}

public struct ReaderColors: Sendable, Equatable {
    public let canvas: Int
    public let ink: Int
    public let secondary: Int
    public let link: Int
}

extension ReaderStyle.Palette {
    public func colors(system: Scheme, increasedContrast: Bool) -> ReaderColors {
        let resolved = self == .automatic ? (system == .dark ? Self.dark : .light) : self
        let colors: ReaderColors
        switch resolved {
        case .light, .automatic:
            colors = ReaderColors(canvas: 0xFDFDFC, ink: 0x22232A, secondary: 0x5C606B, link: 0x4B40A7)
        case .paper:
            colors = ReaderColors(canvas: 0xF7F4EB, ink: 0x292823, secondary: 0x635F56, link: 0x503E97)
        case .sepia:
            colors = ReaderColors(canvas: 0xF3E4CA, ink: 0x39291D, secondary: 0x685340, link: 0x733D19)
        case .dark:
            colors = ReaderColors(canvas: 0x1C1D21, ink: 0xE2E1DC, secondary: 0xB0B1BB, link: 0xBCB6FF)
        }
        guard increasedContrast else { return colors }
        let dark = resolved == .dark
        return ReaderColors(
            canvas: dark ? 0x111215 : colors.canvas, ink: dark ? 0xFFFFFF : 0x09090B,
            secondary: dark ? 0xE7E7EA : 0x2F2F33, link: dark ? 0xD7D3FF : 0x33256C
        )
    }
}
