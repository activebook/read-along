import Foundation

/// 板块名归一化：忽略大小写、变音符、全半角与标点，`&` 与 `and` 视为同一个词。
/// 两侧（目录页、音频文件名）各自写法不同也能落到同一个键上。
public struct SectionNormalizer: Sendable, Hashable {
    /// 归一化后的别名 → 归一化后的目标名
    private var aliases: [String: String]

    public init(aliases: [String: String] = [:]) {
        self.aliases = Dictionary(
            aliases.map { (Self.normalize($0.key), Self.normalize($0.value)) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    public static func normalize(_ text: String) -> String {
        let folded = text.folding(
            options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US")
        )
        let withWords = folded.replacingOccurrences(of: "&", with: " and ")
        let kept = withWords.unicodeScalars.map { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == " " ? Character(scalar) : " "
        }
        return String(kept)
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
    }

    /// 名字的归一化键；空名字返回 nil
    public func key(for name: String?) -> String? {
        guard let name else { return nil }
        let normalized = Self.normalize(name)
        guard !normalized.isEmpty else { return nil }
        return aliases[normalized] ?? normalized
    }
}
