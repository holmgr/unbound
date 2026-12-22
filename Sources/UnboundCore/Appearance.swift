public enum Scheme: String, Sendable, Codable {
    case light, dark
}

public enum Appearance: String, Sendable, Codable, CaseIterable {
    case system, light, dark

    public func resolve(system: Scheme) -> Scheme {
        switch self {
        case .system: system
        case .light: .light
        case .dark: .dark
        }
    }
}
