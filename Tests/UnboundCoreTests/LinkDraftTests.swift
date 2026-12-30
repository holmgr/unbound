import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@MainActor private final class DraftEditor: ReadingSurface {
    var cleared = false
    func clearReading() { cleared = true }
}

@Test @MainActor
func linkDraftPreviewsOnlyTheHostAndNeedsExplicitConsent() throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let entry = try LinkDraft(in: owner)
    let field = DraftEditor()
    try entry.bindEditor(field)
    #expect(entry.host == nil && entry.text.isEmpty && entry.failure == nil)
    #expect(entry.updates == .automatic)
    #expect(throws: LinkFailure.invalidLink) { try entry.submit() }
    let marker = UUID().uuidString
    let address = "https://Manuals.example.com/book?access=\(marker)#p2"
    try entry.edit(address)
    #expect(entry.host == "manuals.example.com" && entry.failure == nil)
    try entry.choose(.manualOnly)
    let request = try entry.submit()
    try request.validate(in: owner)
    let expected = try PublisherURL(address)
    #expect(request.source == expected && request.updates == .manualOnly)
    let redacted = !String(reflecting: request).contains(marker)
    #expect(redacted)
    #expect(entry.text.isEmpty && entry.host == nil && field.cleared)
    #expect(throws: ReadingError.stale) { try entry.submit() }
    #expect(throws: ReadingError.stale) { try entry.edit(address) }
}

@Test @MainActor
func linkDraftRetainsRecoverableErrorsAndRejectsOversizeRatherThanTruncating() throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let entry = try LinkDraft(in: owner)
    for (input, failure) in [
        ("http://example.com/doc", LinkFailure.httpsRequired),
        ("https://user@example.com/doc", .credentials),
        ("https://192.168.0.4/file.pdf", .nonpublic),
        ("https://example.com/a\nb", .invalidLink),
    ] {
        try entry.edit(input)
        #expect(throws: failure) { try entry.submit() }
        #expect(entry.failure == failure && entry.host == nil && !entry.text.isEmpty)
    }
    try entry.edit("https://example.com/" + String(repeating: "o", count: 16_384))
    #expect(entry.text.isEmpty && entry.host == nil && entry.failure == .invalidLink)
    #expect(throws: LinkFailure.invalidLink) { try entry.submit() }
    try entry.edit(" https://manuals.example.com/book\n")
    #expect(entry.host == "manuals.example.com" && entry.failure == nil)
    #expect(try entry.submit().updates == .automatic)
}

@Test @MainActor
func linkDraftAndApprovedRequestsExpireWithTheirIssuingWindow() async throws {
    let account = StorageOwner()
    let owner = WindowSession(scope: .protected, authenticator: account)
    let other = WindowSession(scope: .protected, authenticator: account)
    defer {
        owner.close()
        other.close()
    }
    let address = "https://manuals.example.com/?q=" + UUID().uuidString
    #expect(throws: ReadingError.locked) { try LinkDraft(in: owner, text: address) }
    try await owner.unlock()
    try await other.unlock()
    let accepted = try LinkDraft(in: owner, text: address).submit()
    let entry = try LinkDraft(in: owner, text: address)
    let editor = DraftEditor()
    try entry.bindEditor(editor)
    #expect(throws: ReadingError.stale) { try accepted.validate(in: other) }
    #expect(accepted.host == "manuals.example.com")
    owner.lock()
    #expect(accepted.host == nil)
    #expect(editor.cleared && entry.host == nil && entry.text.isEmpty && entry.failure == nil)
    #expect(throws: ReadingError.locked) { try accepted.validate(in: owner) }
    try await owner.unlock()
    #expect(throws: ReadingError.stale) { try entry.choose(.automatic) }
    #expect(throws: ReadingError.stale) { try entry.submit() }
    #expect(throws: ReadingError.stale) { try accepted.validate(in: owner) }
    let cancelled = try LinkDraft(in: owner, text: address)
    cancelled.clearReading()
    #expect(cancelled.text.isEmpty && cancelled.host == nil)
    #expect(throws: ReadingError.stale) { try cancelled.submit() }
    let visible = try LinkDraft(in: owner, text: address)
    owner.close()
    #expect(visible.text.isEmpty && visible.host == nil)
}

@Test @MainActor
func privateAddressEntryWithholdsBothFieldsWhenTheAlarmIsLate() async throws {
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { owner.close() }
    let clock = FixtureWindowClock()
    let controller = WindowProtection(session: owner, clock: clock, visible: { true }, cover: {})
    let protection = try #require(controller)
    await protection.unlock()?.value
    let address = "https://manuals.example.com/?q=" + UUID().uuidString
    let entry = try LinkDraft(in: owner, text: address)
    let editor = DraftEditor()
    try entry.bindEditor(editor)
    clock.advance(.seconds(299), deliver: false)
    let presented = entry.text == address && entry.host != nil
    try #require(presented)
    clock.advance(.seconds(1), deliver: false)
    let showsAddress = !entry.text.isEmpty
    let showsPublisher = entry.host != nil
    #expect(protection.state == .unlocked && !editor.cleared)
    #expect(!showsAddress)
    #expect(!showsPublisher)
    #expect(throws: ReadingError.locked) { try entry.submit() }
    #expect(editor.cleared)
    await protection.unlock()?.value
    #expect(entry.text.isEmpty && entry.host == nil)
    #expect(throws: ReadingError.stale) { try entry.submit() }
}

@Test @MainActor
func linkDraftWithholdsValidationAndUpdateChoiceBeforeTheIdleAlarm() async throws {
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    let ordinary = WindowSession(scope: .ordinary)
    defer {
        owner.close()
        ordinary.close()
    }
    let clock = FixtureWindowClock()
    let controller = WindowProtection(session: owner, clock: clock, visible: { true }, cover: {})
    let protection = try #require(controller)
    await protection.unlock()?.value
    let entry = try LinkDraft(in: owner)
    let control = try LinkDraft(in: ordinary)
    let editor = DraftEditor()
    try entry.bindEditor(editor)
    for draft in [entry, control] {
        try draft.choose(.manualOnly)
        try draft.edit("http://manuals.example.com/book")
        #expect(throws: LinkFailure.httpsRequired) { try draft.submit() }
    }
    clock.advance(.seconds(299), deliver: false)
    try #require(entry.failure == .httpsRequired && entry.updates == .manualOnly)
    clock.advance(.seconds(1), deliver: false)
    #expect(entry.failure == nil)
    #expect(entry.updates == .automatic)
    #expect(protection.state == .unlocked && !owner.isLocked && !editor.cleared)
    #expect(control.failure == .httpsRequired && control.updates == .manualOnly)

    #expect(throws: ReadingError.locked) { try entry.choose(.automatic) }
    #expect(editor.cleared)
    await protection.unlock()?.value
    let fresh = try LinkDraft(in: owner, text: "https://manuals.example.com/book")
    try fresh.choose(.manualOnly)
    #expect(entry.failure == nil && entry.updates == .automatic)
    #expect(throws: ReadingError.stale) { try entry.choose(.automatic) }
    #expect(throws: ReadingError.stale) { try entry.submit() }
    #expect(try fresh.submit().updates == .manualOnly)
}
