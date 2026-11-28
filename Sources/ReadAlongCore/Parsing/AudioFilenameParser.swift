import Foundation

/// Configurable rule for extracting track number, section, and title from an audio filename.
public struct FilenameRule: Codable, Hashable, Sendable {
    public var pattern: String
    public var trackGroup: Int?
    public var sectionGroup: Int?
    public var titleGroup: Int?

    public init(pattern: String, trackGroup: Int?, sectionGroup: Int?, titleGroup: Int?) {
        self.pattern = pattern
        self.trackGroup = trackGroup
        self.sectionGroup = sectionGroup
        self.titleGroup = titleGroup
    }

    /// Matches patterns like `002 Section - Title-0123456789abcdef.mp3`.
    public static let standard = FilenameRule(
        pattern: #"^(\d{1,4})\s*(?:[-_.]+\s*)?(.*?)\s+-\s+(.+?)(?:\s*-[0-9A-Fa-f]{8,})?$"#,
        trackGroup: 1,
        sectionGroup: 2,
        titleGroup: 3
    )
}

public struct ParsedFilename: Hashable, Sendable {
    public var track: Int?
    public var section: String?
    public var title: String?

    public init(track: Int? = nil, section: String? = nil, title: String? = nil) {
        self.track = track
        self.section = section
        self.title = title
    }
}

public enum AudioFilenameParser {
    /// Parses an audio filename into structured metadata.
    /// Returns `nil` when no recognizable structure exists; throws only if `rule.pattern` is invalid regex.
    public static func parse(_ fileName: String, rule: FilenameRule = .standard) throws -> ParsedFilename? {
        let stem = (fileName as NSString).deletingPathExtension
        // Convert underscore-encoded apostrophes in possessives/contractions (e.g. "Paraguay_s", "don_t")
        // before replacing remaining underscores with spaces.
        // Avoid `\b` because `_` is a word character in regex ("don_t_we" has no boundary after `t`).
        let cleaned = stem
            .replacingOccurrences(of: #"(?<=\p{L})_([st])(?!\p{L})"#, with: "'$1", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)

        let regex: NSRegularExpression
        do {
            regex = try NSRegularExpression(pattern: rule.pattern)
        } catch {
            throw ReadAlongError.invalidPattern(rule.pattern)
        }

        // 1. Primary configured rule.
        let whole = NSRange(cleaned.startIndex..., in: cleaned)
        if let match = regex.firstMatch(in: cleaned, range: whole) {
            let result = ParsedFilename(
                track: group(match, rule.trackGroup, in: cleaned).flatMap { Int($0) },
                section: group(match, rule.sectionGroup, in: cleaned),
                title: group(match, rule.titleGroup, in: cleaned)
            )
            if result.track != nil || result.title != nil { return result }
        }

        // Strip trailing content-hash suffix before fallback rules.
        let withoutHash = cleaned
            .replacingOccurrences(of: #"\s*-[0-9A-Fa-f]{8,}$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let fallbackRange = NSRange(withoutHash.startIndex..., in: withoutHash)

        // 2. Numeric-only track name: `068`.
        if let number = Int(withoutHash) {
            return ParsedFilename(track: number)
        }

        // 3. `Track - Title` (no section).
        if let simple = try? NSRegularExpression(pattern: #"^(\d{1,4})\s*[-_.]+\s*(.+)$"#),
           let match = simple.firstMatch(in: withoutHash, range: fallbackRange) {
            return ParsedFilename(
                track: Int(group(match, 1, in: withoutHash) ?? ""),
                title: group(match, 2, in: withoutHash)
            )
        }

        // 4. `Section - Title` (no track number).
        if let range = withoutHash.range(of: " - ") {
            let section = String(withoutHash[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let title = String(withoutHash[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !title.isEmpty {
                return ParsedFilename(section: section.isEmpty ? nil : section, title: title)
            }
        }
        return nil
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int?, in text: String) -> String? {
        guard let index, index > 0, index < match.numberOfRanges,
              let range = Range(match.range(at: index), in: text) else { return nil }
        let value = text[range].trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }
}
