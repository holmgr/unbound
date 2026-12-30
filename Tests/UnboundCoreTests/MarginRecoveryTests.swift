import Foundation
import Testing

@testable import UnboundCore
@testable import UnboundFixtures

private let secondStep = "2. Record the water level at noon."
private let north = "1. Open the north valve."
private let south = "1. Open the south valve."
private let savedStep = SourcePosition(page: 0, offset: north.utf16.count + 1)

private func checklist(_ step: String, _ following: String = secondStep) -> ProofPage {
    var page = ProofPage()
    page.line(step, y: 750, size: 10)
    page.line(following, y: 680, size: 10)
    return page
}

private let bothValves = SyntheticPDF.render([checklist(north), checklist(south)])
private let onlySouth = SyntheticPDF.render([checklist(south, "2. Test the alarm."), checklist(south)])

@Test(arguments: [south, "1) Open the south valve.", "- Open the south valve."]) @MainActor
func repeatedListItemsKeepTheirSourcePositionsAndContradictoryContext(first: String) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let original = SourcePDF(data: bothValves, permit: permit)
    let saved = try await original.readingPage(at: 0).passage(at: savedStep)
    try #require(saved.quote == secondStep && saved.section == nil)
    try #require(try await original.resolve(saved) == .exact(savedStep))

    let pages = [checklist(first, "2. Test the alarm."), checklist(first)]
    let updated = SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
    let page = try await updated.readingPage(at: 1)
    #expect(page.blocks.map(\.text) == [first, secondStep])
    #expect(page.blocks.map(\.kind) == [.listItem, .listItem])
    #expect(page.blocks.first?.id == SourcePosition(page: 1, offset: 0))
    #expect(page.warning == nil && page.hasCompleteText)
    #expect(try await updated.resolve(saved) == .missing(section: nil))
    let single = SourcePDF(data: SyntheticPDF.render([checklist(first)]), permit: permit)
    let retained = try await single.readingPage(at: 0).passage(at: SourcePosition(page: 0, offset: 0))
    #expect(try await updated.resolve(retained) == .exact(SourcePosition(page: 1, offset: 0)))
}

@Test(.libraryFixture) @MainActor
func aRepeatedChecklistCannotRedirectLocalProgressOrAnOldBookmark() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Checklists.pdf")
    try bothValves.write(to: file)
    let files = LocalFiles()
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let original = try await owner.openFile(file, using: files)
    try await owner.showPage(0, at: savedStep)
    let document = try await owner.rememberLocal(in: store, using: files)
    let saved = try await owner.addBookmark(in: store)
    try replaceFile(file, contents: onlySouth)
    let offer = try #require(try await owner.replacement(using: files))
    let result = try await owner.acceptReplacement(offer, using: files)
    #expect(try owner.perform(.read).anchor == savedStep)
    #expect(try await store.localFile(document, permit: owner.permit()).current == original.revision)
    try #require(result == .needsChoice(.missing(section: nil)))

    try await owner.acceptReplacement(offer, using: files, resolution: .beginning)
    let start = SourcePosition(page: 0, offset: 0)
    let mark = try #require(try await owner.bookmarks(in: store).first)
    try #require(mark.id == saved.id && !mark.isCurrentVersion && mark.position == savedStep)
    #expect(try await owner.visit(mark, in: store) == .needsChoice(.missing(section: nil)))
    #expect(try owner.perform(.read).anchor == start)
    #expect(try await owner.bookmarks(in: store).first?.position == savedStep)
    #expect(try Data(contentsOf: file) == onlySouth)
}

@Test(.libraryFixture) @MainActor
func aRepeatedChecklistRequiresAChoiceBeforeChangingTheLinkedDefault() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let link = try await store.startLink(
        PublisherURL("https://manuals.example.com/checklist"), response: dates.response("public"),
        permit: permit)
    try await store.append(bothValves, to: link.ticket)
    let original = try await store.finishLink(link).item
    try await owner.openSaved(original.id, from: store)
    try await owner.showPage(0, at: savedStep)
    let attempt = try await store.prepareRefresh(original.id, permit: permit)
    let transfer = try await store.startResponse(attempt, response: dates.response("public", etag: "\"b\""))
    try await store.append(onlySouth, to: transfer.ticket)
    _ = try await store.finishResponse(transfer)
    let update = try #require(try await owner.revisionChoices(in: store).first)
    try await owner.later(update, in: store)
    let result = try await owner.activate(update, in: store)
    #expect(try owner.perform(.read).anchor == savedStep)
    #expect(try await store.item(original.id, permit: permit).revision == original.revision)
    try #require(result == .needsChoice(.missing(section: nil)))
    #expect(try await owner.activate(update, in: store, resolution: .beginning) == .displayed(update.id))
    #expect(try owner.perform(.read).anchor == SourcePosition(page: 0, offset: 0))
    #expect(try await store.item(original.id, permit: permit).revision == update.id)
}

private enum NumberStyle: CaseIterable, Sendable {
    case smaller, italic, smallerItalic
}

@Test(arguments: NumberStyle.allCases) @MainActor
private func aDifferentMarginStyleCannotSupplyTheEndOfAnInstruction(style: NumberStyle) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let point = SourcePosition(page: 0, offset: 0)
    var instruction = ProofPage()
    instruction.line("Disconnect pump 1", y: 560)
    let original = SourcePDF(data: SyntheticPDF.render([instruction]), permit: permit)
    let saved = try await original.readingPage(at: 0).passage(at: point)
    try #require(saved.quote == "Disconnect pump 1")
    let size = style == .italic ? 14 : 9
    let face: ProofPage.Face = style == .smaller ? .serif : .italic
    func source(footer: Int, extra: [ProofPage] = []) -> SourcePDF {
        var first = ProofPage()
        first.line("Disconnect pump", y: 68)
        first.line("1", y: footer, size: size, face: face)
        var next = ProofPage()
        next.line("2 before servicing the engine.", y: 680)
        next.line("2", y: footer, size: size, face: face)
        return SourcePDF(data: SyntheticPDF.render([first, next] + extra), permit: permit)
    }

    let control = source(footer: 32)
    try #require(try await control.resolve(saved) == .missing(section: nil))
    let next = SourcePosition(page: 1, offset: 0)
    let continuing = try await control.readingPage(at: 1).passage(at: next)
    let update = source(footer: 48)
    let page = try await update.readingPage(at: 0)
    #expect(page.blocks.map(\.text) == ["Disconnect pump", "1"])
    #expect(page.blocks.last?.id == SourcePosition(page: 0, offset: 16))
    #expect(page.warning == .complexLayout && page.hasCompleteText)
    #expect(try await update.resolve(saved) == .missing(section: nil))
    #expect(try await update.resolve(continuing) == .exact(next))

    // A real instruction could also wrap onto a differently styled number.
    // Only the intact copy is mapped, and the reader must confirm it.
    let duplicate = source(footer: 48, extra: [instruction])
    #expect(try await duplicate.resolve(saved) == .ambiguous([SourcePosition(page: 2, offset: 0)]))
}

@Test(arguments: [false, true], [0, 1]) @MainActor
func alignedPageNumbersCannotSupplyAQuantityInTheBodyTypeface(top: Bool, index: Int) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let number = String(index + 1)
    let words = top ? "bar is the safe limit." : "Disconnect pump"
    let quote = top ? "\(number) \(words)" : "\(words) \(number)"
    var old = ProofPage()
    old.line(quote, y: 680)
    let original = SourcePDF(data: SyntheticPDF.render([old]), permit: permit)
    let saved = try await original.readingPage(at: 0).passage(at: SourcePosition(page: 0, offset: 0))
    let y = top ? 750 : 48
    func source(otherY: Int, afterCover: Bool = false) -> SourcePDF {
        var page = ProofPage()
        page.line(words, y: top ? y - 20 : y + 20)
        page.line(number, y: y)
        var other = ProofPage()
        other.line("Additional settings.", y: 600)
        other.line(String(afterCover ? 3 : 2 - index), y: otherY, x: 310)
        if afterCover {
            var cover = ProofPage()
            cover.line("Pump installation", y: 680, size: 20, face: .heading)
            return SourcePDF(data: SyntheticPDF.render([cover, page, other]), permit: permit)
        }
        let pages = index == 0 ? [page, other] : [other, page]
        return SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
    }

    // A genuine same-style wrap stays readable without a matching number row.
    let wrap = source(otherY: y - 8)
    #expect(try await wrap.readingPage(at: index).blocks.map(\.text) == [quote])
    #expect(try await wrap.resolve(saved) == .exact(SourcePosition(page: index, offset: 0)))
    let numbered = source(otherY: y)
    let page = try await numbered.readingPage(at: index)
    #expect(page.blocks.map(\.text) == (top ? [number, words] : [words, number]))
    #expect(page.warning == .complexLayout && page.hasCompleteText)
    #expect(try await numbered.resolve(saved) == .missing(section: nil))
    if index == 1 {
        // A cover has no number. The next page is the only evidence for the row.
        let manual = source(otherY: y, afterCover: true)
        let second = try await manual.readingPage(at: index)
        #expect(second.blocks.map(\.text) == (top ? [number, words] : [words, number]))
        #expect(second.warning == .complexLayout && second.hasCompleteText)
        #expect(try await manual.resolve(saved) == .missing(section: nil))
        let unnumbered = source(otherY: y - 8, afterCover: true)
        #expect(try await unnumbered.readingPage(at: index).blocks.map(\.text) == [quote])
    }
}

@Test @MainActor
func aRetainedFooterCannotChangeTheIndentOfAnUnrelatedParagraph() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let quote = "Move the lever to the right stop."
    func source(footer: Int) -> SourcePDF {
        var first = ProofPage()
        first.line("Move the lever to", y: 150)
        first.line("the right stop.", y: 130, x: 86)
        first.line("Check the gauge.", y: 62, size: 10)
        first.line("1", y: footer, size: 8, face: .italic)
        var other = ProofPage()
        other.line(quote, y: 580)
        return SourcePDF(data: SyntheticPDF.render([first, other]), permit: permit)
    }

    // The 14-point indent fits the body type. Including the footer in the
    // median changes the estimate to 10 points and splits the paragraph.
    let before = source(footer: 32)
    let start = SourcePosition(page: 0, offset: 0)
    let wrapped = SourcePosition(page: 0, offset: 22)
    let original = try await before.readingPage(at: 0)
    try #require(original.blocks.map(\.text) == [quote, "Check the gauge."])
    let update = source(footer: 48)
    let page = try await update.readingPage(at: 0)
    #expect(page.blocks.map(\.text) == [quote, "Check the gauge.", "1"])
    #expect(page.blocks.first?.fragments.count == 2)
    #expect(page.warning == .complexLayout && page.hasCompleteText)
    for point in [start, wrapped] {
        let saved = try original.passage(at: point)
        try #require(saved.quote == quote)
        try #require(try await before.resolve(saved) == .exact(point))
        #expect(try await update.resolve(saved) == .exact(point))
    }
}

@Test(arguments: [false, true]) @MainActor
func aSuppressedFirstLineCannotEraseAConflictingPredecessor(heading: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let quote = "Record the pressure."
    func page(_ label: String, _ main: String, top: Int = 750) -> ProofPage {
        var page = ProofPage()
        page.line(label, y: top, size: 10, face: heading ? .heading : .serif)
        page.line(main, y: 680, size: heading ? 6 : 10)
        if heading { page.line("Close the valve.", y: 620, size: 6) }
        return page
    }

    let first = page("North inlet", quote)
    let second = page("South inlet", quote)
    let original = SourcePDF(data: SyntheticPDF.render([first, second]), permit: permit)
    let point = SourcePosition(page: 0, offset: 12)
    let other = SourcePosition(page: 1, offset: 12)
    let north = try await original.readingPage(at: 0).passage(at: point)
    let south = try await original.readingPage(at: 1).passage(at: other)
    try #require(north.quote == quote && north.section == (heading ? "North inlet" : nil))
    try #require(try await original.resolve(north) == .exact(point))
    func update(top: Int) -> SourcePDF {
        let next = page("South inlet", "Wait for the light.", top: top)
        return SourcePDF(data: SyntheticPDF.render([second, next]), permit: permit)
    }
    let separated = update(top: 745)
    #expect(try await separated.resolve(north) == .missing(section: nil))
    let aligned = update(top: 750)
    #expect(try await aligned.readingPage(at: 0).blocks.first?.text == quote)
    #expect(try await aligned.resolve(north) == .ambiguous([point]))
    #expect(try await aligned.resolve(south) == .exact(point))
}

@Test @MainActor
func aSuppressedLineCannotConfirmOnlyTheTailOfThePreviousParagraph() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let ending = String(repeating: "i", count: 96)
    let quote = "Record the pressure."
    let old = checklist("North " + ending, quote)
    let original = SourcePDF(data: SyntheticPDF.render([old]), permit: permit)
    let saved = try await original.readingPage(at: 0).passage(at: SourcePosition(page: 0, offset: 103))
    try #require(saved.quote == quote && saved.section == nil)
    let update = SourcePDF(
        data: SyntheticPDF.render([checklist(ending, quote), checklist(ending, "Wait for the light.")]),
        permit: permit)
    #expect(try await update.resolve(saved) == .ambiguous([SourcePosition(page: 0, offset: 97)]))
}

@Test @MainActor
func aRepeatedMarginLabelCannotBecomeAUniqueSectionOnOnePage() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    var old = ProofPage()
    old.line("Harbor", y: 680, size: 24, face: .heading)
    old.line("Log the result.", y: 615)
    let original = SourcePDF(data: SyntheticPDF.render([old]), permit: permit)
    let point = SourcePosition(page: 0, offset: 7)
    let saved = try await original.readingPage(at: 0).passage(at: point)
    try #require(saved.section == "Harbor" && saved.quote == "Log the result.")
    func update(bodyY: Int, label: String = "Harbor") -> SourcePDF {
        var first = ProofPage()
        first.line(label, y: 750, size: 10, face: .heading)
        first.line("Read the instrument.", y: bodyY, size: 10)
        first.line("Repeat in the morning.", y: 620, size: 10)
        var second = ProofPage()
        second.line("Harbor", y: 750, size: 10, face: .heading)
        second.line("Check the eastern station.", y: bodyY, size: 6)
        second.line("Write down the water level.", y: 620, size: 6)
        return SourcePDF(data: SyntheticPDF.render([first, second]), permit: permit)
    }

    let before = update(bodyY: 680)
    let body = try await before.readingPage(at: 0).passage(at: point)
    try #require(body.quote == "Read the instrument.")
    #expect(try await before.resolve(body) == .exact(point))
    #expect(try await before.resolve(saved) == .missing(section: nil))
    let closer = update(bodyY: 736)
    #expect(
        try await closer.readingPage(at: 0).blocks.map(\.text) == [
            "Harbor", "Read the instrument.", "Repeat in the morning.",
        ])
    #expect(try await closer.readingPage(at: 1).blocks.first?.kind == .title)
    #expect(try await closer.resolve(body) == .ambiguous([point]))
    #expect(try await closer.resolve(saved) == .missing(section: nil))
    let unique = update(bodyY: 736, label: "Channel")
    #expect(try await unique.resolve(saved) == .missing(section: SourcePosition(page: 1, offset: 0)))
}

@Test(arguments: [false, true], [false, true]) @MainActor
func hidingOneOfTwoMatchingLabelsCannotBreakATie(heading: Bool, reverse: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let quote = "Record the pressure."
    func page(_ text: String, top: Int) -> ProofPage {
        var p = ProofPage()
        p.line("North inlet", y: top, size: 10, face: heading ? .heading : .serif)
        p.line(text, y: 680, size: heading ? 6 : 10)
        p.line("Close the valve.", y: 620, size: heading ? 6 : 10)
        return p
    }
    let first = page(quote, top: 750)
    let filler = page("Wait for the light.", top: 750)
    let copy = page(quote, top: 740)
    let original = SourcePDF(data: SyntheticPDF.render([first]), permit: permit)
    let start = SourcePosition(page: 0, offset: 12)
    let saved = try await original.readingPage(at: 0).passage(at: start)
    try #require(saved.quote == quote && saved.section == (heading ? "North inlet" : nil))
    let pages = reverse ? [copy, filler, first] : [first, filler, copy]
    let update = SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
    let suppressed = try await update.readingPage(at: reverse ? 2 : 0)
    let shown = try await update.readingPage(at: reverse ? 0 : 2)
    try #require(suppressed.blocks.first?.text == quote && shown.blocks.first?.text == "North inlet")
    let last = SourcePosition(page: 2, offset: 12)
    #expect(try await update.resolve(saved) == .ambiguous([start, last]))
}

@Test(arguments: [false, true], [false, true]) @MainActor
func aHeaderHiddenAtCaptureOrBeyondTheFirstLineCannotPickACopy(prelude: Bool, reverse: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let quote = "Record the pressure."
    func page(_ text: String, top: Int, label: String = "North inlet") -> ProofPage {
        var p = ProofPage()
        p.line(label, y: top, size: 10, face: .heading)
        if prelude { p.line("Open the gauge.", y: 700, size: 6) }
        p.line(text, y: 660, size: 6)
        p.line("Close the valve.", y: 610, size: 6)
        return p
    }
    func source(_ pages: [ProofPage]) -> SourcePDF {
        SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
    }
    let hidden = page(quote, top: 750)
    let filler = page("Wait for the light.", top: 750)
    let visible = page(quote, top: 740)
    let first = SourcePosition(page: 0, offset: prelude ? 35 : 19)
    let last = SourcePosition(page: 2, offset: first.offset)
    let pages = reverse ? [visible, filler, hidden] : [hidden, filler, visible]
    let update = source(pages)
    for (original, section) in [(source([hidden, filler]), nil), (source([visible]), "North inlet")] {
        let saved = try await original.readingPage(at: 0).passage(at: first)
        try #require(saved.section == section && saved.quote == quote)
        #expect(try await original.resolve(saved) == .exact(first))
        #expect(try await update.resolve(saved) == .ambiguous([first, last]))
    }
    let north = try await source([visible]).readingPage(at: 0).passage(at: first)
    let south = source([
        page(quote, top: 750, label: "South inlet"),
        page("Wait for the light.", top: 750, label: "South inlet"),
    ])
    #expect(try await south.resolve(north) == .ambiguous([first]))
}

@Test(arguments: [false, true], [false, true]) @MainActor
func revealingAHeaderCannotFavorAnUnlabelledCopy(prelude: Bool, heading: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let quote = "Record the pressure."
    func page(_ top: Int?, _ text: String, after: String = "Close the valve.") -> ProofPage {
        var page = ProofPage()
        if let top { page.line("North inlet", y: top, size: heading ? 11 : 9, face: .heading) }
        if prelude { page.line("Open the gauge.", y: 680, size: 9) }
        page.line(text, y: 630, size: 9)
        page.line(after, y: 590, size: 9)
        return page
    }
    func source(_ pages: [ProofPage]) -> SourcePDF {
        SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
    }
    let hidden = page(750, quote)
    let filler = page(750, "Inspect the regulator.")
    let copy = page(nil, quote)
    let original = source([hidden, filler])
    let first = SourcePosition(page: 0, offset: prelude ? 35 : 19)
    let last = SourcePosition(page: 2, offset: prelude ? 23 : 7)
    let initial = try await original.readingPage(at: 0)
    try #require(initial.suppressedLines == ["North inlet"])
    let saved = try initial.passage(at: first)
    try #require(saved.section == nil && saved.quote == quote)
    try #require(try await original.resolve(saved) == .exact(first))
    try #require(try await source([hidden, filler, copy]).resolve(saved) == .ambiguous([first, last]))

    let visible = page(740, quote)
    let update = source([visible, filler, copy])
    let shown = try await update.readingPage(at: 0)
    try #require(shown.runningHeader == nil && shown.blocks.first?.text == "North inlet")
    try #require(try shown.passage(at: first).section == (heading ? "North inlet" : nil))
    #expect(try await update.resolve(saved) == .ambiguous([first, last]))
    #expect(try await source([visible, filler]).resolve(saved) == .exact(first))
    let different = page(740, quote, after: "Record the time.")
    #expect(try await source([different, filler, copy]).resolve(saved) == .exact(last))
}

@Test @MainActor
func aVisibleHeadingEndsTheInfluenceOfAHiddenLabel() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    func page(_ label: String, _ text: String) -> ProofPage {
        var p = ProofPage()
        p.line(label, y: 750, size: 10, face: .heading)
        p.line("Pump controls", y: 700, size: 10, face: .heading)
        p.line("Open the gauge.", y: 650, size: 6)
        p.line(text, y: 600, size: 6)
        p.line("Close the valve.", y: 550, size: 6)
        return p
    }
    let quote = "Record the pressure."
    let original = SourcePDF(data: SyntheticPDF.render([page("North inlet", quote)]), permit: permit)
    let selected = try await original.readingPage(at: 0)
    let point = try #require(selected.blocks.first { $0.text == quote }?.id)
    let saved = try selected.passage(at: point)
    try #require(saved.section == "Pump controls")
    let update = SourcePDF(
        data: SyntheticPDF.render([page("South inlet", quote), page("South inlet", "Wait for the light.")]),
        permit: permit)
    let first = try await update.readingPage(at: 0)
    try #require(first.suppressedLines == ["South inlet"] && first.blocks.first?.text == saved.section)
    #expect(try await update.resolve(saved) == .exact(point))
}
