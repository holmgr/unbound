import AppKit
import SwiftUI
import Testing
import UnboundCore

@testable import UnboundViews

@Test(.hostedScene) @MainActor
func privateGateRequiresExplicitSetupAndOffersSafeCancellationAndRetryInBothAppearances() async throws {
    for dark in [false, true] {
        let owner = SceneOwner()
        let session = WindowSession(scope: .protected, authenticator: owner)
        let surface = PrivateWindowSurface()
        let candidate = WindowProtection(session: session, visible: { true }, cover: surface.cover)
        let policy = try #require(candidate)
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        let store = LibraryStore(root: directory, scope: .protected)
        let reading = PrivateReading(protection: policy, surface: surface, store: store)
        let host = ShieldedHost(dark: dark) {
            PrivateGate(reading: reading, removal: PrivateRemovalPanel(), removed: .constant(false))
        }
        defer {
            session.close()
            host.window.close()
        }
        try await host.settle { host.element("private.unlock") != nil }
        #expect(host.fits("private.unlock") && host.fits("private.setup"))
        #expect(host.element("private.unlock")?.accessibilityLabel?() == "Unlock")
        #expect(host.element("welcome.open") == nil && owner.prompts == 0)
        try #require(host.press("private.setup"))
        try await host.settle { host.element("private.approve") != nil }
        #expect(policy.state == .setup && host.element("private.unlock") == nil)
        for id in ["access", "loss", "limits", "approve", "cancel"] {
            #expect(host.fits("private." + id))
        }
        try #require(host.press("private.cancel"))
        try await host.settle { host.element("private.unlock") != nil }
        #expect(session.isLocked && owner.prompts == 0)
        owner.denied = true
        try #require(host.press("private.unlock"))
        try await host.settle {
            policy.state == .locked(.unavailable) && host.element("private.issue") != nil
        }
        #expect(host.fits("private.issue") && host.fits("private.unlock"))
        #expect(session.isLocked && owner.prompts == 1)
        owner.denied = false
        owner.cancelled = true
        try #require(host.press("private.unlock"))
        try await host.settle { policy.state == .locked(.cancelled) && host.element("private.unlock") != nil }
        #expect(host.fits("private.issue"))
        #expect(owner.prompts == 2 && session.isLocked)
        owner.cancelled = false
        try #require(host.press("private.unlock"))
        try await host.settle { policy.state == .unlocked }
        #expect(owner.prompts == 3 && !session.isLocked)
    }
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func privateGateCanCancelRemovalWithoutUnlockingOrAuthenticating(increased: Bool) async throws {
    for dark in [false, true] {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        let store = LibraryStore(root: directory, scope: .protected)
        let owner = SceneOwner()
        let session = WindowSession(scope: .protected, authenticator: owner)
        let surface = PrivateWindowSurface()
        let candidate = WindowProtection(session: session, visible: { true }, cover: surface.cover)
        let protection = try #require(candidate)
        let reading = PrivateReading(protection: protection, surface: surface, store: store)
        let windows = PrivateWindows(
            application: NotificationCenter(), workspace: NotificationCenter(),
            distributed: NotificationCenter())
        let host = ShieldedHost(dark: dark) {
            PrivateReader(reading: reading, windows: windows, restoration: .constant(nil))
                .transformEnvironment(\.self) { values in
                    if increased {
                        values._colorSchemeContrast = .increased
                        #expect(values.colorSchemeContrast == .increased)
                    }
                }
        }
        defer {
            reading.reader.close()
            host.window.close()
            try? FileManager.default.removeItem(at: directory)
        }
        try await host.settle { host.element("private.unlock") != nil }
        #expect(host.fits("private.remove"))
        try #require(host.press("private.remove"))
        try await host.settle { host.element("private.remove.confirm") != nil }
        for item in ["title", "scope", "limits", "confirm", "cancel"] {
            #expect(host.fits("private.remove." + item))
        }
        #expect(host.element("private.unlock") == nil && host.element("private.setup") == nil)
        for (code, characters) in [(53, "\u{1B}"), (36, "\r")] {
            if code == 36 {
                try #require(host.press("private.remove"))
                try await host.settle { host.element("private.remove.confirm") != nil }
            }
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: 0, windowNumber: host.window.windowNumber, context: nil,
                    characters: characters, charactersIgnoringModifiers: characters,
                    isARepeat: false, keyCode: UInt16(code)))
            host.window.sendEvent(event)
            try await host.settle { host.element("private.unlock") != nil }
            #expect(owner.prompts == 0 && session.isLocked)
        }
        #expect(host.element("private.remove.confirm") == nil)
    }
}
