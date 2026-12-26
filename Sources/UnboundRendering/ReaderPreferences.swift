import Foundation
import Observation
import UnboundCore

@MainActor @Observable
final class ReaderPreferences {
    private let display: ReadingPresentation
    private let defaults: UserDefaults?
    private(set) var dimOriginal: Bool

    init(display: ReadingPresentation, defaults: UserDefaults?) {
        self.display = display
        // Never consult or mutate ordinary preferences for protected reading.
        self.defaults = display.session.scope == .ordinary ? defaults : nil
        dimOriginal = self.defaults?.bool(forKey: "dimOriginal") ?? false
    }

    func setStyle(_ style: ReaderStyle) throws {
        try display.setStyle(style)
        if let defaults { defaults.set(try JSONEncoder().encode(style), forKey: "readerStyle") }
    }

    func setDimming(_ value: Bool) throws {
        try display.session.perform(.inspect)
        dimOriginal = value
        defaults?.set(value, forKey: "dimOriginal")
    }

    func applyDefaults() throws {
        guard let data = defaults?.data(forKey: "readerStyle"), data.count <= 1024,
            let style = try? JSONDecoder().decode(ReaderStyle.self, from: data), style.isValid
        else { return }
        try display.session.perform(.style(style))
    }

    func clearPrivateDimming() {
        if display.session.scope == .protected { dimOriginal = false }
    }
}
