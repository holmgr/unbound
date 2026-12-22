import Foundation

/// Scored independently per clean document. Emit counts, never input strings.
struct WordScore: Equatable {
    let count: Int
    let errors: Int

    var meetsThreshold: Bool { count > 0 && 100 * errors <= count }

    /// The annotation index and original hyphenated spelling must both match.
    static func compare(_ reference: String, _ reading: String, wraps: [Int: String] = [:]) -> Self {
        func tokens(_ text: String) -> [Substring] {
            text.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace)
        }
        let expected = tokens(reference)
        var words = tokens(reading)
        for (index, printed) in wraps.sorted(by: { $0.key < $1.key }) {
            guard words.indices.contains(index), expected.indices.contains(index),
                let hyphen = printed.firstIndex(of: "-")
            else { continue }
            var joined = printed
            joined.remove(at: hyphen)
            guard joined == expected[index] else { continue }
            if words[index] == printed {
                words[index] = joined[...]
            } else if index + 1 < words.count, words[index].hasSuffix("-"),
                words[index] + words[index + 1] == printed
            {
                words.replaceSubrange(index...(index + 1), with: [joined[...]])
            }
        }
        return Self(count: expected.count, errors: distance(expected[...], words[...]))
    }

    private static func distance(_ reference: ArraySlice<Substring>, _ reading: ArraySlice<Substring>) -> Int
    {
        var a = reference
        var b = reading
        while !a.isEmpty && a.first == b.first {
            a.removeFirst()
            b.removeFirst()
        }
        while !a.isEmpty && a.last == b.last {
            a.removeLast()
            b.removeLast()
        }
        if a.isEmpty || b.isEmpty { return a.count + b.count }
        var previous = Array(0...b.count)
        var current = previous
        for (i, expected) in a.enumerated() {
            current[0] = i + 1
            for (j, actual) in b.enumerated() {
                let replace = previous[j] + (expected == actual ? 0 : 1)
                current[j + 1] = min(replace, previous[j + 1] + 1, current[j] + 1)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}
