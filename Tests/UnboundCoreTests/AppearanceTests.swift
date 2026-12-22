import Testing
import UnboundCore

@Test func systemAppearanceTracksLiveChanges() {
    let choice = Appearance.system
    #expect(choice.resolve(system: .light) == .light)
    #expect(choice.resolve(system: .dark) == .dark)
}

@Test func explicitAppearanceSurvivesSystemChanges() {
    #expect(Appearance.light.resolve(system: .dark) == .light)
    #expect(Appearance.dark.resolve(system: .light) == .dark)
}
