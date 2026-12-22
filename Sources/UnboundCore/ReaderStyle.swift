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
