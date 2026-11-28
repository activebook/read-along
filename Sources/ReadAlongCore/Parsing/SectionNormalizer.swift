import Foundation

/// Normalizes section titles by folding case, diacritics, width, and punctuation,
/// and treating `&` and `and` equivalently so contents pages and audio filenames match reliably.
public struct SectionNormalizer: Sendable, Hashable {
    /// Normalized alias key -> normalized canonical target key.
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

    /// Returns the normalized canonical key for `name`, or `nil` if empty.
    public func key(for name: String?) -> String? {
        guard let name else { return nil }
        let normalized = Self.normalize(name)
        guard !normalized.isEmpty else { return nil }
        return aliases[normalized] ?? normalized
    }
}
