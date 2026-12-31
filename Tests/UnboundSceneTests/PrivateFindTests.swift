import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

extension FieldEditorTests {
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
