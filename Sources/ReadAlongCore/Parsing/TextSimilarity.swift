import Foundation

/// Computes short-text similarity in `0...1` between a contents descriptor and an audio title.
/// Uses the maximum of exact token Dice overlap and fuzzy per-token coverage so exact hits score
/// highly while morphological variants (e.g. "political" vs "politics") still correlate.
public enum TextSimilarity {
    private static let stopwords: Set<String> = [
        "a", "an", "the", "of", "in", "on", "at", "to", "for", "and", "or", "is", "are",
        "this", "that", "with", "from", "by", "vs", "v", "de", "la", "le", "des", "der", "die", "das", "und",
    ]

    public static func tokens(_ text: String) -> [String] {
        SectionNormalizer.normalize(text)
            .split(separator: " ")
            .map(String.init)
            .filter { !stopwords.contains($0) }
    }

    public static func score(_ lhs: String, _ rhs: String) -> Double {
        let a = SectionNormalizer.normalize(lhs), b = SectionNormalizer.normalize(rhs)
        if a.isEmpty || b.isEmpty { return 0 }
        if a == b { return 1 }
        let ta = tokens(lhs), tb = tokens(rhs)
        // Fall back to character bigram Dice when neither string has content words (e.g. numeric titles).
        guard !ta.isEmpty, !tb.isEmpty else { return dice(a, b) }
        let exact = 2 * Double(Set(ta).intersection(tb).count) / Double(ta.count + tb.count)
        let fuzzy = (covers(ta, tb) + covers(tb, ta)) / 2
        return max(exact, fuzzy)
    }

    /// Average best-match score for each token in `x` against tokens in `y`.
    private static func covers(_ x: [String], _ y: [String]) -> Double {
        let total = x.reduce(0.0) { sum, token in
            sum + (y.map { match(token, $0) }.max() ?? 0)
        }
        return total / Double(x.count)
    }

    private static func match(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        // Short words require exact matches to avoid spurious overlap (e.g. "red" vs "def").
        guard a.count >= 4, b.count >= 4 else { return 0 }
        return dice(a, b)
    }

    /// Character bigram Dice similarity coefficient.
    static func dice(_ a: String, _ b: String) -> Double {
        let ga = bigrams(a), gb = bigrams(b)
        guard !ga.isEmpty, !gb.isEmpty else { return 0 }
        var counts: [String: Int] = [:]
        for gram in ga { counts[gram, default: 0] += 1 }
        var shared = 0
        for gram in gb {
            if let left = counts[gram], left > 0 {
                counts[gram] = left - 1
                shared += 1
            }
        }
        return 2 * Double(shared) / Double(ga.count + gb.count)
    }

    private static func bigrams(_ text: String) -> [String] {
        let chars = Array(text)
        guard chars.count > 1 else { return chars.map(String.init) }
        return (0..<(chars.count - 1)).map { String(chars[$0...($0 + 1)]) }
    }
}
