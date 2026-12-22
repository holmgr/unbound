import AppKit
import Testing
import UnboundCore
import UnboundFixtures
import WebKit

@testable import RenderComparison

@Test @MainActor
func isolatedWebContentCanFindTheSamePassageAndCannotNavigateAway() async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    let reading = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let slice = try await owner.slice(pages: 0..<4, for: reading.revision)
    let reader = WebReaderTrial(frame: NSRect(x: 0, y: 0, width: 900, height: 450), owner: owner)
    let window = NSWindow(
        contentRect: reader.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer { window.close() }
    for scheme in [Scheme.light, .dark] {
        try reader.display(slice, scheme: scheme, increasedContrast: false)
        let web = try #require(reader.web)
        #expect(!web.configuration.websiteDataStore.isPersistent)
        #expect(!web.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        #expect(!web.configuration.preferences.javaScriptCanOpenWindowsAutomatically)
        #expect(web.configuration.userContentController.userScripts.isEmpty)
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while !reader.ready && !reader.failed && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(reader.ready)
        #expect(web.url?.absoluteString == "about:blank")
        #expect(try await reader.find("Compare the two readings before you leave."))
        #expect(try await !reader.find("Not in the field guide"))
        let before = reader.deniedNavigations
        let request = URLRequest(url: try #require(URL(string: "data:text/html,another-page")))
        web.load(request)
        let limit = ContinuousClock.now.advanced(by: .seconds(4))
        while reader.deniedNavigations == before && ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(reader.deniedNavigations == before + 1)
        #expect(web.url?.absoluteString == "about:blank")
    }
    owner.close()
    #expect(reader.web == nil)
    #expect(!reader.ready && reader.subviews.isEmpty)
    await #expect(throws: ReadingError.closed) { try await reader.find("Compare") }
    #expect(throws: ReadingError.closed) {
        try reader.display(slice, scheme: .dark, increasedContrast: false)
    }
}
