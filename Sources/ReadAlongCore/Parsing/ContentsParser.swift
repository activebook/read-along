import Foundation

/// 带位置的一行文本。`x` / `top` 是相对页面左上角的点数；`size` 是字号（OCR 时是行框高度，
/// 受这一行有没有上下伸部字母影响，噪声大）；`width` 是行框宽度，配合字数可以得到稳定的字号估计。
/// 位置只用来还原阅读顺序，不依赖它做任何精确排版判断。
public struct TextLine: Codable, Hashable, Sendable {
    public var text: String
    /// 物理页码，从 1 开始
    public var page: Int
    public var x: Double
    public var top: Double
    public var size: Double?
    public var pageHeight: Double?
    public var width: Double?

    public init(text: String, page: Int, x: Double, top: Double, size: Double? = nil, pageHeight: Double? = nil, width: Double? = nil) {
        self.text = text
        self.page = page
        self.x = x
        self.top = top
        self.size = size
        self.pageHeight = pageHeight
        self.width = width
    }

    /// 字号估计：优先用“行宽 ÷ 非空白字符数”（对整行取平均，比行高稳定得多），没有行宽时退回行高。
    var scale: Double? {
        let characters = Double(text.filter { !$0.isWhitespace }.count)
        if let width, characters >= 3 { return width / characters }
        return size
    }
}

/// 目录页上的一条：第几页 + 板块 + 描述
public struct ContentsEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    /// 板块名的原文（可能是 nil：目录页没写或没识别出来）
    public var sectionTitle: String?
    /// 这一篇的起始页（物理页码）
    public var page: Int
    /// 条目文字（去掉开头的页码）
    public var descriptor: String
    /// 这条目录写在目录的第几页
    public var sourcePage: Int

    public init(id: Int, sectionTitle: String?, page: Int, descriptor: String, sourcePage: Int) {
        self.id = id
        self.sectionTitle = sectionTitle
        self.page = page
        self.descriptor = descriptor
        self.sourcePage = sourcePage
    }
}

/// 把目录页的文本行变成条目列表。
///
/// 依赖三个通用事实，不依赖任何刊物的固定版式：
/// 1. 条目以页码开头（`19 The two Cambridges`），页码不超过总页数；
/// 2. 同一页分栏时，左栏整体在右栏之前；
/// 3. 板块名写在它的条目之前。板块名优先用“音频文件名里出现过的板块名”做词典来认，
///    没有词典时才退到“短句、不以数字开头、首字母大写”的启发式。
public struct ContentsParser: Sendable {
    public var pageCount: Int
    public var knownSections: Set<String>
    /// 左边缘相距超过这个点数视为不同栏
    public var columnGap: Double

    public init(pageCount: Int, knownSections: Set<String> = [], columnGap: Double = 40) {
        self.pageCount = pageCount
        self.knownSections = knownSections
        self.columnGap = columnGap
    }

    public func parse(_ lines: [TextLine]) -> [ContentsEntry] {
        guard pageCount > 0, !lines.isEmpty else { return [] }
        let entryRegex = try! NSRegularExpression(pattern: #"^(\d{1,3})\s+(\S.*)$"#)

        // 用“像条目的行”的字号中位数做基准，只拦明显更小的字（订阅小字、广告说明、隐藏文本）。
        // 阈值放到 0.75：OCR 的字号估计有噪声，条目和板块名本身也会落到中位数的 0.8 倍左右，
        // 卡紧了会把它们一起扔掉。页眉行不靠这里，靠下面的页边带规则。
        let candidateSizes = lines.compactMap { line -> Double? in
            guard let scale = line.scale, entryPage(line.text, regex: entryRegex) != nil else { return nil }
            return scale
        }.sorted()
        let medianSize = candidateSizes.isEmpty ? nil : candidateSizes[candidateSizes.count / 2]

        func sizeIsBody(_ line: TextLine) -> Bool {
            guard let median = medianSize, let scale = line.scale else { return true }
            return scale >= 0.75 * median && scale <= 1.3 * median
        }

        var section: String?
        var entries: [ContentsEntry] = []
        var seen = Set<String>()

        // 板块名命中词典时是确定的信号，不再让带噪声的字号估计否决它
        for line in readingOrder(lines) where sizeIsBody(line) || knownSection(line.text) == true {
            if let page = entryPage(line.text, regex: entryRegex), (1...pageCount).contains(page) {
                // 页眉页脚里恰好以本页页码开头的行（“4 某某刊 某月某日”）不是条目
                if let height = line.pageHeight, page == line.page,
                   line.top < 0.05 * height || line.top > 0.95 * height { continue }
                let descriptor = String(line.text.drop(while: { $0.isNumber }).trimmingCharacters(in: .whitespaces))
                let key = "\(page)|\(SectionNormalizer.normalize(descriptor))"
                if seen.insert(key).inserted {
                    entries.append(ContentsEntry(
                        id: entries.count, sectionTitle: section, page: page,
                        descriptor: descriptor, sourcePage: line.page))
                }
            } else if isSectionHeader(line.text) {
                section = line.text
            }
        }
        return entries
    }

    // MARK: - 内部

    /// 条目行返回它指向的页码；页码超出总页数的（比如年份）不算
    private func entryPage(_ text: String, regex: NSRegularExpression) -> Int? {
        let nsText = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)),
              let page = Int(nsText.substring(with: match.range(at: 1))) else { return nil }
        return page
    }

    /// 有词典时：是否恰好是词典里的板块名
    private func knownSection(_ text: String) -> Bool? {
        knownSections.isEmpty ? nil : knownSections.contains(SectionNormalizer.normalize(text))
    }

    private func isSectionHeader(_ text: String) -> Bool {
        guard let first = text.first, !first.isNumber, first != "-",
              text.contains(where: \.isLetter) else { return false }
        if let known = knownSection(text) { return known }
        return (1...5).contains(text.split(separator: " ").count)
    }

    /// 阅读顺序：页 → 栏（按左边缘聚类，从左到右）→ 行（从上到下）
    private func readingOrder(_ lines: [TextLine]) -> [TextLine] {
        // 先按左边缘排序，再按“相邻两行的间距”切栏。不能拿栏起点比：同一栏里只要混进一个
        // 离群点（比如贴着页边的 1pt 隐藏版本号），整栏就会被错误地劈开。
        var placed: [(page: Int, column: Double, top: Double, line: TextLine)] = []
        for (page, pageLines) in Dictionary(grouping: lines, by: \.page) {
            let byX = pageLines.sorted { ($0.x, $0.top) < ($1.x, $1.top) }
            var column = byX.first?.x ?? 0
            var previousX = column
            for line in byX {
                if line.x - previousX > columnGap { column = line.x }
                previousX = line.x
                placed.append((page, column, line.top, line))
            }
        }
        return placed
            .sorted { lhs, rhs in
                if lhs.page != rhs.page { return lhs.page < rhs.page }
                if lhs.column != rhs.column { return lhs.column < rhs.column }
                return lhs.top < rhs.top
            }
            .map(\.line)
    }
}
