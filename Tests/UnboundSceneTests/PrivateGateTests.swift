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
        let host = ShieldedHost(dark: dark) { PrivateGate(protection: policy, surface: surface) }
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
