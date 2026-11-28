import Foundation

/// A positioned text line on a PDF page. Coordinates (`x`, `top`) are in points relative to the top-left corner.
/// `width` combined with non-whitespace character count yields a much more stable font-size proxy than OCR bounding box height.
public struct TextLine: Codable, Hashable, Sendable {
    public var text: String
    /// 1-based physical page number.
    public var page: Int
    public var x: Double
    public var top: Double
    public var size: Double?
    public var pageHeight: Double?
    public var width: Double?

    public init(
        text: String,
        page: Int,
        x: Double,
        top: Double,
        size: Double? = nil,
        pageHeight: Double? = nil,
        width: Double? = nil
    ) {
        self.text = text
        self.page = page
        self.x = x
        self.top = top
        self.size = size
        self.pageHeight = pageHeight
        self.width = width
    }

    /// Estimated typographic scale: prefers average advance width (`width / charCount`), falling back to line height.
    var scale: Double? {
        let characters = Double(text.filter { !$0.isWhitespace }.count)
        if let width, characters >= 3 { return width / characters }
        return size
    }
}

/// One parsed entry from a table-of-contents page.
public struct ContentsEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    /// Raw section heading preceding this entry, if detected.
    public var sectionTitle: String?
    /// 1-based target physical page number.
    public var page: Int
    /// Entry descriptor text (leading page number stripped).
    public var descriptor: String
    /// 1-based physical page number of the contents page where this entry appeared.
    public var sourcePage: Int

    public init(id: Int, sectionTitle: String?, page: Int, descriptor: String, sourcePage: Int) {
        self.id = id
        self.sectionTitle = sectionTitle
        self.page = page
        self.descriptor = descriptor
        self.sourcePage = sourcePage
    }
}

/// Parses positioned text lines from contents pages into structured entries without publication-specific layout assumptions.
///
/// Relies on three general conventions:
/// 1. Entries begin with a valid page number in `1...pageCount` (`19 The two Cambridges`).
/// 2. Multi-column layouts read left column top-to-bottom before right column.
/// 3. Section headings precede their entries and are recognized via known audio sections or short-heading heuristics.
public struct ContentsParser: Sendable {
    public var pageCount: Int
    public var knownSections: Set<String>
    /// Minimum horizontal gap (in points) separating distinct columns.
    public var columnGap: Double

    public init(pageCount: Int, knownSections: Set<String> = [], columnGap: Double = 40) {
        self.pageCount = pageCount
        self.knownSections = knownSections
        self.columnGap = columnGap
    }

    public func parse(_ lines: [TextLine]) -> [ContentsEntry] {
        guard pageCount > 0, !lines.isEmpty,
              let entryRegex = try? NSRegularExpression(pattern: #"^(\d{1,4})\s+(\S.*)$"#)
        else { return [] }

        // Estimate body scale from candidate entry lines to filter out tiny subscription footers or hidden marks,
        // while keeping a forgiving lower bound (0.75x) for OCR width jitter.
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

        for line in readingOrder(lines) where sizeIsBody(line) || knownSection(line.text) == true {
            if let page = entryPage(line.text, regex: entryRegex), (1...pageCount).contains(page) {
                // Ignore running page headers/footers that start with the current page's own number.
                if let height = line.pageHeight, page == line.page,
                   line.top < 0.05 * height || line.top > 0.95 * height { continue }
                let descriptor = String(line.text.drop(while: { $0.isNumber }).trimmingCharacters(in: .whitespaces))
                let key = "\(page)|\(SectionNormalizer.normalize(descriptor))"
                if seen.insert(key).inserted {
                    entries.append(ContentsEntry(
                        id: entries.count,
                        sectionTitle: section,
                        page: page,
                        descriptor: descriptor,
                        sourcePage: line.page
                    ))
                }
            } else if isSectionHeader(line.text) {
                section = line.text
            }
        }
        return entries
    }

    // MARK: - Helpers

    private func entryPage(_ text: String, regex: NSRegularExpression) -> Int? {
        let nsText = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)),
              let page = Int(nsText.substring(with: match.range(at: 1))) else { return nil }
        return page
    }

    private func knownSection(_ text: String) -> Bool? {
        knownSections.isEmpty ? nil : knownSections.contains(SectionNormalizer.normalize(text))
    }

    private func isSectionHeader(_ text: String) -> Bool {
        guard let first = text.first, !first.isNumber, first != "-",
              text.contains(where: \.isLetter) else { return false }
        if let known = knownSection(text) { return known }
        return (1...5).contains(text.split(separator: " ").count)
    }

    /// Sorts lines into reading order: page -> column (clustered by adjacent X gaps) -> top-to-bottom.
    private func readingOrder(_ lines: [TextLine]) -> [TextLine] {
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
