import Foundation
import Testing

@testable import UnboundCore
@testable import UnboundFixtures

// Edit only the permitted excerpts in the authenticated payloads. The focused
// position, window restoration and bookmark must all use the older encoding.
private func storeLegacyExcerpts(_ id: UUID, in files: ManagedFiles, permit: SessionPermit) throws {
    try CatalogDatabase.transaction(files, .write, permit: permit) { db in
        for (kind, expected) in [(CatalogKind.document, 2), (.bookmarks, 1)] {
            let data = try #require(try db.read(id, kind: kind))
            var count = 0
            func legacy(_ value: Any) -> Any {
                if let array = value as? [Any] { return array.map(legacy) }
                guard var object = value as? [String: Any] else { return value }
                guard var context = object["context"] as? [String: Any], context["quote"] is String else {
                    return object.mapValues(legacy)
                }
                context["beforeHeadingLength"] = nil
                context["beforeParagraphDigest"] = nil
                context["afterDigest"] = nil
                context["beforeIsHeading"] = nil
                context["afterIsHeading"] = nil
                context["clipping"] = nil
                count += 1
                object["context"] = context
                return object
            }
            let row = try legacy(JSONSerialization.jsonObject(with: data))
            try #require(count == expected)
            try db.put(JSONSerialization.data(withJSONObject: row), id: id, kind: kind)
        }
    }
}

private enum LegacyMove: CaseIterable, Sendable {
    case knownPredecessor, unknownFollowingRole, unknownPrecedingRole, partialQuote

    var point: SourcePosition {
        switch self {
        case .knownPredecessor, .unknownFollowingRole: SourcePosition(page: 0, offset: 25)
        case .unknownPrecedingRole: SourcePosition(page: 0, offset: 36)
        case .partialQuote: SourcePosition(page: 0, offset: 193)
        }
    }

    func page(updated: Bool) -> ProofPage {
        var page = ProofPage()
        if self == .partialQuote {
            // Only a current record knows that both ends of this excerpt were clipped.
            page.line("110" + String(repeating: "i", count: 380) + "100", y: 640, size: 4)
            return page
        }
        if self == .unknownPrecedingRole { page.line("North quay", y: 680, size: 24, face: .heading) }
        let changedBefore = updated && self == .unknownFollowingRole
        page.line(changedBefore ? "Inspect the mast." : "Inspect the dial.", y: 620)
        page.line("Record the water level at noon.", y: 560)
        page.line(updated && !changedBefore ? "Secure the line." : "Next observation", y: 500)
        return page
    }

    var question: PassageMatch? {
        switch self {
        case .knownPredecessor: nil  // No saved section means the predecessor was ordinary text.
        case .unknownFollowingRole, .partialQuote: .missing(section: nil)
        case .unknownPrecedingRole: .missing(section: SourcePosition(page: 1, offset: 0))
        }
    }
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], LegacyMove.allCases) @MainActor
private func coldLegacyUpdatesAndBookmarksRequireEvidenceForTheMove(scope: Protection, move: LegacyMove)
    async throws
{
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let owner = StorageOwner()
    let store = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let writer = WindowSession(scope: scope, authenticator: owner)
    defer { writer.close() }
    if scope == .protected { try await writer.unlock() }
    let grant = try writer.permit()
    let link = try await store.startLink(
        PublisherURL("https://manuals.example.com/quays"), response: dates.response("public"), permit: grant)
    try await store.append(SyntheticPDF.render([move.page(updated: false)]), to: link.ticket)
    let first = try await store.finishLink(link).item
    try await writer.openSaved(first.id, from: store)
    try await writer.showPage(0, at: move.point)
    let progress = try writer.captureProgress(.focusedNavigation)
    if move == .partialQuote { try #require(progress.record.passage.quote?.utf16.count == 384) }
    try await store.save(progress)
    let bookmark = try await writer.addBookmark(in: store)

    var introduction = ProofPage()
    introduction.line("New introduction.", y: 640)
    let update = SyntheticPDF.render([introduction, move.page(updated: true)])
    let moved = SourcePosition(page: 1, offset: move.point.offset)
    let current = SourcePDF(data: update, permit: grant)
    try #require(try await current.resolve(progress.record.passage) == .exact(moved))
    await current.release()
    let attempt = try await store.prepareRefresh(first.id, permit: grant)
    let transfer = try await store.startResponse(attempt, response: dates.response("public", etag: "\"b\""))
    try await store.append(update, to: transfer.ticket)
    _ = try await store.finishResponse(transfer)
    try await storeLegacyExcerpts(first.id, in: store.files, permit: grant)
    writer.close()

    let cold = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let reader = WindowSession(scope: scope, id: writer.id, authenticator: owner)
    defer { reader.close() }
    if scope == .protected {
        await #expect(throws: ReadingError.locked) { try await reader.reviewSavedUpdate(first.id, in: cold) }
        try await reader.unlock()
    }
    try #require(try await cold.recover(permit: reader.permit()) == RecoveryReport())
    let review = try #require(try await reader.reviewSavedUpdate(first.id, in: cold, restoring: true))
    try #require(review.hasTextContext && review.savedPage == move.point.page)
    let result = try await reader.acceptSavedUpdate(review)
    if let question = move.question {
        try #require(result == .needsChoice(question))
        #expect(throws: ReadingError.empty) { try reader.perform(.read) }
        #expect(try await cold.item(first.id, permit: reader.permit()).revision == first.revision)
        let accepted = try await reader.acceptSavedUpdate(review, resolution: .beginning)
        try #require(accepted == .displayed(review.id))
    } else {
        try #require(result == .displayed(review.id))
        #expect(try reader.perform(.read).anchor == moved)
        try await reader.showPage(0)
    }
    let start = SourcePosition(page: 0, offset: 0)
    try #require(try reader.perform(.read).anchor == start)
    let bookmarks = try await cold.bookmarkRows(reader.bookmarkAccess(in: cold))
    let mark = try #require(bookmarks.rows.first)
    try #require(!mark.isCurrentVersion && mark.id == bookmark.id && mark.position == move.point)
    try #require(bookmarks.excerpts[mark.id]?.visible == progress.record.passage.quote)
    let visit = try await reader.visit(mark, in: cold)
    if let question = move.question {
        #expect(visit == .needsChoice(question))
        #expect(try reader.perform(.read).anchor == start)
    } else {
        #expect(visit == .displayed)
        #expect(try reader.perform(.read).anchor == moved)
    }
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func withdrawalClearsColdLegacyExcerptsAndKeepsTheOriginalLocations(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let saved = try await p.reader.addBookmark(in: p.store)
    let point = try #require(saved.position)
    try await storeLegacyExcerpts(p.first.id, in: p.store.files, permit: p.permit)
    p.reader.close()
    p.manager.close()

    let cold = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    let reader = WindowSession(scope: scope, id: p.reader.id, authenticator: p.owner)
    defer { reader.close() }
    if scope == .protected { try await reader.unlock() }
    let grant = try reader.permit()
    try #require(try await cold.recover(permit: grant) == RecoveryReport())
    let reopened = try await reader.openSaved(p.first.id, from: cold, restoring: true)
    try #require(reopened.revision == p.first.revision && reopened.anchor == point)
    let original = try reopened.page.passage(at: point)
    let bookmarks = try await cold.bookmarkRows(reader.bookmarkAccess(in: cold))
    let excerpt = try #require(bookmarks.excerpts[saved.id])
    try #require(excerpt.visible != nil)
    let attempt = try await cold.prepareRefresh(p.first.id, permit: grant)
    p.dates.advance(30)
    let result = try await cold.validateFixture(
        attempt, dates: p.dates, headers: ["Cache-Control": "no-store"])
    #expect(result == .onlineOnly)
    #expect(excerpt.visible == nil)
    let files = await cold.files
    try CatalogDatabase.transaction(files, .read, permit: grant) { db in
        // Check the persisted row before the journal can restrict it on read.
        let payload = try #require(try db.read(p.first.id))
        let history = try #require(try JSONDecoder().decode(StoredDocument.self, from: payload).history)
        let focused = try #require(history.focused[p.first.revision])
        let window = try #require(history.windows[reader.id])
        let mark = try #require(try db.storedBookmarks(p.first.id)?.entries.first)
        #expect(mark.id == saved.id && mark.revision == p.first.revision)
        for passage in [focused.passage, window.passage, mark.passage] {
            #expect(passage.position == point)
            #expect(passage.block == original.block && passage.bounds == original.bounds)
            #expect(passage.quote == nil && passage.section == nil)
        }
    }
}

@Test(
    .libraryFixture, arguments: [Protection.ordinary, .protected],
    ["no-store", "no-cache", "must-revalidate"])
@MainActor
func withdrawalDropsLongParagraphEvidenceWithTheExcerpt(scope: Protection, policy: String) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let saved = try await p.reader.addBookmark(in: p.store)
    let point = try #require(saved.position)
    let files = await p.store.files
    func verify(withdrawn: Bool) throws {
        try CatalogDatabase.transaction(files, .read, permit: p.permit) { db in
            let payload = try #require(try db.read(p.first.id))
            let history = try #require(try JSONDecoder().decode(StoredDocument.self, from: payload).history)
            let focused = try #require(history.focused[p.first.revision])
            let window = try #require(history.windows[p.reader.id])
            let mark = try #require(try db.storedBookmarks(p.first.id)?.entries.first)
            try #require(mark.id == saved.id)
            for passage in [focused.passage, window.passage, mark.passage] {
                #expect(passage.position == point)
                let data = try JSONEncoder().encode(passage)
                let row = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                if withdrawn {
                    #expect(row["context"] == nil)
                } else {
                    let context = try #require(row["context"] as? [String: Any])
                    try #require((context["before"] as? String)?.count == 96)
                    try #require(context["beforeIsHeading"] as? Bool == false)
                    #expect(context["beforeParagraphDigest"] != nil)
                    try #require((context["after"] as? String)?.count == 96)
                    #expect(context["afterDigest"] != nil)
                }
            }
        }
    }
    try verify(withdrawn: false)
    let attempt = try await p.store.prepareRefresh(p.first.id, permit: p.permit)
    p.dates.advance(30)
    _ = try await p.store.validateFixture(attempt, dates: p.dates, headers: ["Cache-Control": policy])
    try verify(withdrawn: true)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func coldUpdatesAndBookmarksRejectChangedHeadingPrefixes(scope: Protection, legacy: Bool) async throws {
    let suffix =
        " quay installation and maintenance procedure for automatic tide monitoring equipment during the winter season"
    try #require(suffix.count >= 96 && suffix.count < 150)
    try await checkRemovedHeading(
        scope, legacy: legacy, selected: "North" + suffix, retained: "South" + suffix)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func coldUpdatesAndBookmarksRequireChoiceAfterLengthChange(scope: Protection, legacy: Bool) async throws {
    let prefix = String(repeating: "i", count: 157) + " 10"
    let suffix = " bar " + String(repeating: "l", count: 90)
    let selected = prefix + suffix
    let retained = prefix + "0" + suffix
    try #require(selected.count == 255 && retained.count == 256)
    try #require(selected.prefix(160) == retained.prefix(160) && selected.suffix(96) == retained.suffix(96))
    try await checkRemovedHeading(
        scope, legacy: legacy, selected: selected, retained: retained, following: "Leave the cover open.")
}

@MainActor private func checkRemovedHeading(
    _ scope: Protection, legacy: Bool, selected: String, retained: String, following: String? = nil
) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let owner = StorageOwner()
    let store = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let writer = WindowSession(scope: scope, authenticator: owner)
    defer { writer.close() }
    if scope == .protected { try await writer.unlock() }
    let grant = try writer.permit()
    let link = try await store.startLink(
        PublisherURL("https://manuals.example.com/quays"), response: dates.response("public"), permit: grant)
    let instruction = "Record the water level at noon."
    let closing = "Close the cover."
    func page(_ label: String, heading: Bool, after: String?) -> ProofPage {
        var page = ProofPage()
        let size = label.count >= 160 ? 3 : 5
        let titleSize = label.count >= 160 ? 5 : 8
        page.line(label, y: 680, size: heading ? titleSize : size, face: heading ? .heading : .serif)
        page.line(instruction, y: 560, size: size)
        if let after { page.line(after, y: 500, size: size) }
        return page
    }
    let original = SyntheticPDF.render([
        page(selected, heading: true, after: closing),
        page(retained, heading: true, after: following ?? closing),
    ])
    let initial = SourcePDF(data: original, permit: grant)
    let firstPage = try await initial.readingPage(at: 0)
    let point = try #require(firstPage.blocks.first { $0.text == instruction }?.id)
    let saved = try firstPage.passage(at: point)
    try #require(saved.section == String(selected.prefix(160)) && firstPage.blocks.first?.text == selected)
    let secondPage = try await initial.readingPage(at: 1)
    try #require(secondPage.hasCompleteText && secondPage.blocks.first?.text == retained)
    try #require(try await initial.resolve(saved) == .exact(point))
    try await store.append(original, to: link.ticket)
    let first = try await store.finishLink(link).item
    try await writer.openSaved(first.id, from: store)
    try await writer.showPage(0, at: point)
    try await store.save(writer.captureProgress(.focusedNavigation))
    let bookmark = try await writer.addBookmark(in: store)
    let update = SyntheticPDF.render([
        ProofPage(), page(retained, heading: false, after: following == nil ? closing : nil),
    ])
    let newPage = try await SourcePDF(data: update, permit: grant).readingPage(at: 1)
    try #require(newPage.blocks.first?.text == retained && newPage.blocks.first?.kind == .body)
    try #require(newPage.hasCompleteText && newPage.blocks.contains { $0.text == instruction })
    let attempt = try await store.prepareRefresh(first.id, permit: grant)
    let transfer = try await store.startResponse(attempt, response: dates.response("public", etag: "\"b\""))
    try await store.append(update, to: transfer.ticket)
    _ = try await store.finishResponse(transfer)
    if legacy { try await storeLegacyExcerpts(first.id, in: store.files, permit: grant) }
    writer.close()
    let cold = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let reader = WindowSession(scope: scope, id: writer.id, authenticator: owner)
    defer { reader.close() }
    if scope == .protected { try await reader.unlock() }
    try #require(try await cold.recover(permit: reader.permit()) == RecoveryReport())
    let review = try #require(try await reader.reviewSavedUpdate(first.id, in: cold, restoring: true))
    try #require(review.hasTextContext && review.savedPage == point.page)
    let question = PassageMatch.missing(section: nil)
    let result = try await reader.acceptSavedUpdate(review)
    #expect(result == .needsChoice(question))
    #expect(throws: ReadingError.empty) { try reader.perform(.read) }
    #expect(try await cold.item(first.id, permit: reader.permit()).revision == first.revision)
    let accepted = try await reader.acceptSavedUpdate(review, resolution: .beginning)
    try #require(accepted == .displayed(review.id))
    let start = SourcePosition(page: 0, offset: 0)
    try #require(try reader.perform(.read).anchor == start)
    let mark = try #require(try await reader.bookmarks(in: cold).first)
    try #require(mark.id == bookmark.id && !mark.isCurrentVersion && mark.position == point)
    #expect(try await reader.visit(mark, in: cold) == .needsChoice(question))
    #expect(try reader.perform(.read).anchor == start)
}
