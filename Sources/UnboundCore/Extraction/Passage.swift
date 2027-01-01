import CryptoKit
import Foundation

private let sectionLimit = 160
private let neighborLimit = 96

extension ReadingBlock {
    fileprivate var isHeading: Bool { kind == .title || kind == .heading }
    fileprivate var sectionLabel: String { String(text.prefix(sectionLimit)) }
    fileprivate var textDigest: Data { Data(SHA256.hash(data: Data(text.utf8))) }

    // At the prefix limit, equal excerpts can overlap by different amounts.
    // A longer label leaves a gap. Its length cannot establish a match.
    fileprivate var coveredLabelLength: Int? {
        let limit = sectionLimit + neighborLimit
        let count = text.prefix(limit + 1).count
        return (sectionLimit...limit).contains(count) ? count : nil
    }
}

private enum Neighbor {
    case before, after

    func excerpt(_ text: String) -> String {
        switch self {
        case .before: String(text.suffix(neighborLimit))
        case .after: String(text.prefix(neighborLimit))
        }
    }
}

/// A PDF location remains usable if policy forbids retaining any of the textual context.
public struct Passage: Codable, Equatable, Sendable {
    public let position: SourcePosition
    public let block: SourcePosition?
    public let bounds: CGRect?
    public var quote: String? { context?.quote }
    public var section: String? { context?.section }
    fileprivate let context: TextContext?

    fileprivate struct TextContext: Codable, Equatable, Sendable {
        let quote: String
        let offset: Int
        let clipping: Clipping?
        let section: String?
        let before: String?
        let after: String?
        // Legacy excerpts do not record whether their text was a heading.
        let beforeIsHeading: Bool?
        let afterIsHeading: Bool?
        let beforeHeadingLength: Int?
        // The section can only establish the start of a preceding heading.
        // Keep the other comparisons inside the revocable context of the quote.
        let beforeParagraphDigest: Data?
        let afterDigest: Data?

        enum Clipping: String, Codable, Sendable {
            case leading, trailing, both

            init?(_ window: NSRange, length: Int) {
                switch (window.location > 0, NSMaxRange(window) < length) {
                case (true, true): self = .both
                case (true, false): self = .leading
                case (false, true): self = .trailing
                case (false, false): return nil
                }
            }
        }

        // Only a deliberately clipped edge can lie inside the new block.
        // The size limit alone cannot distinguish “10” from the start of “100”.
        func accepts(_ range: NSRange, length: Int) -> Bool {
            (range.location == 0 || clipping == .leading || clipping == .both)
                && (NSMaxRange(range) == length || clipping == .trailing || clipping == .both)
        }

        enum Agreement: Equatable {
            case contextual, compatible, conflict
            // Matching words under a newly styled label can identify a
            // unique quote, but typography cannot decide between copies.
            case restyled
            // An unproven label may be another copy. Never follow it alone.
            case unconfirmed
            // A compatible copy can also prove a legacy predecessor was complete.
            case coveredParagraph(String)
            // Another copy must show the same words as ordinary text.
            case possiblePromotion([String])
        }

        private func conflictsWithHeading(_ previous: ReadingBlock?, excerpt: String?) -> Bool {
            guard let previous, let before, let excerpt else { return false }
            let knownHeading = beforeIsHeading == true || previous.isHeading
            guard before.count == neighborLimit else { return knownHeading && before != excerpt }

            // A saved paragraph has no prefix to check when it becomes a heading.
            guard beforeIsHeading != false, let section else { return knownHeading }

            // The quote can itself be the heading that supplied the section.
            // A clipped start can hide that overlap with a full-length label.
            let atLimit = section.count == sectionLimit
            let clippedStart = clipping == .leading || clipping == .both
            if section == quote.prefix(sectionLimit) || (atLimit && clippedStart) { return true }

            // In legacy records the section may belong to an earlier heading.
            // A complete label must share the saved ending to describe this one.
            guard atLimit || Neighbor.before.excerpt(section) == before else { return knownHeading }

            // Both excerpts must cover each label at the same offsets. Older
            // records cannot prove this once the section reaches its limit.
            if atLimit {
                guard let beforeHeadingLength, previous.coveredLabelLength == beforeHeadingLength else {
                    return true
                }
            }
            return previous.sectionLabel != section || before != excerpt
        }

        private enum Evidence {
            case absent, incomplete, same, changed

            init(
                _ saved: String?, _ current: String?, digest: Data?, currentDigest: Data?,
                checkedHeading: Bool = false
            ) {
                guard let saved, let current else {
                    self = .absent
                    return
                }
                if saved != current {
                    self = .changed
                } else if checkedHeading || saved.count < neighborLimit {
                    self = .same
                } else if let digest {
                    self = digest == currentDigest ? .same : .changed
                } else {
                    self = .incomplete
                }
            }
        }

        func matchesExcerpts(of saved: Self) -> Bool {
            guard after == saved.after,
                saved.beforeParagraphDigest == nil || saved.beforeParagraphDigest == beforeParagraphDigest,
                saved.afterDigest == nil || saved.afterDigest == afterDigest
            else { return false }
            return saved.before == nil || before == saved.before
        }

        private func labelChange(
            from saved: Self, priorBlocks: ArraySlice<ReadingBlock>, block: ReadingBlock,
            hiddenHeader: String?
        ) -> Agreement? {
            guard matchesExcerpts(of: saved) else { return nil }
            // A running label hidden at capture can reappear as the first
            // predecessor or as the heading above unchanged paragraphs.
            if saved.before == nil, before != nil { return .restyled }
            guard section != saved.section else { return nil }
            guard let label = saved.section else { return .restyled }

            // Either the selected line or its predecessor can replace the
            // enclosing section simply by becoming a heading.
            if block.isHeading || label == block.sectionLabel { return .restyled }
            guard let previous = priorBlocks.last else { return nil }
            if previous.isHeading { return saved.beforeIsHeading != true ? .restyled : nil }
            if saved.beforeIsHeading != false, previous.sectionLabel == label { return .restyled }

            // Several subheadings can change style at once. Look back to the
            // saved title, but require corroboration across additional headings.
            guard saved.beforeIsHeading != true else { return nil }
            var promoted: [String] = []
            var plainTitle = false
            func enclosingTitle() -> Agreement {
                promoted.count <= 1 ? .restyled : .possiblePromotion(promoted)
            }
            for earlier in priorBlocks.dropLast().reversed() {
                if earlier.isHeading {
                    if earlier.sectionLabel == label { return enclosingTitle() }
                    if plainTitle { return .possiblePromotion(promoted) }
                    promoted.append(earlier.text)
                } else if earlier.sectionLabel == label {
                    if promoted.isEmpty { return .restyled }
                    if earlier.kind == .body { plainTitle = true }
                }
            }
            if plainTitle { return enclosingTitle() }
            if !promoted.isEmpty, let hiddenHeader, hiddenHeader.prefix(sectionLimit) == label {
                return enclosingTitle()
            }
            return nil
        }

        private func coversFirstBlock(_ previous: ReadingBlock?, savedBlock: SourcePosition?) -> Bool {
            // Account for the entire original source span, including the line
            // break. The new block can be anywhere in the updated document.
            guard let previous, let text = section ?? before, savedBlock?.offset == text.utf16.count + 1
            else { return false }
            if section != nil { return text.count < sectionLimit && previous.text == text }

            // Code indentation can add spaces that hide a clipped prefix.
            // A suffix can start inside that indentation, past the newline.
            return previous.kind == .body && previous.fragments.count == 1
                && text.unicodeScalars.first != " " && !text.contains("\n")
                && previous.text.utf8.elementsEqual(text.utf8)
        }

        func compare(
            with other: Self?, priorBlocks: ArraySlice<ReadingBlock>, block: ReadingBlock,
            next: ReadingBlock?, savedBlock: SourcePosition?, hiddenHeader: String?
        ) -> Agreement {
            guard let other else { return .compatible }
            let previous = priorBlocks.last
            let longParagraph = beforeIsHeading == false && before?.count == neighborLimit
            // A style change can promote the original paragraph to a heading
            // while demoting a different label with the same ending to body.
            if longParagraph, let previous, previous.isHeading, before == other.before {
                if let beforeParagraphDigest, beforeParagraphDigest != previous.textDigest {
                    return .conflict
                }
                return .unconfirmed
            }
            let change = other.labelChange(
                from: self, priorBlocks: priorBlocks, block: block, hiddenHeader: hiddenHeader)
            if let section, let found = other.section, section != found {
                guard let change else { return .conflict }
                return change == .restyled ? .unconfirmed : change
            }
            if conflictsWithHeading(previous, excerpt: other.before) {
                // A competing ordinary copy can prove the saved ending was
                // the whole paragraph. The heading must match all of it.
                if section == nil, beforeIsHeading == nil, let before, before.count == neighborLimit,
                    change == .restyled, !block.isHeading, let previous, previous.isHeading,
                    previous.fragments.count == 1, previous.text.utf8.elementsEqual(before.utf8)
                {
                    return .possiblePromotion([previous.text])
                }
                // In an older record the section can be an earlier heading
                // whose ending happens to match the intervening paragraph.
                if beforeIsHeading == nil, before?.count == neighborLimit, before == other.before,
                    let section, section.count < sectionLimit, section == other.section, after == other.after
                {
                    return .unconfirmed
                }
                return .conflict
            }
            let preceding = Evidence(
                before, other.before, digest: beforeParagraphDigest,
                currentDigest: other.beforeParagraphDigest,
                checkedHeading: beforeIsHeading == true)
            let following = Evidence(
                after, other.after, digest: afterDigest, currentDigest: other.afterDigest)
            let contradiction = preceding == .changed || following == .changed
            if !contradiction, preceding != .incomplete, following != .incomplete {
                if let change { return change }
                if section == other.section, before == other.before, after == other.after,
                    before != nil || after != nil
                {
                    return .contextual
                }
                return .compatible
            }

            // A complete first paragraph can support a unique quote even
            // when the page ends here or the next block is a heading.
            // It cannot decide between copies or excuse a changed ending.
            if preceding == .incomplete, section == nil, other.section == nil, let previous,
                following == .same || (after == nil && other.after == nil),
                coversFirstBlock(previous, savedBlock: savedBlock)
            {
                return .coveredParagraph(previous.text)
            }

            // A repeated section can disappear, leaving its heading unique. Even if restyled
            // as ordinary text, the same label is not an independent neighboring paragraph.
            func supportsMove(_ block: ReadingBlock?, matching snippet: String, on side: Neighbor) -> Bool {
                guard let block, !block.isHeading else { return false }
                let wasHeading = side == .before ? beforeIsHeading : afterIsHeading
                guard wasHeading != true else { return false }
                if wasHeading == nil {
                    if side == .before {
                        // A preceding heading would have set the saved section.
                        guard section == nil else { return false }
                    } else {
                        // The next line's new style cannot confirm a clipped paragraph.
                        guard preceding == .incomplete, beforeIsHeading == nil,
                            coversFirstBlock(previous, savedBlock: savedBlock)
                        else { return false }
                    }
                }
                guard let heading = section ?? other.section else { return true }
                // A saved section at the limit may be only a prefix. A full preceding
                // excerpt could be the same heading's suffix, even with no overlap.
                if side == .before, section?.count == sectionLimit, snippet.count == neighborLimit {
                    return false
                }
                // Only the stored excerpt corroborates a match. Extra words
                // outside it cannot distinguish a restyled section label.
                return block.sectionLabel != heading && side.excerpt(heading) != snippet
            }
            if let before, preceding == .same, supportsMove(previous, matching: before, on: .before) {
                return .compatible
            }
            if let after, following == .same, supportsMove(next, matching: after, on: .after) {
                return .compatible
            }
            return contradiction ? .conflict : .unconfirmed
        }
    }

    public func coordinatesOnly() -> Self {
        Self(position: position, block: block, bounds: bounds, context: nil)
    }
}

public enum PassageMatch: Equatable, Sendable {
    case exact(SourcePosition)
    case ambiguous([SourcePosition])
    case missing(section: SourcePosition?)
}

extension ReadingPage {
    public func passage(at position: SourcePosition) throws -> Passage {
        guard contains(position) else { throw ReadingError.invalidPosition }
        guard let i = blocks.firstIndex(where: { $0.offset(of: position) != nil }),
            let offset = blocks[i].offset(of: position)
        else { return Passage(position: position, block: nil, bounds: nil, context: nil) }
        let block = blocks[i]
        let box = block.fragments.last { $0.readerRange.location <= offset }?.bounds
        let value = block.text as NSString
        let start = min(max(0, offset - 192), max(0, value.length - 384))
        let window = value.rangeOfComposedCharacterSequences(
            for: NSRange(location: start, length: min(384, value.length)))
        let previous = blocks[..<i].last
        let next = blocks[(i + 1)...].first
        let before = previous.map { Neighbor.before.excerpt($0.text) }
        let after = next.map { Neighbor.after.excerpt($0.text) }
        let context = Passage.TextContext(
            quote: value.substring(with: window), offset: offset - window.location,
            clipping: .init(window, length: value.length),
            section: blocks[...i].last(where: \.isHeading)?.sectionLabel,
            before: before,
            after: after,
            beforeIsHeading: previous?.isHeading,
            afterIsHeading: next?.isHeading,
            beforeHeadingLength: previous?.isHeading == true ? previous?.coveredLabelLength : nil,
            beforeParagraphDigest: previous?.isHeading == false && before?.count == neighborLimit
                ? previous?.textDigest : nil,
            afterDigest: after?.count == neighborLimit ? next?.textDigest : nil)
        return Passage(position: position, block: block.id, bounds: box, context: context)
    }
}

private struct HiddenLabel {
    var mayContradict = false
    var mayMatch = false

    mutating func consider(
        _ header: String, firstBlock: Bool, hasSection: Bool, saved: Passage.TextContext
    ) {
        // A suppressed first line might have been the immediate predecessor.
        // Only a complete match rules out a lost contradiction.
        if firstBlock, let before = saved.before {
            if before != header || before.count == neighborLimit { mayContradict = true }
            if Neighbor.before.excerpt(header) == before { mayMatch = true }
        }
        // It might also have supplied the section for subsequent paragraphs,
        // up to the next visible heading. A label already hidden at capture
        // cannot give another hidden copy priority over a visible one.
        guard !hasSection else { return }
        if let section = saved.section {
            if section != header || section.count == sectionLimit { mayContradict = true }
            if header.prefix(sectionLimit) == section { mayMatch = true }
        } else if !firstBlock || saved.before == nil {
            mayMatch = true
        }
    }
}

extension SourcePDF {
    /// Search only for literal text. Similar spelling or a nearby page number is never proof.
    public nonisolated func resolve(_ passage: Passage) async throws -> PassageMatch {
        let summary = try await inspect()
        guard summary.allowsCopy, let context = passage.context, !context.quote.isEmpty,
            (0...context.quote.utf16.count).contains(context.offset)
        else { return .missing(section: nil) }
        let limit = 64
        var candidates: [(position: SourcePosition, agreement: Passage.TextContext.Agreement)] = []
        var ordinaryLabels: [[String]] = []
        var heading: SourcePosition?
        var matchingLabels = 0
        var textMayBeMissing = false
        var hiddenLabel = HiddenLabel()
        pages: for index in 0..<summary.pageCount {
            let page = try await readingPage(at: index)
            // Extraction can skip a whole page or individual lines with unusable bounds.
            // Keep searching the remaining blocks for choices the reader can verify.
            if !page.hasCompleteText { textMayBeMissing = true }
            // The neighboring page already established a second copy, whatever
            // kind of block either occurrence became during paragraph assembly.
            if let section = context.section, let header = page.runningHeader,
                header.prefix(sectionLimit) == section
            {
                matchingLabels = 2
            }
            // A running header or page number can hide a copy of the quote or section.
            // A label collision alone only rules out the section fallback.
            for line in page.suppressedLines {
                try Task.checkCancellation()
                if line.range(of: context.quote, options: .literal) != nil { textMayBeMissing = true }
                if matchingLabels < 2, let section = context.section, line.prefix(sectionLimit) == section {
                    matchingLabels += 1
                }
            }
            let hiddenHeader = page.blocks.first?.id.offset == 0 ? nil : page.runningHeader
            for (i, block) in page.blocks.enumerated() {
                try Task.checkCancellation()
                // A longer heading can share the entire stored label. It rules
                // out a unique section but cannot by itself prove a destination.
                if matchingLabels < 2, block.isHeading, block.sectionLabel == context.section {
                    matchingLabels += 1
                    if block.text == context.section { heading = block.id }
                }
                let text = block.text as NSString
                var start = 0
                while start < text.length {
                    let range = text.range(
                        of: context.quote, options: .literal,
                        range: NSRange(location: start, length: text.length - start))
                    if range.location == NSNotFound { break }
                    let position = block.position(atUTF16: range.location + context.offset)
                    let agreement: Passage.TextContext.Agreement
                    if context.accepts(range, length: text.length) {
                        let other = try page.passage(at: position).context
                        if let header = hiddenHeader {
                            hiddenLabel.consider(
                                header, firstBlock: i == 0, hasSection: other?.section != nil, saved: context)
                        }
                        agreement = context.compare(
                            with: other, priorBlocks: page.blocks[..<i], block: block,
                            next: page.blocks[(i + 1)...].first, savedBlock: passage.block,
                            hiddenHeader: hiddenHeader
                        )
                        if case .coveredParagraph(let text) = agreement { ordinaryLabels.append([text]) }
                        // Even a clipped legacy record can justify offering
                        // both copies when neither could prove a move alone.
                        if let other, context.section != nil, other.section == context.section,
                            !block.isHeading, other.beforeIsHeading == false,
                            agreement != .conflict, other.matchesExcerpts(of: context)
                        {
                            var labels: [String] = []
                            for prior in page.blocks[..<i].dropLast().reversed() {
                                if prior.isHeading { break }
                                if prior.kind == .body { labels.append(prior.text) }
                            }
                            if !labels.isEmpty { ordinaryLabels.append(labels) }
                        }
                    } else {
                        agreement = .conflict
                    }
                    // Rejected copies still count toward the search bound and quote uniqueness.
                    candidates.append((position, agreement))
                    if candidates.count == limit { break pages }
                    start = range.location + 1
                }
            }
        }
        _ = try await inspect()
        // An incomplete search cannot prove that a passage or section is unique.
        let complete = !textMayBeMissing && candidates.count < limit
        let section = complete && matchingLabels == 1 ? heading : nil
        // Check both page orders. One copy must account for the whole sequence
        // in order. Never combine unrelated labels to invent a competing copy.
        for i in candidates.indices {
            guard case .possiblePromotion(let titles) = candidates[i].agreement else { continue }
            let supported = ordinaryLabels.contains { labels in
                var remaining = titles[...]
                for label in labels where remaining.first == label {
                    remaining.removeFirst()
                    if remaining.isEmpty { return true }
                }
                return false
            }
            candidates[i].agreement = supported ? .unconfirmed : .conflict
        }
        let matches = candidates.filter { $0.agreement != .conflict }
        // Several plausible copies remain selectable even when none can stand alone.
        if matches.isEmpty || (matches.count == 1 && matches[0].agreement == .unconfirmed) {
            return .missing(section: section)
        }
        if complete, candidates.count == 1, !hiddenLabel.mayContradict, let first = matches.first,
            context.quote.count >= 12
        {
            return .exact(first.position)
        }
        let contextual = matches.filter { $0.agreement == .contextual }
        if complete, !hiddenLabel.mayMatch, contextual.count == 1, let first = contextual.first,
            !matches.contains(where: { $0.agreement == .unconfirmed || $0.agreement == .restyled })
        {
            return .exact(first.position)
        }
        return .ambiguous(matches.map(\.position))
    }
}
