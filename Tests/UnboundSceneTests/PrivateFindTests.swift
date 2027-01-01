import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

extension FieldEditorTests {
    @Test(.hostedScene)
    func privateFindWithholdsRetainedAccessibilityDetailsBeforeTheIdleAlarm() async throws {
        let session = WindowSession(scope: .protected, authenticator: SceneOwner())
        let reader = ReaderWindow(session: session)
        defer { reader.close() }
        let clock = FixtureWindowClock()
        let protection = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
        let controller = try #require(protection)
        await controller.unlock()?.value
        try await session.open(OpenPDF(data: FindManual.pdf(withText: true)))
        try await reader.display.presentCurrent()
        let finder = reader.finder
        try finder.begin()
        let host = ShieldedHost(dark: true) { FindBar(finder: finder) }
        defer { host.window.close() }
        try await host.settle { host.element("find.query") != nil }
        let previous = try #require(host.element("find.query"))
        finder.dismiss()
        try finder.begin()
        try finder.edit("A second impression")
        try await finder.search().value
        try await host.settle { host.element("find.inspect-original") != nil }
        let status = try #require(host.element("find.status"))
        let inspect = try #require(host.element("find.inspect-original"))
        let field = try #require(host.element("find.query"))
        let control = try #require(host.elements().compactMap { $0 as? PrivateFindField.Field }.first)
        let value: Any? = status.accessibilityValue?()
        #expect((value as? String)?.contains("not fully searchable") == true)
        #expect((value as? String)?.contains("Page 2") == true)
        #expect(inspect.accessibilityLabel?()?.contains("Original") == true)
        let query: Any? = field.accessibilityValue?()
        #expect((query as? String)?.isEmpty == false)
        let retired: Any? = previous.accessibilityValue?()
        #expect((retired as? String)?.isEmpty != false)
        let range = NSRange(location: 0, length: 1)
        let character = field.accessibilityString?(for: range)
        #expect(character?.isEmpty == false)

        clock.advance(.seconds(300), deliver: false)
        #expect(!session.isLocked)
        let hidden: Any? = status.accessibilityValue?()
        let hiddenQuery: Any? = field.accessibilityValue?()
        #expect(hidden == nil)
        #expect(inspect.accessibilityLabel?()?.contains("2") != true)
        #expect((hiddenQuery as? String)?.isEmpty != false)
        #expect(field.accessibilityString?(for: range)?.isEmpty != false)
        #expect(control.accessibilityValue()?.isEmpty != false)
        #expect(control.accessibilityString(for: range)?.isEmpty != false)
        #expect(field.accessibilityNumberOfCharacters?() == 0)
        #expect(field.accessibilityAttributedString?(for: range) == nil)
        #expect(field.accessibilityRTF?(for: range) == nil)
        session.lock()
    }

    @Test(.hostedScene)
    func privateFindErasesTheAppKitControlAndEditorOnDismissalOrLock() async throws {
        for lock in [false, true] {
            let session = WindowSession(scope: .protected, authenticator: SceneOwner())
            let reader = ReaderWindow(session: session)
            try await session.unlock()
            let marker = UUID()
            try await session.open(OpenPDF(data: FindManual.pdf(withText: true, sentinel: marker)))
            try await reader.display.presentCurrent()
            let finder = reader.finder
            try finder.begin()
            let host = ShieldedHost(dark: lock) { FindBar(finder: finder) }
            defer {
                session.close()
                host.window.close()
            }
            try await host.settle { (host.window.firstResponder as? NSTextView)?.isFieldEditor == true }
            let editor = try #require(host.window.firstResponder as? NSTextView)
            let field = try #require(
                host.view.subviews.compactMap { $0 as? NSTextField }.first
                    ?? editor.delegate as? NSTextField)
            #expect(field.accessibilityIdentifier() == "find.query")
            #expect(field.accessibilityLabel() == "Find in document")
            #expect(host.element("find.query") != nil)
            #expect(!editor.isAutomaticTextCompletionEnabled && !editor.isContinuousSpellCheckingEnabled)
            #expect(field.usesSingleLineMode && !field.isAutomaticTextCompletionEnabled)
            #expect(field.placeholderString == "Find in document")
            #expect(field.bezelStyle == .roundedBezel && field.delegate === field)
            #expect(!editor.isAutomaticSpellingCorrectionEnabled && !editor.isAutomaticTextReplacementEnabled)
            #expect(!editor.isAutomaticDashSubstitutionEnabled && !editor.isAutomaticQuoteSubstitutionEnabled)
            if #available(macOS 15, *) { #expect(editor.writingToolsBehavior == .none) }
            editor.insertText(marker.uuidString, replacementRange: NSRange(location: 0, length: 0))
            try await host.settle { finder.query == marker.uuidString }
            try await finder.search().value
            #expect(finder.state == .found(page: 0, wrapped: false))
            editor.insertText(
                " Missing", replacementRange: NSRange(location: editor.string.utf16.count, length: 0))
            try await host.settle { finder.query == marker.uuidString + " Missing" }
            try await finder.search().value
            #expect(finder.state == .incomplete(pages: 1, firstPage: 1))
            try await host.settle { host.element("find.inspect-original") != nil }
            #expect(host.element("find.status") != nil)
            let positive = !field.stringValue.isEmpty && !editor.string.isEmpty
            #expect(positive)
            if lock { session.lock() } else { finder.dismiss() }
            let empty = field.stringValue.isEmpty && editor.string.isEmpty && finder.query.isEmpty
            #expect(empty)
            #expect(editor.undoManager?.canUndo != true)
            #expect(finder.focus == nil)
            #expect(finder.pageToInspect == nil)
            try await host.settle {
                host.element("find.inspect-original") == nil && host.element("find.status") == nil
            }
        }
    }
}
