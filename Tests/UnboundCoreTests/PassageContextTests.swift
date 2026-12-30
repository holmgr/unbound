import Foundation
import Testing

@testable import UnboundCore
@testable import UnboundFixtures

private func quay(
    _ heading: String?, before: String? = "Inspect the dial.", after: String? = "Close the cover.",
    includeQuote: Bool = true, quote: String = "Record the water level at noon."
) -> ProofPage {
    var page = ProofPage()
    if let heading { page.line(heading, y: 680, size: 24, face: .heading) }
    if let before { page.line(before, y: 620) }
    if includeQuote { page.line(quote, y: 560) }
    if let after { page.line(after, y: 500) }
    return page
}

private func beforeNextHeading(_ instruction: String, section: String? = nil) -> ProofPage {
    var page = quay(section, before: instruction, after: nil)
    page.line("Next observation", y: 500, size: 18, face: .heading)
    return page
}

private func labeledObservation(
    _ label: String, heading: Bool, section: String? = nil, closing: String = "Close the cover.",
    closingHeading: Bool = false
) -> ProofPage {
    var page = ProofPage()
    if let section { page.line(section, y: 680, size: 10, face: .heading) }
    page.line(label, y: 620, size: heading ? 10 : 6, face: heading ? .heading : .serif)
    page.line("Record the water level at noon.", y: 560, size: 6)
    page.line(closing, y: 500, size: closingHeading ? 10 : 6, face: closingHeading ? .heading : .serif)
    return page
}

private func withoutNeighborRoles(_ passage: Passage) throws -> Passage {
    let data = try JSONEncoder().encode(passage)
    var saved = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var context = try #require(saved["context"] as? [String: Any])
    context["beforeIsHeading"] = nil
    context["afterIsHeading"] = nil
    context["beforeHeadingLength"] = nil
    context["beforeParagraphDigest"] = nil
    context["afterDigest"] = nil
    saved["context"] = context
    return try JSONDecoder().decode(Passage.self, from: JSONSerialization.data(withJSONObject: saved))
}

// Equal-length headings and paragraphs keep the quote at the same offset.
private enum Conflict: CaseIterable, Sendable {
    case heading, neighbors, repeatedHeading, removedSection, precedingHeading, followingHeading
    case restyledFollowing, restyledInSection, beforeOnly, afterOnly, longerValue

    var intended: ProofPage {
        switch self {
        case .heading, .neighbors: quay("North quay")
        case .longerValue: quay(nil, quote: "Target pressure 10")
        case .repeatedHeading, .removedSection: quay("North quay", after: nil)
        case .precedingHeading: quay("North quay", before: nil)
        case .followingHeading, .restyledFollowing: beforeNextHeading("Inspect the dial.")
        case .restyledInSection: beforeNextHeading("Inspect the dial.", section: "North quay")
        case .beforeOnly: quay(nil, after: nil)
        case .afterOnly: quay(nil, before: nil)
        }
    }

    var survivor: ProofPage {
        switch self {
        case .heading: quay("South quay")
        case .longerValue: quay(nil, quote: "Target pressure 100")
        case .neighbors: quay("North quay", before: "Inspect the mast.", after: "Secure the line.")
        case .repeatedHeading, .removedSection: quay("North quay", before: "Inspect the mast.", after: nil)
        case .precedingHeading: quay("North quay", before: nil, after: "Secure the line.")
        case .followingHeading, .restyledFollowing: beforeNextHeading("Inspect the mast.")
        case .restyledInSection: beforeNextHeading("Inspect the mast.", section: "North quay")
        case .beforeOnly: quay(nil, before: "Inspect the mast.", after: nil)
        case .afterOnly: quay(nil, before: nil, after: "Secure the line.")
        }
    }

    var point: SourcePosition {
        switch self {
        case .heading, .neighbors, .repeatedHeading, .removedSection, .restyledInSection: firstPoint
        case .precedingHeading: SourcePosition(page: 0, offset: 18)
        case .beforeOnly, .followingHeading, .restyledFollowing, .longerValue:
            SourcePosition(page: 0, offset: 25)
        case .afterOnly: SourcePosition(page: 0, offset: 7)
        }
    }

    var original: Data { SyntheticPDF.render([intended, survivor]) }
    var update: Data {
        let removed: ProofPage
        switch self {
        case .repeatedHeading: removed = quay("North quay", after: nil, includeQuote: false)
        case .precedingHeading: removed = quay("North quay", before: nil, includeQuote: false)
        case .restyledFollowing, .restyledInSection:
            let heading = self == .restyledInSection ? "North quay" : nil
            let restyled = quay(heading, before: "Inspect the mast.", after: "Next observation")
            return SyntheticPDF.render([restyled])
        default: return SyntheticPDF.render([survivor])
        }
        return SyntheticPDF.render([removed, survivor])
    }
    var recovery: PassageMatch {
        let uniqueSection = self == .neighbors || self == .removedSection || self == .restyledInSection
        return .missing(section: uniqueSection ? SourcePosition(page: 0, offset: 0) : nil)
    }
}

private let firstPoint = SourcePosition(page: 0, offset: 36)

@Test(arguments: Conflict.allCases) @MainActor
private func aSoleSurvivingQuoteMustNotContradictTheSavedPassage(conflict: Conflict) async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let original = SourcePDF(data: conflict.original, permit: permit)
    let update = SourcePDF(data: conflict.update, permit: permit)
    let saved = try await original.readingPage(at: 0).passage(at: conflict.point)
    let second = SourcePosition(page: 1, offset: conflict.point.offset)
    let other = try await original.readingPage(at: 1).passage(at: second)
    if conflict == .longerValue {
        try #require(saved.quote == "Target pressure 10" && other.quote == "Target pressure 100")
    } else {
        try #require(saved.quote == "Record the water level at noon." && saved.quote == other.quote)
    }
    switch conflict {
    case .heading: try #require(saved.section == "North quay" && other.section == "South quay")
    case .neighbors, .repeatedHeading, .removedSection, .precedingHeading, .restyledInSection:
        try #require(saved.section == "North quay" && other.section == saved.section)
    case .beforeOnly, .afterOnly, .followingHeading, .restyledFollowing, .longerValue:
        try #require(saved.section == nil && other.section == nil)
    }
    #expect(try await original.resolve(saved) == .exact(conflict.point))
    let remaining = conflict == .repeatedHeading || conflict == .precedingHeading ? second : conflict.point
    #expect(try await update.resolve(other) == .exact(remaining))
    #expect(try await update.resolve(saved) == conflict.recovery)
}

@Test @MainActor
func conflictingNeighborsStillRequireRecoveryWithoutHeadings() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let other = quay(nil, before: "Inspect the mast.", after: "Secure the line.")
    let original = SourcePDF(data: SyntheticPDF.render([quay(nil), other]), permit: permit)
    let update = SourcePDF(data: SyntheticPDF.render([other]), permit: permit)
    let point = SourcePosition(page: 0, offset: 25)
    let saved = try await original.readingPage(at: 0).passage(at: point)
    try #require(saved.quote == "Record the water level at noon." && saved.section == nil)
    #expect(try await original.resolve(saved) == .exact(point))
    #expect(try await update.resolve(saved) == .missing(section: nil))
}

@Test(arguments: [Conflict.beforeOnly, .afterOnly], [false, true]) @MainActor
private func oneMissingSideCannotCorroborateAConflict(conflict: Conflict, headed: Bool) async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let page = quay(headed ? "North quay" : nil)
    let full = SourcePDF(data: SyntheticPDF.render([page]), permit: permit)
    let partial = SourcePDF(data: conflict.update, permit: permit)
    let point = headed ? firstPoint : Conflict.beforeOnly.point
    let both = try await full.readingPage(at: 0).passage(at: point)
    let one = try await partial.readingPage(at: 0).passage(at: conflict.point)
    try #require(both.quote == "Record the water level at noon." && both.quote == one.quote)
    #expect(try await full.resolve(one) == .missing(section: nil))
    #expect(try await partial.resolve(both) == .missing(section: nil))
}

@Test @MainActor
func aUniqueHeadingOffersSectionRecoveryButCannotOverrideALoneConflict() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    func source(_ pages: [ProofPage]) -> SourcePDF {
        SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
    }

    let page = Conflict.repeatedHeading.intended
    let saved = try await source([page]).readingPage(at: 0).passage(at: firstPoint)
    let edited = Conflict.repeatedHeading.survivor
    let different = quay("South quay", after: nil, includeQuote: false)
    let repeated = quay("North quay", after: nil, includeQuote: false)
    // A heading can be unique in the replacement because another whole section was deleted.
    let section = SourcePosition(page: 0, offset: 0)
    #expect(try await source([edited, different]).resolve(saved) == .missing(section: section))
    #expect(try await source([edited, repeated]).resolve(saved) == .missing(section: nil))

    // The second heading is beyond the 64th hit. Only the independent match is a choice.
    let rejected = Array(repeating: Conflict.beforeOnly.survivor, count: 62)
    let pages = [edited, Conflict.beforeOnly.intended] + rejected + [repeated]
    let independent = SourcePosition(page: 1, offset: 25)
    #expect(try await source(pages).resolve(saved) == .ambiguous([independent]))

    // Even a full context match cannot be proven unique when the scan stops early.
    let crowded = [page] + Array(repeating: Conflict.beforeOnly.survivor, count: 63) + [page]
    #expect(try await source(crowded).resolve(saved) == .ambiguous([firstPoint]))
}

@Test @MainActor
func aRestyledSectionLabelCannotCorroborateAChangedInstruction() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let title = SourcePDF(data: SyntheticPDF.render([Conflict.precedingHeading.intended]), permit: permit)
    let restyled = quay(nil, before: "North quay", after: "Secure the line.")
    let body = SourcePDF(data: SyntheticPDF.render([restyled]), permit: permit)
    let point = Conflict.precedingHeading.point
    let headed = try await title.readingPage(at: 0).passage(at: point)
    let unheaded = try await body.readingPage(at: 0).passage(at: point)
    try #require(headed.section == "North quay" && unheaded.section == nil && headed.quote == unheaded.quote)
    #expect(try await body.resolve(headed) == .missing(section: nil))
    #expect(try await title.resolve(unheaded) == .missing(section: nil))

    var repeated = quay("North quay", after: nil)
    repeated.line("North quay", y: 500, size: 18, face: .heading)
    let original = SourcePDF(data: SyntheticPDF.render([repeated]), permit: permit)
    let page = try await original.readingPage(at: 0)
    try #require(page.blocks.last?.kind == .heading)
    let saved = try page.passage(at: firstPoint)
    let edited = quay("North quay", before: "Inspect the mast.", after: "North quay")
    let update = SourcePDF(data: SyntheticPDF.render([edited]), permit: permit)
    #expect(try await update.resolve(saved) == .missing(section: SourcePosition(page: 0, offset: 0)))
}

@Test(arguments: [96, 103, 159, 160, 161], [false, true]) @MainActor
func aRestyledHeadingMatchingOnlyTheStoredNeighborCannotConfirmThePassage(length: Int, preceding: Bool)
    async throws
{
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let quote = "Record the water level at noon."
    let label = "N" + String(repeating: "i", count: length - 2) + "S"
    func page(_ instruction: String, restyled: Bool = false) -> ProofPage {
        var page = ProofPage()
        if preceding && restyled {
            page.line("Earlier " + label, y: 680, size: 6)
        } else {
            page.line(label, y: 680, size: 10, face: .heading)
        }
        if !preceding { page.line(instruction, y: 620, size: 6) }
        page.line(quote, y: 560, size: 6)
        if preceding {
            page.line(instruction, y: 500, size: 6)
        } else if restyled {
            page.line(label + " (continued)", y: 500, size: 6)
        } else {
            page.line(label, y: 500, size: 10, face: .heading)
        }
        return page
    }
    let original = SourcePDF(
        data: SyntheticPDF.render([page("Inspect the dial."), page("Inspect the mast.")]),
        permit: permit)
    let update = SourcePDF(
        data: SyntheticPDF.render([page("Inspect the mast.", restyled: true)]), permit: permit)
    let intended = try await original.readingPage(at: 0)
    let point = try #require(intended.blocks.first { $0.text == quote }?.id)
    let saved = try intended.passage(at: point)
    try #require(saved.section == String(label.prefix(160)) && saved.quote == quote)
    #expect(try await original.resolve(saved) == .exact(point))
    let section = preceding || length > 160 ? nil : SourcePosition(page: 0, offset: 0)
    #expect(try await update.resolve(saved) == .missing(section: section))

    // The other copy still has its original instruction, but adding "Earlier"
    // contradicts the saved start of the preceding heading.
    let second = SourcePosition(page: 1, offset: point.offset)
    let other = try await original.readingPage(at: 1).passage(at: second)
    let remaining = try await update.readingPage(at: 0)
    let destination = try #require(remaining.blocks.first { $0.text == quote }?.id)
    let expected: PassageMatch = preceding ? .missing(section: nil) : .exact(destination)
    #expect(try await update.resolve(other) == expected)
}

@Test @MainActor
func aStoredHeadingAndItsSuffixNeedNotOverlap() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    // Both excerpts reach the limit. Only the current encoding can distinguish
    // this 256-character label from a longer one with the same two excerpts.
    let prefix = String(repeating: "i", count: 160)
    let suffix = String(repeating: "l", count: 96)
    let stored = Data(
        """
        {"position":{"page":0,"offset":257},"block":{"page":0,"offset":257},
         "context":{"quote":"Record the water level at noon.","offset":0,
                    "section":"\(prefix)","before":"\(suffix)","after":"Inspect the dial."}}
        """.utf8)
    let saved = try JSONDecoder().decode(Passage.self, from: stored)
    func source(_ label: String, _ instruction: String) -> SourcePDF {
        let page = labeledObservation(label, heading: false, closing: instruction)
        return SourcePDF(data: SyntheticPDF.render([page]), permit: permit)
    }
    let full = source(prefix + suffix, "Inspect the dial.")
    try #require(try await full.readingPage(at: 0).blocks.first?.text == prefix + suffix)
    #expect(try await full.resolve(saved) == .missing(section: nil))
    var page = ProofPage()
    page.line(prefix + suffix, y: 680, size: 5, face: .heading)
    page.line("Record the water level at noon.", y: 560, size: 3)
    page.line("Inspect the dial.", y: 500, size: 3)
    let original = SourcePDF(data: SyntheticPDF.render([page]), permit: permit)
    let current = try await original.readingPage(at: 0).passage(at: saved.position)
    try #require(current.section == prefix && current.quote == saved.quote)
    let encoded = try JSONEncoder().encode(current)
    let decoded = try JSONDecoder().decode(Passage.self, from: encoded)
    #expect(try await full.resolve(decoded) == .exact(saved.position))
    var row = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    var context = try #require(row["context"] as? [String: Any])
    #expect(context.removeValue(forKey: "beforeHeadingLength") as? Int == 256)
    row["context"] = context
    let rolesOnly = try JSONDecoder().decode(Passage.self, from: JSONSerialization.data(withJSONObject: row))
    #expect(try await full.resolve(rolesOnly) == .missing(section: nil))
    let withdrawn = try JSONEncoder().encode(current.coordinatesOnly())
    let coordinates = try #require(JSONSerialization.jsonObject(with: withdrawn) as? [String: Any])
    #expect(coordinates["context"] == nil)
    #expect(try await source(suffix, "Inspect the dial.").resolve(saved) == .missing(section: nil))
    #expect(try await source(suffix, "Inspect the mast.").resolve(saved) == .missing(section: nil))
    #expect(try await source(prefix + suffix, "Inspect the mast.").resolve(saved) == .missing(section: nil))
}

@Test @MainActor
func independentParagraphsStillConfirmAQuoteNearTheSectionLimit() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let quote = "Record the water level at noon."
    let after = String(repeating: "a", count: 96)
    for (headingLength, beforeLength) in [(159, 96), (160, 95), (161, 95)] {
        let heading = String(repeating: "i", count: headingLength)
        let before = String(repeating: "b", count: beforeLength)
        func source(_ previous: String, _ following: String) -> SourcePDF {
            var page = ProofPage()
            page.line(heading, y: 680, size: 10, face: .heading)
            page.line(previous, y: 620, size: 6)
            page.line(quote, y: 560, size: 6)
            page.line(following, y: 500, size: 6)
            return SourcePDF(data: SyntheticPDF.render([page]), permit: permit)
        }
        let page = try await source(before, after).readingPage(at: 0)
        let point = try #require(page.blocks.first { $0.text == quote }?.id)
        let saved = try page.passage(at: point)
        try #require(saved.section == String(heading.prefix(160)))
        #expect(try await source(before, "Secure the line.").resolve(saved) == .exact(point))
        #expect(try await source("X" + before.dropFirst(), after).resolve(saved) == .exact(point))
    }
}

@Test @MainActor
func aTruncatedSectionCannotCorroborateAConflictingNeighbor() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let prefix = String(repeating: "i", count: 160)
    func page(_ suffix: String, before: String) -> ProofPage {
        var page = ProofPage()
        page.line(prefix + suffix, y: 680, size: 10, face: .heading)
        page.line(before, y: 620, size: 6)
        page.line("Record the water level at noon.", y: 560, size: 6)
        return page
    }
    func source(_ suffix: String, before: String) -> SourcePDF {
        SourcePDF(data: SyntheticPDF.render([page(suffix, before: before)]), permit: permit)
    }

    let original = source(" North", before: "Inspect the dial.")
    let point = SourcePosition(page: 0, offset: 192)
    let saved = try await original.readingPage(at: 0).passage(at: point)
    try #require(saved.section == prefix && saved.quote == "Record the water level at noon.")
    #expect(try await original.resolve(saved) == .exact(point))
    let changed = source(" South", before: "Inspect the mast.")
    #expect(try await changed.resolve(saved) == .missing(section: nil))
    let shortened = source("", before: "Inspect the mast.")
    #expect(try await shortened.resolve(saved) == .missing(section: SourcePosition(page: 0, offset: 0)))

    // Either heading could be the clipped label, even when only one is an exact match.
    let longer = page(" North", before: "Inspect the shore.")
    let exact = page("", before: "Inspect the mast.")
    for copies in [[longer, exact], [exact, longer]] {
        let both = SourcePDF(data: SyntheticPDF.render(copies), permit: permit)
        #expect(try await both.resolve(saved) == .missing(section: nil))
    }
}

@Test @MainActor
func aRepeatedHeadingCannotCorroborateItsOwnQuote() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let heading = "Daily observations"
    let other = quay(heading, before: "Inspect the mast.")
    let original = SourcePDF(data: SyntheticPDF.render([quay(heading), other]), permit: permit)
    let update = SourcePDF(data: SyntheticPDF.render([other]), permit: permit)
    let point = SourcePosition(page: 0, offset: 7)
    let saved = try await original.readingPage(at: 0).passage(at: point)
    try #require(saved.quote == heading && saved.section == heading)
    #expect(try await original.resolve(saved) == .exact(point))
    #expect(try await update.resolve(saved) == .missing(section: SourcePosition(page: 0, offset: 0)))
}

@Test @MainActor
func anUnheadedQuoteCanMoveWithOneMatchingNeighborOrNoComparableNeighbors() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    func source(_ page: ProofPage) -> SourcePDF {
        SourcePDF(data: SyntheticPDF.render([page]), permit: permit)
    }

    let point = Conflict.beforeOnly.point
    let saved = try await source(quay(nil)).readingPage(at: 0).passage(at: point)
    let changedBefore = source(quay(nil, before: "Inspect the mast."))
    let changedAfter = source(quay(nil, after: "Secure the line."))
    #expect(try await changedBefore.resolve(saved) == .exact(point))
    #expect(try await changedAfter.resolve(saved) == .exact(point))

    let end = source(Conflict.beforeOnly.intended)
    let start = source(Conflict.afterOnly.intended)
    let last = try await end.readingPage(at: 0).passage(at: point)
    let first = try await start.readingPage(at: 0).passage(at: Conflict.afterOnly.point)
    #expect(try await start.resolve(last) == .exact(first.position))
    #expect(try await end.resolve(first) == .exact(last.position))
    let standalone = source(quay(nil, before: nil, after: nil))
    #expect(try await standalone.resolve(saved) == .exact(first.position))
}

@Test @MainActor
func aSurvivingSectionCanBeOfferedWithoutFollowingItsQuoteElsewhere() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let original = SourcePDF(data: Conflict.heading.original, permit: permit)
    let north = try await original.readingPage(at: 0).passage(at: firstPoint)
    var changed = ProofPage()
    changed.line("North quay", y: 680, size: 24, face: .heading)
    changed.line("Observations are suspended.", y: 620)
    let update = SourcePDF(data: SyntheticPDF.render([changed, quay("South quay")]), permit: permit)
    #expect(try await update.resolve(north) == .missing(section: SourcePosition(page: 0, offset: 0)))
}

@Test @MainActor
func aUniquePassageCanMoveWhenItsNeighborChanges() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let original = SourcePDF(data: Conflict.heading.update, permit: permit)
    let passage = try await original.readingPage(at: 0).passage(at: firstPoint)
    let moved = quay("South quay", before: "Inspect both dials.")
    let update = SourcePDF(data: SyntheticPDF.render([ProofPage(), moved]), permit: permit)
    #expect(try await update.resolve(passage) == .exact(SourcePosition(page: 1, offset: 38)))

    let edited = quay("South quay", after: "Secure the line.")
    let revised = SourcePDF(data: SyntheticPDF.render([edited]), permit: permit)
    #expect(try await revised.resolve(passage) == .exact(firstPoint))

    // A page break can hide the only paragraph that would confirm the move.
    let split = quay("South quay", before: "Inspect the mast.", after: nil)
    let partial = SourcePDF(data: SyntheticPDF.render([split]), permit: permit)
    let section = SourcePosition(page: 0, offset: 0)
    #expect(try await partial.resolve(passage) == .missing(section: section))
    let end = try await partial.readingPage(at: 0).passage(at: firstPoint)
    #expect(try await original.resolve(end) == .missing(section: section))

    let unchanged = SourcePDF(data: SyntheticPDF.render([quay("South quay", after: nil)]), permit: permit)
    #expect(try await unchanged.resolve(passage) == .exact(firstPoint))

    var continuation = ProofPage()
    continuation.line("Record the water level at noon.", y: 680)
    let unheaded = SourcePDF(data: SyntheticPDF.render([continuation]), permit: permit)
    let point = SourcePosition(page: 0, offset: 7)
    #expect(try await unheaded.resolve(passage) == .exact(point))
    let standalone = try await unheaded.readingPage(at: 0).passage(at: point)
    #expect(try await original.resolve(standalone) == .exact(firstPoint))
}

@Test(.libraryFixture, arguments: Conflict.allCases) @MainActor
private func localReplacementKeepsTheOriginalPassageUntilTheReaderChooses(conflict: Conflict) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Quays.pdf")
    try conflict.original.write(to: file)
    let files = LocalFiles()
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let original = try await reader.openFile(file, using: files)
    try await reader.showPage(0, at: conflict.point)
    let document = try await reader.rememberLocal(in: store, using: files)
    try replaceFile(file, contents: conflict.update)
    let offer = try #require(try await reader.replacement(using: files))
    let result = try await reader.acceptReplacement(offer, using: files)
    #expect(result == .needsChoice(conflict.recovery))
    let current = try reader.perform(.read)
    #expect(current.revision == original.revision && current.anchor == conflict.point)
    #expect(try await store.localFile(document, permit: reader.permit()).current == original.revision)
}

@Test(.libraryFixture, arguments: Conflict.allCases) @MainActor
private func aLinkedUpdateCannotChangeTheDefaultToAConflictingPassage(conflict: Conflict) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let link = try await store.startLink(
        PublisherURL("https://manuals.example.com/quays"), response: dates.response("public"), permit: permit)
    try await store.append(conflict.original, to: link.ticket)
    let item = try await store.finishLink(link).item
    try await reader.openSaved(item.id, from: store)
    try await reader.showPage(0, at: conflict.point)
    let attempt = try await store.prepareRefresh(item.id, permit: permit)
    let transfer = try await store.startResponse(attempt, response: dates.response("public", etag: "\"b\""))
    try await store.append(conflict.update, to: transfer.ticket)
    _ = try await store.finishResponse(transfer)
    let update = try #require(try await reader.revisionChoices(in: store).first)
    try await reader.later(update, in: store)
    let result = try await reader.activate(update, in: store)
    #expect(result == .needsChoice(conflict.recovery))
    let current = try reader.perform(.read)
    #expect(current.revision == item.revision && current.anchor == conflict.point)
    #expect(try await store.item(item.id, permit: permit).revision == item.revision)
}

@Test(.libraryFixture, arguments: Conflict.allCases) @MainActor
private func aBookmarkRetainsItsContextThroughRemovalAndReintroduction(conflict: Conflict) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Quays.pdf")
    try conflict.original.write(to: file)
    let files = LocalFiles()
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    try await reader.openFile(file, using: files)
    try await reader.showPage(0, at: conflict.point)
    _ = try await reader.rememberLocal(in: store, using: files)
    let saved = try await reader.addBookmark(in: store)
    try replaceFile(file, contents: conflict.update)
    let offer = try #require(try await reader.replacement(using: files))
    try await reader.acceptReplacement(offer, using: files, resolution: .beginning)
    let start = try reader.perform(.read).anchor
    let mark = try #require(try await reader.bookmarks(in: store).first)
    let visit = try await reader.visit(mark, in: store)
    #expect(try reader.perform(.read).anchor == start)
    let kept = try #require(try await reader.bookmarks(in: store).first)
    #expect(kept.id == saved.id && !kept.isCurrentVersion && kept.position == conflict.point)
    try #require(visit == .needsChoice(conflict.recovery))
    #expect(try await reader.visit(kept, in: store, resolution: .beginning) == .displayed)

    // Both copies are back, but the original passage is now second.
    try replaceFile(file, contents: SyntheticPDF.render([conflict.survivor, conflict.intended]))
    let restored = try #require(try await reader.replacement(using: files))
    try await reader.acceptReplacement(restored, using: files, resolution: .beginning)
    let recovered = try #require(try await reader.bookmarks(in: store).first)
    #expect(recovered.id == saved.id)
    #expect(try await reader.visit(recovered, in: store) == .displayed)
    #expect(try reader.perform(.read).anchor == SourcePosition(page: 1, offset: conflict.point.offset))
}

@Test @MainActor
func repeatedQuotesCannotMakeContradictoryCopiesIntoRecoveryChoices() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let original = SourcePDF(data: Conflict.neighbors.original, permit: permit)
    let saved = try await original.readingPage(at: 0).passage(at: firstPoint)
    let other = Conflict.neighbors.survivor
    for count in [2, 64] {
        let copies = SyntheticPDF.render(Array(repeating: other, count: count))
        let update = SourcePDF(data: copies, permit: permit)
        #expect(try await update.resolve(saved) == .missing(section: nil))
    }

    // Eliminating a contradiction does not make a partial match unique in the PDF.
    let partial = quay("North quay", after: "Secure the line.")
    let mixed = SourcePDF(data: SyntheticPDF.render([other, partial]), permit: permit)
    #expect(try await mixed.resolve(saved) == .ambiguous([SourcePosition(page: 1, offset: 36)]))
}

@Test @MainActor
func aRestyledPrecedingHeadingCannotConfirmAnotherHeading() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    func source(restyled: Bool, instruction: String) -> SourcePDF {
        var page = ProofPage()
        if restyled {
            page.line("Earlier observations", y: 680)
        } else {
            page.line("Earlier observations", y: 680, size: 24, face: .heading)
        }
        page.line("Daily observations", y: 580, size: 18, face: .heading)
        page.line(instruction, y: 500)
        page.line("Leave the gauge in its original position.", y: 420)
        return SourcePDF(data: SyntheticPDF.render([page]), permit: permit)
    }
    let original = source(restyled: false, instruction: "Inspect the dial.")
    let intended = try await original.readingPage(at: 0)
    let point = try #require(intended.blocks.first { $0.text == "Daily observations" }?.id)
    try #require(intended.blocks.first?.kind == .title)
    let stored = try JSONEncoder().encode(intended.passage(at: point))
    let saved = try JSONDecoder().decode(Passage.self, from: stored)
    try #require(saved.section == "Daily observations")
    let unchanged = source(restyled: true, instruction: "Inspect the dial.")
    #expect(try await unchanged.resolve(saved) == .exact(point))
    let conflicting = source(restyled: true, instruction: "Inspect the mast.")
    #expect(try await conflicting.resolve(saved) == .missing(section: point))
}

@Test @MainActor
func legacyPassagesDoNotInferTheOldHeadingRoleFromTheNewDocument() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let stored = Data(
        """
        {"position":{"page":0,"offset":18},"block":{"page":0,"offset":18},
         "context":{"quote":"Record the water level at noon.","offset":0,
                    "before":"Inspect the dial.","after":"Next observation"}}
        """.utf8)
    let legacy = try JSONDecoder().decode(Passage.self, from: stored)
    let point = legacy.position
    func source(_ instruction: String, _ following: String) -> SourcePDF {
        let page = quay(nil, before: instruction, after: following)
        return SourcePDF(data: SyntheticPDF.render([page]), permit: permit)
    }
    let original = source("Inspect the dial.", "Next observation")
    let changed = source("Inspect the mast.", "Next observation")
    let after = source("Inspect the dial.", "Close the cover.")
    #expect(try await original.resolve(legacy) == .exact(point))
    // With no section, a preceding block cannot have been a heading.
    #expect(try await after.resolve(legacy) == .exact(point))
    #expect(try await changed.resolve(legacy) == .missing(section: nil))

    // A newly captured independent body paragraph can still support this move.
    let fresh = try await original.readingPage(at: 0).passage(at: point)
    let decoded = try JSONDecoder().decode(Passage.self, from: JSONEncoder().encode(fresh))
    #expect(try await changed.resolve(decoded) == .exact(point))
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func coldUpdatesAndBookmarksKeepTheOriginalParagraphRoles(scope: Protection, followingHeading: Bool)
    async throws
{
    let conflict = Conflict.restyledFollowing
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let owner = StorageOwner()
    let store = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let writer = WindowSession(scope: scope, authenticator: owner)
    defer { writer.close() }
    if scope == .protected { try await writer.unlock() }
    let permit = try writer.permit()
    let link = try await store.startLink(
        PublisherURL("https://manuals.example.com/quays"), response: dates.response("public"), permit: permit)
    let original =
        followingHeading
        ? conflict.original
        : SyntheticPDF.render([quay(nil, after: "Next observation"), conflict.survivor])
    try await store.append(original, to: link.ticket)
    let first = try await store.finishLink(link).item
    try await writer.openSaved(first.id, from: store)
    try await writer.showPage(0, at: conflict.point)
    try await store.save(writer.captureProgress(.focusedNavigation))
    let bookmark = try await writer.addBookmark(in: store)
    let attempt = try await store.prepareRefresh(first.id, permit: permit)
    let transfer = try await store.startResponse(attempt, response: dates.response("public", etag: "\"b\""))
    try await store.append(conflict.update, to: transfer.ticket)
    _ = try await store.finishResponse(transfer)
    writer.close()

    let cold = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let reader = WindowSession(scope: scope, id: writer.id, authenticator: owner)
    defer { reader.close() }
    if scope == .protected { try await reader.unlock() }
    let review = try #require(try await reader.reviewSavedUpdate(first.id, in: cold, restoring: true))
    try #require(review.hasTextContext)
    let result = try await reader.acceptSavedUpdate(review)
    if followingHeading {
        #expect(result == .needsChoice(conflict.recovery))
        try #require(try await cold.item(first.id, permit: reader.permit()).revision == first.revision)
        #expect(try await reader.acceptSavedUpdate(review, resolution: .beginning) == .displayed(review.id))
    } else {
        try #require(result == .displayed(review.id))
        #expect(try reader.perform(.read).anchor == conflict.point)
        try await reader.showPage(0)
    }
    let mark = try #require(try await reader.bookmarks(in: cold).first)
    try #require(mark.id == bookmark.id && mark.position == conflict.point)
    let visit = try await reader.visit(mark, in: cold)
    if followingHeading {
        #expect(visit == .needsChoice(conflict.recovery))
    } else {
        #expect(visit == .displayed)
        #expect(try reader.perform(.read).anchor == conflict.point)
    }
}

@Test @MainActor
func aSharedClosingParagraphCannotOverrideConflictingSectionEndings() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let prefix = String(repeating: "i", count: 160)
    let quote = "Record the water level at noon."
    func page(_ suffix: String) -> ProofPage {
        var page = ProofPage()
        page.line(prefix + suffix, y: 680, size: 10, face: .heading)
        page.line(quote, y: 560, size: 6)
        page.line("Close the cover.", y: 500, size: 6)
        return page
    }
    let north = page(" North")
    let south = page(" South")
    let original = SourcePDF(data: SyntheticPDF.render([north, south]), permit: permit)
    let updated = SourcePDF(data: SyntheticPDF.render([south]), permit: permit)
    let first = try await original.readingPage(at: 0)
    let position = try #require(first.blocks.first { $0.text == quote }?.id)
    let fromNorth = try first.passage(at: position)
    let other = SourcePosition(page: 1, offset: position.offset)
    let fromSouth = try await original.readingPage(at: 1).passage(at: other)
    try #require(fromNorth.section == prefix && fromNorth.section == fromSouth.section)
    #expect(try await original.resolve(fromNorth) == .exact(position))
    #expect(try await updated.resolve(fromNorth) == .missing(section: nil))
    #expect(try await updated.resolve(fromSouth) == .exact(position))
}

@Test(arguments: [
    ("Target pressure 10", "Target pressure 10.5"),
    ("10 at the northern quay", "110 at the northern quay"),
    ("10 at the northern quay", "-10 at the northern quay"),
    ("Check the meter", "Check the meters"),
    ("10 bar at noon", "110 bar at noon"),
]) @MainActor
func aCompleteQuoteCannotInheritALongerValue(original: String, changed: String) async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    func page(_ text: String) -> ProofPage {
        var page = ProofPage()
        page.line("Read the instrument.", y: 680)
        page.line(text, y: 600)
        page.line("Close the cover.", y: 500)
        return page
    }
    let both = SourcePDF(data: SyntheticPDF.render([page(original), page(changed)]), permit: permit)
    let remaining = SourcePDF(data: SyntheticPDF.render([page(changed)]), permit: permit)
    let first = try await both.readingPage(at: 0)
    let second = try await both.readingPage(at: 1)
    let start = try #require(first.blocks.first { $0.text == original }?.id)
    let other = try #require(second.blocks.first { $0.text == changed }?.id)
    let saved = try first.passage(at: start)
    let survivor = try second.passage(at: other)
    #expect(try await both.resolve(saved) == .exact(start))
    #expect(try await remaining.resolve(saved) == .missing(section: nil))
    #expect(try await remaining.resolve(survivor) == .exact(start))
}

@Test @MainActor
func longPassagesOnlyRequireBoundariesOnTheEdgesWeSaved() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    func source(_ value: String) -> SourcePDF {
        var page = ProofPage()
        page.line(value, y: 640, size: 4)
        return SourcePDF(data: SyntheticPDF.render([page]), permit: permit)
    }
    let exact = "10" + String(repeating: "i", count: 380) + "10"
    let page = try await source(exact).readingPage(at: 0)
    let center = SourcePosition(page: 0, offset: 192)
    let saved = try page.passage(at: center)
    try #require(saved.quote == exact)
    #expect(try await source(exact).resolve(saved) == .exact(center))
    #expect(try await source(exact + "0").resolve(saved) == .missing(section: nil))
    #expect(try await source("1" + exact).resolve(saved) == .missing(section: nil))

    let long = "1" + exact + "0"
    let original = source(long)
    let whole = try await original.readingPage(at: 0)
    for offset in [0, 193, 385] {
        let point = SourcePosition(page: 0, offset: offset)
        let clipped = try whole.passage(at: point)
        try #require(clipped.quote?.utf16.count == 384)
        let restored = try JSONDecoder().decode(Passage.self, from: JSONEncoder().encode(clipped))
        #expect(try await original.resolve(restored) == .exact(point))
        if offset == 0 {
            #expect(try await source("0" + long).resolve(restored) == .missing(section: nil))
        } else if offset == 385 {
            #expect(try await source(long + "0").resolve(restored) == .missing(section: nil))
        }
    }
}

@Test @MainActor
func aLegacyQuoteAtTheLimitDoesNotProveItWasClipped() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let quote = "10" + String(repeating: "i", count: 380) + "10"
    let data = Data(
        """
        {"position":{"page":0,"offset":192},"block":{"page":0,"offset":0},
         "context":{"quote":"\(quote)","offset":192}}
        """.utf8)
    let legacy = try JSONDecoder().decode(Passage.self, from: data)
    var page = ProofPage()
    page.line(quote + "0", y: 640, size: 4)
    let extended = SourcePDF(data: SyntheticPDF.render([page]), permit: permit)
    #expect(try await extended.resolve(legacy) == .missing(section: nil))
}

@Test @MainActor
func aChangedSectionCannotDisappearIntoOrdinaryTextBesideTheSameClosingParagraph() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    func source(_ label: String, heading: Bool) -> SourcePDF {
        let page = heading ? quay(label, before: nil) : quay(nil, before: label)
        return SourcePDF(data: SyntheticPDF.render([page]), permit: permit)
    }
    let point = Conflict.precedingHeading.point
    for heading in [false, true] {
        let original = source("North quay", heading: heading)
        let saved = try await original.readingPage(at: 0).passage(at: point)
        try #require(saved.quote == "Record the water level at noon.")
        try #require(saved.section == (heading ? "North quay" : nil))
        #expect(try await source("North quay", heading: !heading).resolve(saved) == .exact(point))
        #expect(try await source("South quay", heading: !heading).resolve(saved) == .missing(section: nil))
    }
}

@Test @MainActor
func aSurvivingSectionCannotHideAChangedPrecedingLabel() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let suffix = String(repeating: "i", count: 96)
    let north = "North " + suffix
    let south = "South " + suffix
    let quote = "Record the water level at noon."
    func source(_ page: ProofPage) -> SourcePDF {
        return SourcePDF(data: SyntheticPDF.render([page]), permit: permit)
    }
    let original = try await source(labeledObservation(north, heading: true)).readingPage(at: 0)
    let anchor = try #require(original.blocks.first { $0.text == quote }?.id)
    let saved = try original.passage(at: anchor)
    let update = source(labeledObservation(south, heading: false, section: north))
    let current = try await update.readingPage(at: 0)
    let moved = try #require(current.blocks.first { $0.text == quote }?.id)
    let changed = try current.passage(at: moved)
    try #require(saved.section == north && changed.section == north)
    try #require(current.blocks.contains { $0.kind == .body && $0.text == south })
    #expect(try await update.resolve(saved) == .missing(section: SourcePosition(page: 0, offset: 0)))

    // A known ordinary paragraph after an earlier heading can still change
    // when the independent closing paragraph confirms the move.
    let edited = source(labeledObservation("Ocean " + suffix, heading: false, section: north))
    #expect(try await edited.resolve(changed) == .exact(moved))

    // The short section cannot be this long predecessor. Only the modern
    // record can also verify the role of the following paragraph.
    let separated = source(labeledObservation(south, heading: false, section: "Quays"))
    let earlier = try await separated.readingPage(at: 0)
    let position = try #require(earlier.blocks.first { $0.text == quote }?.id)
    let intact = try earlier.passage(at: position)
    let older = try withoutNeighborRoles(intact)
    try #require(older.section == "Quays")
    let unheaded = source(labeledObservation(south, heading: false))
    #expect(try await unheaded.resolve(intact) == .exact(anchor))
    #expect(try await unheaded.resolve(older) == .missing(section: nil))
}

@Test(arguments: [false, true]) @MainActor
func aDemotedHeadingAndAnIndependentParagraphCanHaveIdenticalLegacyRecords(titled: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let suffix = String(repeating: "i", count: 96)
    let section = titled ? "Quays" : nil
    let retained = labeledObservation("South " + suffix, heading: false, section: section)
    let deleted = labeledObservation(
        "North " + suffix, heading: false, section: section, closingHeading: true)
    func source(_ pages: [ProofPage]) -> SourcePDF {
        SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
    }
    let body = try await source([retained]).readingPage(at: 0)
    let heading = try await source([deleted, retained]).readingPage(at: 0)
    try #require(body.blocks.last?.kind == .body && heading.blocks.last?.kind == .title)
    let point = SourcePosition(page: 0, offset: titled ? 109 : 103)
    let positive = try body.passage(at: point)
    let negative = try heading.passage(at: point)
    try #require(positive.section == section && positive.quote == "Record the water level at noon.")
    try #require(positive != negative)
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let older = try withoutNeighborRoles(negative)
    try #require(try encoder.encode(older) == encoder.encode(withoutNeighborRoles(positive)))

    let survivor = labeledObservation("South " + suffix, heading: false)
    let update = source([ProofPage(), survivor])
    #expect(try await update.resolve(positive) == .exact(SourcePosition(page: 1, offset: 103)))
    #expect(try await update.resolve(negative) == .missing(section: nil))
    #expect(try await update.resolve(older) == .missing(section: nil))
}

@Test(arguments: [false, true]) @MainActor
func anEarlierSectionIsNotALegacyParagraphPrefix(reverse: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let tail = String(repeating: "i", count: 96)
    let section = "All quays " + tail
    let north = "North quay " + tail
    let general = labeledObservation(section, heading: true)
    let local = labeledObservation(north, heading: false, section: section)
    let pages = reverse ? [general, local] : [local, general]
    let original = SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
    let page = try await original.readingPage(at: reverse ? 1 : 0)
    try #require(page.blocks[0].text == section && page.blocks[1].text == north)
    try #require(page.blocks[1].kind == .body)
    let saved = try page.passage(at: page.blocks[2].id)
    try #require(saved.section == section && saved.quote == "Record the water level at noon.")
    var intro = ProofPage()
    intro.line("Introduction", y: 680)
    let update = SourcePDF(data: SyntheticPDF.render([intro] + pages), permit: permit)
    let first = try await update.readingPage(at: 1)
    let second = try await update.readingPage(at: 2)
    let a = try #require(first.blocks.first { $0.text == saved.quote }?.id)
    let b = try #require(second.blocks.first { $0.text == saved.quote }?.id)
    #expect(try await update.resolve(saved) == .exact(reverse ? b : a))
    let older = try withoutNeighborRoles(saved)
    #expect(try await update.resolve(older) == .ambiguous([a, b]))
    let survivor = SourcePDF(data: SyntheticPDF.render([intro, general]), permit: permit)
    #expect(try await survivor.resolve(older) == .missing(section: SourcePosition(page: 1, offset: 0)))
}

@Test(arguments: [false, true], ["Calibration", "Calibration " + String(repeating: "i", count: 96)])
@MainActor
func aSharedLabelChangingStyleCannotPickAnotherCopy(titled: Bool, label: String) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    func source(swapped: Bool) -> SourcePDF {
        let north = labeledObservation(label, heading: !swapped, section: titled ? "North quay" : nil)
        let south = labeledObservation(label, heading: swapped, section: titled ? "South quay" : nil)
        return SourcePDF(data: SyntheticPDF.render([north, south]), permit: permit)
    }
    let original = source(swapped: false)
    let update = source(swapped: true)
    let selected = try await original.readingPage(at: 0)
    let first = try await update.readingPage(at: 0)
    let second = try await update.readingPage(at: 1)
    let instruction = "Record the water level at noon."
    let a = try #require(first.blocks.first { $0.text == instruction }?.id)
    let b = try #require(second.blocks.first { $0.text == instruction }?.id)
    let saved = try selected.passage(at: a)
    try #require(saved.section == label && saved.quote == instruction)
    try #require(try first.passage(at: a).section == (titled ? "North quay" : nil))
    try #require(try second.passage(at: b).section == label)
    for record in [saved, try withoutNeighborRoles(saved)] {
        #expect(try await update.resolve(record) == .ambiguous([a, b]))
    }
    if !titled {
        let other = try await original.readingPage(at: 1).passage(at: b)
        try #require(other.section == nil)
        #expect(try await update.resolve(other) == .ambiguous([a, b]))
        #expect(try await update.resolve(withoutNeighborRoles(other)) != .exact(a))
    }
}

@Test(arguments: [false, true]) @MainActor
func aRestyledSubheadingStillMattersBeyondItsFirstParagraph(extraParagraph: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    func page(_ chapter: String, styled: Bool, newSection: Bool = false) -> ProofPage {
        var page = ProofPage()
        page.line(chapter, y: 680, size: 22, face: .heading)
        page.line("Calibration", y: 630, size: styled ? 15 : 11, face: styled ? .heading : .serif)
        if newSection { page.line("Maintenance", y: 590, size: 15, face: .heading) }
        if extraParagraph { page.line("Check the seal.", y: 550, size: 11) }
        page.line("Open the gauge.", y: 510, size: 11)
        page.line("Record the pressure.", y: 470, size: 11)
        page.line("Close the valve.", y: 430, size: 11)
        return page
    }
    func source(_ pages: [ProofPage]) -> SourcePDF {
        SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
    }
    let north = page("North inlet", styled: true)
    let south = page("South inlet", styled: false)
    let original = source([north, south])
    let first = SourcePosition(page: 0, offset: extraParagraph ? 63 : 47)
    let second = SourcePosition(page: 1, offset: first.offset)
    let saved = try await original.readingPage(at: 0).passage(at: first)
    try #require(saved.section == "Calibration" && saved.quote == "Record the pressure.")
    let plain = page("North inlet", styled: false)
    let swapped = source([plain, page("South inlet", styled: true)])
    let chapter = try await swapped.readingPage(at: 0).passage(at: first)
    try #require(chapter.section == "North inlet" && chapter.quote == saved.quote)
    let separated = source([page("South inlet", styled: false, newSection: true), north])
    for record in [saved, try withoutNeighborRoles(saved)] {
        #expect(try await swapped.resolve(record) == .ambiguous([first, second]))
        #expect(try await separated.resolve(record) == .exact(second))
    }
    #expect(try await source([south, plain]).resolve(chapter) == .exact(second))
}

@Test(arguments: [false, true], [false, true]) @MainActor
func changingLabelStylesCannotMoveARepeatedObservation(repeatedTitle: Bool, reverse: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let tail = String(repeating: "i", count: 96)
    let north = "North " + tail
    let south = "South " + tail
    let title: String? = repeatedTitle ? north : nil
    func source(swapped: Bool) -> SourcePDF {
        let a = labeledObservation(north, heading: swapped, section: title)
        let b = labeledObservation(south, heading: !swapped, section: title)
        return SourcePDF(data: SyntheticPDF.render(reverse ? [b, a] : [a, b]), permit: permit)
    }
    let original = source(swapped: false)
    let selected = try await original.readingPage(at: reverse ? 1 : 0)
    let point = try #require(selected.blocks.first { $0.text == "Record the water level at noon." }?.id)
    let saved = try selected.passage(at: point)
    let encoded = try JSONEncoder().encode(saved)
    let current = try JSONDecoder().decode(Passage.self, from: encoded)
    try #require(current.section == title)
    #expect(try await original.resolve(current) == .exact(point))
    let update = source(swapped: true)
    let first = try await update.readingPage(at: 0)
    let second = try await update.readingPage(at: 1)
    try #require(first.blocks.map(\.text) == (try await original.readingPage(at: 0)).blocks.map(\.text))
    try #require(second.blocks.map(\.text) == (try await original.readingPage(at: 1)).blocks.map(\.text))
    let a = try #require(first.blocks.first { $0.text == current.quote }?.id)
    let b = try #require(second.blocks.first { $0.text == current.quote }?.id)
    #expect(try await update.resolve(current) == .ambiguous([a, b]))

    // Older versions saved the paragraph role but only its final 96 characters.
    var row = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    var context = try #require(row["context"] as? [String: Any])
    context["beforeParagraphDigest"] = nil
    row["context"] = context
    let older = try JSONDecoder().decode(Passage.self, from: JSONSerialization.data(withJSONObject: row))
    #expect(try await update.resolve(older) == .ambiguous([a, b]))
}

@Test(arguments: [95, 96, 97, 101, 103, 159, 160, 161]) @MainActor
func aRestyledHeadingMustMatchItsBeginningAndEnding(length: Int) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let instruction = "Record the water level at noon."
    let suffix = String(repeating: "i", count: length - 1)
    let north = "N" + suffix
    let south = "S" + suffix
    let pages = [labeledObservation(north, heading: true), labeledObservation(south, heading: true)]
    let original = SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
    let firstPage = try await original.readingPage(at: 0)
    let secondPage = try await original.readingPage(at: 1)
    let anchor = try #require(firstPage.blocks.first { $0.text == instruction }?.id)
    let second = try #require(secondPage.blocks.first { $0.text == instruction }?.id)
    let firstPassage = try firstPage.passage(at: anchor)
    let fromNorth = try JSONDecoder().decode(Passage.self, from: JSONEncoder().encode(firstPassage))
    let fromSouth = try secondPage.passage(at: second)
    try #require(
        fromNorth.section == String(north.prefix(160)) && fromSouth.section == String(south.prefix(160)))
    try #require(fromNorth.quote == fromSouth.quote && fromNorth.section != fromSouth.section)
    try #require(try await original.resolve(fromNorth) == .exact(anchor))
    try #require(try await original.resolve(fromSouth) == .exact(second))
    let retained = SyntheticPDF.render([labeledObservation(south, heading: false)])
    let update = SourcePDF(data: retained, permit: permit)
    let target = try await update.readingPage(at: 0)
    try #require(
        target.hasCompleteText && target.blocks.first?.kind == .body && target.blocks.first?.text == south)
    let moved = try #require(target.blocks.first { $0.text == instruction }?.id)
    try #require(try target.passage(at: moved).section == nil)
    #expect(try await update.resolve(fromSouth) == .exact(moved))
    let legacy: PassageMatch = length < 160 ? .exact(moved) : .missing(section: nil)
    #expect(try await update.resolve(withoutNeighborRoles(fromSouth)) == legacy)
    #expect(try await update.resolve(fromNorth) == .missing(section: nil))
    let resolved = try await RevisionTarget.resolve(
        fromNorth, in: retained, permit: permit, resolution: .automatic, prior: nil
    ) {}
    guard case .needsChoice(.missing(section: nil)) = resolved else {
        Issue.record("The removed section requires an explicit recovery choice")
        return
    }
}

@Test(arguments: [95, 96, 97, 161]) @MainActor
func aPromotedHeadingNeedsMoreThanAnOldParagraphEnding(length: Int) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let suffix = String(repeating: "i", count: length - 1)
    let north = "N" + suffix
    let south = "S" + suffix
    func source(_ label: String, heading: Bool) -> SourcePDF {
        SourcePDF(data: SyntheticPDF.render([labeledObservation(label, heading: heading)]), permit: permit)
    }
    let original = try await source(north, heading: false).readingPage(at: 0)
    let anchor = SourcePosition(page: 0, offset: length + 1)
    let saved = try original.passage(at: anchor)
    try #require(saved.section == nil && saved.quote == "Record the water level at noon.")
    let promoted = source(north, heading: true)
    let changed = source(south, heading: true)
    try #require(try await promoted.readingPage(at: 0).blocks.first?.text == north)
    let target = try await changed.readingPage(at: 0).passage(at: anchor)
    try #require(target.section == String(south.prefix(160)) && target.quote == saved.quote)
    // At the limit the old paragraph may have had a different beginning,
    // even if its entire stored ending is now the heading.
    let expected: PassageMatch = length < 96 ? .exact(anchor) : .missing(section: nil)
    for passage in [saved, try withoutNeighborRoles(saved)] {
        #expect(try await changed.resolve(passage) == .missing(section: nil))
        #expect(try await promoted.resolve(passage) == expected)
    }
}

@Test(arguments: [false, true]) @MainActor
func matchingHeadingExcerptsCannotProveAnUnseenMiddle(stillHeading: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let prefix = String(repeating: "i", count: 160)
    let suffix = String(repeating: "l", count: 96)
    func source(_ middle: String, heading: Bool) -> SourcePDF {
        var page = ProofPage()
        page.line(prefix + middle + suffix, y: 680, size: heading ? 6 : 4, face: heading ? .heading : .serif)
        page.line("Record the water level at noon.", y: 560, size: 4)
        page.line("Close the cover.", y: 500, size: 4)
        return SourcePDF(data: SyntheticPDF.render([page]), permit: permit)
    }
    let original = try await source("N", heading: true).readingPage(at: 0)
    let anchor = SourcePosition(page: 0, offset: 258)
    let saved = try original.passage(at: anchor)
    try #require(original.blocks.first?.text == prefix + "N" + suffix && saved.section == prefix)
    let updated = source("S", heading: stillHeading)
    let current = try await updated.readingPage(at: 0)
    try #require(current.hasCompleteText && current.blocks.first?.text == prefix + "S" + suffix)
    let target = try current.passage(at: anchor)
    try #require(target.section == (stillHeading ? prefix : nil) && target.quote == saved.quote)
    #expect(try await updated.resolve(saved) == .missing(section: nil))
    #expect(try await updated.resolve(withoutNeighborRoles(saved)) == .missing(section: nil))
}

@Test @MainActor
func aQuotedHeadingCannotSupplyTheMissingStartOfItsPredecessor() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let suffix = String(repeating: "i", count: 96)
    func source(_ initial: String, heading: Bool) -> SourcePDF {
        var page = ProofPage()
        page.line(initial + suffix, y: 680, size: heading ? 10 : 6, face: heading ? .heading : .serif)
        page.line("Daily observations", y: 620, size: 8, face: .heading)
        page.line("Inspect the dial.", y: 560, size: 6)
        page.line("Close the cover.", y: 500, size: 6)
        return SourcePDF(data: SyntheticPDF.render([page]), permit: permit)
    }
    let anchor = SourcePosition(page: 0, offset: 98)
    let original = try await source("N", heading: true).readingPage(at: 0)
    let saved = try original.passage(at: anchor)
    try #require(original.blocks.first?.kind == .title)
    try #require(saved.section == "Daily observations" && saved.quote == saved.section)
    let update = source("S", heading: false)
    let target = try await update.readingPage(at: 0)
    try #require(target.blocks.first?.kind == .body && target.blocks.first?.text == "S" + suffix)
    try #require(try target.passage(at: anchor).section == saved.section)
    #expect(try await update.resolve(saved) == .missing(section: anchor))
    #expect(try await update.resolve(withoutNeighborRoles(saved)) == .missing(section: anchor))
}

@Test(arguments: [0, 193, 385]) @MainActor
func aClippedQuotedHeadingCanHideTheOriginalPredecessor(offset: Int) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let suffix = String(repeating: "i", count: 159)
    let label = "S" + suffix
    let heading = label + String(repeating: "l", count: 226)
    func source(_ initial: String, restyled: Bool) -> SourcePDF {
        var page = ProofPage()
        page.line(initial + suffix, y: 680, size: restyled ? 3 : 5, face: restyled ? .serif : .heading)
        page.line(heading, y: 620, size: 4, face: .heading)
        page.line("Inspect the dial.", y: 560, size: 3)
        page.line("Close the cover.", y: 500, size: 3)
        return SourcePDF(data: SyntheticPDF.render([page]), permit: permit)
    }
    let original = try await source("N", restyled: false).readingPage(at: 0)
    let anchor = SourcePosition(page: 0, offset: 161 + offset)
    let saved = try original.passage(at: anchor)
    try #require(original.blocks.first?.kind == .title && saved.section == label)
    try #require(saved.quote?.utf16.count == 384)
    let update = source("S", restyled: true)
    let target = try await update.readingPage(at: 0)
    try #require(target.blocks.first?.kind == .body && target.blocks.first?.text == label)
    try #require(try target.passage(at: anchor).section == label)
    #expect(try await update.resolve(saved) == .missing(section: nil))
}

@Test @MainActor
func introducingAPageCannotRedirectToAShorterHeading() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let prefix = String(repeating: "i", count: 160)
    let suffix = String(repeating: "l", count: 96)
    let selected = prefix + "North " + suffix
    let other = prefix + suffix
    let instruction = "Record the water level at noon."
    func page(_ label: String) -> ProofPage {
        var p = ProofPage()
        p.line(label, y: 680, size: 5, face: .heading)
        p.line(instruction, y: 560, size: 3)
        p.line("Close the cover.", y: 500, size: 3)
        return p
    }
    let pages = [page(selected), page(other)]
    let old = SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
    let original = try await old.readingPage(at: 0)
    let anchor = try #require(original.blocks.first { $0.text == instruction }?.id)
    let saved = try original.passage(at: anchor)
    try #require(saved.section == prefix && original.blocks.first?.text == selected)
    var intro = ProofPage()
    intro.line("Introduction", y: 680)
    let data = SyntheticPDF.render([intro] + pages)
    let new = SourcePDF(data: data, permit: permit)
    let correct = try await new.readingPage(at: 1)
    let wrong = try await new.readingPage(at: 2)
    try #require(correct.hasCompleteText && wrong.hasCompleteText)
    try #require(correct.blocks.first?.text == selected && wrong.blocks.first?.text == other)
    try #require(correct.blocks.contains { $0.text == instruction })
    try #require(wrong.blocks.contains { $0.text == instruction })
    for record in [saved, try withoutNeighborRoles(saved)] {
        let match = try await new.resolve(record)
        #expect(match == .missing(section: nil))
        let resolution = try await RevisionTarget.resolve(
            record, in: data, permit: permit, resolution: .automatic, prior: nil
        ) {}
        guard case .needsChoice(.missing(section: nil)) = resolution else {
            Issue.record("The original heading exceeds both excerpts and requires a choice.")
            return
        }
    }
}

@Test(arguments: [false, true], [false, true]) @MainActor
func changingTheStyleOfTheSavedLineCannotSelectAnotherChapter(titled: Bool, preceding: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let instruction = "Inspect the pump"
    func page(_ chapter: String, heading: Bool) -> ProofPage {
        var p = ProofPage()
        if titled { p.line(chapter, y: 680, size: 12, face: .heading) }
        if preceding { p.line("Open the gauge.", y: 620, size: 6) }
        p.line(instruction, y: 560, size: heading ? 10 : 6, face: heading ? .heading : .serif)
        p.line("Close the cover.", y: 500, size: 6)
        p.line("Turn off the light.", y: 440, size: 6)
        return p
    }
    func source(swapped: Bool) -> SourcePDF {
        let pages = [page("North quay", heading: !swapped), page("South quay", heading: swapped)]
        return SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
    }
    let original = source(swapped: false)
    let update = source(swapped: true)
    let first = try await original.readingPage(at: 0)
    let second = try await original.readingPage(at: 1)
    let a = try #require(first.blocks.first { $0.text == instruction }?.id)
    let b = try #require(second.blocks.first { $0.text == instruction }?.id)
    let saved = try first.passage(at: a)
    try #require(saved.section == instruction)
    try #require(try await update.readingPage(at: 0).passage(at: a).section == (titled ? "North quay" : nil))
    try #require(try await update.readingPage(at: 1).passage(at: b).section == instruction)
    if titled && !preceding {
        // The immediately preceding, different chapter title excludes the wrong copy.
        #expect(try await update.resolve(saved) != .exact(b))
    } else {
        #expect(try await update.resolve(saved) == .ambiguous([a, b]))
        let other = try second.passage(at: b)
        #expect(try await update.resolve(other) != .exact(a))
    }
}
