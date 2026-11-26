import Foundation

/// 音频文件名解析规则：一段正则加三个捕获组编号。
/// 做成数据而不是写死的格式，换一种命名的音频版只需改设置。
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

    /// `002 板块 - 标题-<32位十六进制>.mp3` 这一类的命名
    public static let standard = FilenameRule(
        pattern: #"^(\d{1,4})\s*(?:[-_.]+\s*)?(.*?)\s+-\s+(.+?)(?:\s*-[0-9A-Fa-f]{8,})?$"#,
        trackGroup: 1, sectionGroup: 2, titleGroup: 3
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
    /// 解析不出任何结构时返回 nil（文件仍然可以导入，名字直接用文件名）。
    /// 只有用户配置的正则本身不合法才抛错。
    public static func parse(_ fileName: String, rule: FilenameRule = .standard) throws -> ParsedFilename? {
        let stem = (fileName as NSString).deletingPathExtension
        // 有些来源把空格和撇号都写成下划线。缩写里的撇号有固定形态（"Paraguay_s"、"don_t"），
        // 其余下划线一律当空格；不能一概当成撇号，否则 "Letters_to_the_editor" 会被拆坏。
        // 注意不能用 \b：下划线本身算单词字符，"don_t_we" 里 t 后面没有词边界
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

        // 1. 用户规则
        let whole = NSRange(cleaned.startIndex..., in: cleaned)
        if let match = regex.firstMatch(in: cleaned, range: whole) {
            let result = ParsedFilename(
                track: group(match, rule.trackGroup, in: cleaned).flatMap { Int($0) },
                section: group(match, rule.sectionGroup, in: cleaned),
                title: group(match, rule.titleGroup, in: cleaned)
            )
            if result.track != nil || result.title != nil { return result }
        }

        // 2. 只有编号：`068`
        if let number = Int(cleaned) {
            return ParsedFilename(track: number)
        }

        // 3. `编号 - 标题`（没有板块）
        if let simple = try? NSRegularExpression(pattern: #"^(\d{1,4})\s*[-_.]+\s*(.+)$"#),
           let match = simple.firstMatch(in: cleaned, range: whole) {
            return ParsedFilename(track: Int(group(match, 1, in: cleaned) ?? ""), title: group(match, 2, in: cleaned))
        }

        // 4. `板块 - 标题`（没有编号）
        if let range = cleaned.range(of: " - ") {
            return ParsedFilename(
                section: String(cleaned[..<range.lowerBound]).trimmingCharacters(in: .whitespaces),
                title: String(cleaned[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            )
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
