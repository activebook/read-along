import Foundation

/// 短文本相似度（目录描述 ↔ 音频标题），0…1。
/// 精确重合与“逐词模糊重合”取较大者：前者奖励原词命中，后者容忍拼写变形（political / politics）。
public enum TextSimilarity {
    /// 多语言常见虚词，比较时忽略
    private static let stopwords: Set<String> = [
        "a", "an", "the", "of", "in", "on", "at", "to", "for", "and", "or", "is", "are",
        "this", "that", "with", "from", "by", "vs", "v", "de", "la", "le", "des", "der", "die", "das", "und", "的",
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
        // 没有实词时（如纯数字标题）直接比整串
        guard !ta.isEmpty, !tb.isEmpty else { return dice(a, b) }
        let exact = 2 * Double(Set(ta).intersection(tb).count) / Double(ta.count + tb.count)
        let fuzzy = (covers(ta, tb) + covers(tb, ta)) / 2
        return max(exact, fuzzy)
    }

    /// `x` 里每个词在 `y` 里能找到的最佳匹配的平均分
    private static func covers(_ x: [String], _ y: [String]) -> Double {
        let total = x.reduce(0.0) { sum, token in
            sum + (y.map { match(token, $0) }.max() ?? 0)
        }
        return total / Double(x.count)
    }

    private static func match(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        // 很短的词只认精确匹配，避免 "red" / "def" 之类的假相似
        guard a.count >= 4, b.count >= 4 else { return 0 }
        return dice(a, b)
    }

    /// 字符二元组 Dice 系数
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
