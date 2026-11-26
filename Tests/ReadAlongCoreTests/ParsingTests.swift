import Testing
import Foundation
@testable import ReadAlongCore

// MARK: - 音频文件名

private func parse(_ name: String) throws -> ParsedFilename? {
    try AudioFilenameParser.parse(name)
}

@Test("编号 + 板块 + 标题 + 十六进制后缀")
func filenameFull() throws {
    let parsed = try #require(try parse("002 The world this week - Politics this week-8b8c1f2a4d9e4b6c8a0f1e2d3c4b5a69.mp3"))
    #expect(parsed.track == 2)
    #expect(parsed.section == "The world this week")
    #expect(parsed.title == "Politics this week")
}

@Test("没有板块和标题，只有编号")
func filenameNumberOnly() throws {
    let parsed = try #require(try parse("068.mp3"))
    #expect(parsed == ParsedFilename(track: 68))
}

@Test("编号 - 标题（没有板块）")
func filenameTrackTitle() throws {
    let parsed = try #require(try parse("010 - Turkey and Israel.mp3"))
    #expect(parsed.track == 10)
    #expect(parsed.section == nil)
    #expect(parsed.title == "Turkey and Israel")
}

@Test("缩写形态的下划线是撇号（Paraguay_s），其余下划线是空格")
func filenameApostrophes() throws {
    let parsed = try #require(try parse("022 The Americas - Paraguay_s crisis-477967a15a28948ce262e61842d99a52.mp3"))
    #expect(parsed.title == "Paraguay's crisis")
    #expect(parsed.section == "The Americas")
    let spaced = try #require(try parse("010 Letters - Letters_to_the_editor-2070dbb4d511900edf74f135d809eec6.mp3"))
    #expect(spaced.title == "Letters to the editor")
    let contraction = try #require(try parse("040 Leaders - What_don_t_we_know-00000000000000000000000000000000.mp3"))
    #expect(contraction.title == "What don't we know")
}

@Test("下划线代替空格")
func filenameUnderscores() throws {
    let parsed = try #require(try parse("031 Britain - Borderline_incompetence-0123456789abcdef0123456789.mp3"))
    #expect(parsed.track == 31)
    #expect(parsed.section == "Britain")
    #expect(parsed.title == "Borderline incompetence")
}

@Test("没有任何结构")
func filenamePlain() throws {
    #expect(try parse("some recording.mp3") == nil)
}

@Test("用户规则不合法时抛错")
func filenameInvalidRule() {
    #expect(throws: ReadAlongError.invalidPattern("(")) {
        _ = try AudioFilenameParser.parse("x.mp3", rule: FilenameRule(pattern: "(", trackGroup: 1, sectionGroup: nil, titleGroup: nil))
    }
}

// MARK: - 板块名归一化

@Test("板块名归一化：大小写、&、标点、变音符")
func sectionNormalize() {
    #expect(SectionNormalizer.normalize("Science & Technology") == "science and technology")
    #expect(SectionNormalizer.normalize("Finance  &  Economics") == "finance and economics")
    #expect(SectionNormalizer.normalize("Économie") == "economie")
    #expect(SectionNormalizer.normalize(" 目录 ") == "目录")
}

@Test("别名把两侧不同的写法并到一起")
func sectionAlias() {
    let normalizer = SectionNormalizer(aliases: ["Business & Finance": "Business"])
    #expect(normalizer.key(for: "business & finance") == "business")
    #expect(normalizer.key(for: "BUSINESS") == "business")
    #expect(normalizer.key(for: "  ") == nil)
}

// MARK: - 相似度

@Test("相似度：完全相同、实词重合、无关、拼写变形")
func similarity() {
    #expect(TextSimilarity.score("Politics this week", "politics this week") == 1)
    #expect(TextSimilarity.score("The Herculaneum scrolls", "Herculaneum scrolls") == 1)
    #expect(TextSimilarity.score("Red states", "Defiance in Florida") < 0.1)
    // 共用一个泛词（week）会拿到中等分，但到不了“按名称配对”的门槛
    #expect(TextSimilarity.score("Politics this week", "Business this week") < 0.6)
    #expect(TextSimilarity.score("Political news", "politics") > 0.5)
    #expect(TextSimilarity.score("", "anything") == 0)
}

// MARK: - 目录页解析

private func line(_ text: String, page: Int, _ x: Double, _ top: Double, size: Double = 9) -> TextLine {
    TextLine(text: text, page: page, x: x, top: top, size: size, pageHeight: 757)
}

/// 仿照真实目录页的版式：两栏、条目以页码开头、板块名单独一行、页眉页脚字号更小
private var contentsPageLines: [TextLine] {
    [
        line("3 The Economist July 4th 2026", page: 3, 31, 8, size: 7),
        line("Contents", page: 3, 31, 44, size: 18),
        line("The world this week", page: 3, 178, 60),
        line("5 A summary of political", page: 3, 170, 74),
        line("and business news", page: 3, 178, 88),
        line("Leaders", page: 3, 178, 102),
        line("7 America at 250", page: 3, 170, 116),
        line("8 The government and AI", page: 3, 170, 130),
        line("Essay", page: 3, 178, 144),
        line("13 American foreign policy", page: 3, 170, 158),
        line("Britain", page: 3, 307, 60),
        line("19 The two Cambridges", page: 3, 295, 74),
        line("24 Bagehot Rise of the", page: 3, 295, 88),
        line("chippy southerner", page: 3, 307, 102),
        line("Europe", page: 3, 307, 116),
        line("25 Meeting Jordan Bardella", page: 3, 295, 130),
        line("Contents continues overleaf", page: 3, 417, 700),
        line("⏩", page: 3, 417, 712),
        line("C002", page: 3, 31, 740, size: 1),
        // 真实样本里的坑：隐藏版本号贴在页边（x=0），而同一栏的板块名比条目缩进 13pt
        line("C002", page: 4, 0, 755, size: 1),
        line("4 The Economist July 4th 2026", page: 4, 39, 8, size: 7),
        line("Contents", page: 4, 39, 44, size: 18),
        line("Asia", page: 4, 47, 60),
        line("53 Subsea data cables", page: 4, 39, 74),
        line("China", page: 4, 47, 88),
        line("57 China’s green-tech firms", page: 4, 39, 102),
        line("Finance & economics", page: 4, 307, 60),
        line("71 The summer BBQ index", page: 4, 295, 74),
        line("Culture", page: 4, 307, 88),
        line("83 Route 66", page: 4, 295, 102),
        line("17 Published since September 1843", page: 4, 31, 660, size: 6),
    ]
}

private let expectedEntries: [(String?, Int, String)] = [
    ("The world this week", 5, "A summary of political"),
    ("Leaders", 7, "America at 250"),
    ("Leaders", 8, "The government and AI"),
    ("Essay", 13, "American foreign policy"),
    ("Britain", 19, "The two Cambridges"),
    ("Britain", 24, "Bagehot Rise of the"),
    ("Europe", 25, "Meeting Jordan Bardella"),
    ("Asia", 53, "Subsea data cables"),
    ("China", 57, "China’s green-tech firms"),
    ("Finance & economics", 71, "The summer BBQ index"),
    ("Culture", 83, "Route 66"),
]

private func checkEntries(_ entries: [ContentsEntry], sourceLocation: SourceLocation = #_sourceLocation) throws {
    let actual = entries.map { ($0.sectionTitle, $0.page, $0.descriptor) }
    let matches = actual.count == expectedEntries.count
        && zip(actual, expectedEntries).allSatisfy { $0 == $1 }
    try #require(matches, "实际结果：\(actual)", sourceLocation: sourceLocation)
}

@Test("按音频板块名认板块：两栏顺序、跨页、过滤页眉页脚")
func contentsWithKnownSections() throws {
    let known: Set<String> = ["the world this week", "leaders", "essay", "britain", "europe", "asia", "china",
                              "finance and economics", "culture"]
    let entries = ContentsParser(pageCount: 92, knownSections: known).parse(contentsPageLines.shuffled())
    try checkEntries(entries)
}

@Test("没有音频时用启发式认板块，结果相同")
func contentsHeuristic() throws {
    // 启发式会把“Contents continues overleaf”当成板块名，但它后面没有条目，不影响结果
    let entries = ContentsParser(pageCount: 92).parse(contentsPageLines.shuffled())
    try checkEntries(entries)
}

@Test("没有字号信息时，页边带里以本页页码开头的行不算条目")
func contentsHeaderWithoutSizes() throws {
    // 只抹掉页边带里以数字开头的行（页眉）的字号，验证不靠字号也能排除“以本页页码开头的”页眉
    let lines = contentsPageLines.map { line -> TextLine in
        let inMargin = (line.pageHeight ?? 0) > 0 && (line.top < 0.05 * line.pageHeight! || line.top > 0.95 * line.pageHeight!)
        guard inMargin, line.text.first?.isNumber == true else { return line }
        return TextLine(text: line.text, page: line.page, x: line.x, top: line.top, pageHeight: line.pageHeight)
    }
    let entries = ContentsParser(pageCount: 92).parse(lines)
    try checkEntries(entries)
}

@Test("页码超出总页数的不是条目")
func contentsOutOfRange() {
    let entries = ContentsParser(pageCount: 20).parse(contentsPageLines)
    #expect(!entries.contains { $0.page > 20 })
    #expect(entries.map(\.page) == [5, 7, 8, 13, 19])
}

@Test("单栏、无板块的目录也能出条目")
func contentsSingleColumn() {
    let lines = [
        line("Contents", page: 2, 40, 40, size: 20),
        line("1 Introduction", page: 2, 40, 100),
        line("12 Methods", page: 2, 40, 120),
    ]
    let entries = ContentsParser(pageCount: 40).parse(lines)
    #expect(entries.map(\.descriptor) == ["Introduction", "Methods"])
    #expect(entries.allSatisfy { $0.sectionTitle == nil })
}

@Test("OCR：行高噪声很大时，用平均字宽认字号，板块名和条目都不能被扔掉")
func contentsOCRNoisyHeights() throws {
    // 取自纯图片刊物的真实识别结果。同一行里有没有上下伸部字母，会让 Vision 的行高在 5–11 之间乱跳，
    // 按行高过滤会把板块名（Letters 5.6）和条目一起当成小字扔掉；平均字宽则稳定在 3.2–4.6。
    let known: Set<String> = ["the world this week", "leaders", "letters", "by invitation", "briefing"]
    var lines: [TextLine] = [
        line("The Economist November 14th 2026", top: 20, advance: 3.49, height: 6.7),
        line("Contents", top: 39, advance: 7.34, height: 13.6),
        line("The world this week", top: 79, advance: 3.95, height: 6.7),
        line("7 A summary of political", top: 89, advance: 4.09, height: 9.4),
        line("and business news", top: 97, advance: 3.97, height: 7.4),
        line("Leaders", top: 119, advance: 3.73, height: 6.1),
        line("9 AI and markets", top: 130, advance: 4.51, height: 7.5),
        line("10 South Africa", top: 148, advance: 4.15, height: 6.5),
        line("Letters", top: 244, advance: 3.32, height: 5.6),
        line("14 On banning certain types", top: 254, advance: 4.08, height: 7.6),
        line("Briefing", top: 350, advance: 3.25, height: 8.4),
        line("19 Anticipating roaring", top: 360, advance: 3.85, height: 8.5),
        // 页脚订阅小字：字号只有正文的一半，必须被拦住
        line("12 Subscribe: 12 issues for $12", top: 580, advance: 2.43, height: 5.6),
    ]
    // 打乱输入顺序，验证阅读顺序只由位置决定
    lines.shuffle()
    let entries = ContentsParser(pageCount: 88, knownSections: known).parse(lines)
    let got = entries.map { "\($0.sectionTitle ?? "-")|\($0.page) \($0.descriptor)" }
    #expect(got == ["The world this week|7 A summary of political", "Leaders|9 AI and markets",
                    "Leaders|10 South Africa", "Letters|14 On banning certain types",
                    "Briefing|19 Anticipating roaring"])
}

@Test("行高对但字宽没有时，退回用行高判断")
func contentsScaleFallsBackToHeight() {
    var lines: [TextLine] = [
        TextLine(text: "Leaders", page: 3, x: 49, top: 100, size: 9, pageHeight: 800),
        TextLine(text: "7 America at 250", page: 3, x: 35, top: 120, size: 9, pageHeight: 800),
        TextLine(text: "3 Subscribe today and save", page: 3, x: 35, top: 600, size: 6, pageHeight: 800),
    ]
    lines.shuffle()
    let entries = ContentsParser(pageCount: 92).parse(lines)
    #expect(entries.map(\.page) == [7])
}

private func line(_ text: String, top: Double, advance: Double, height: Double) -> TextLine {
    let characters = Double(text.filter { !$0.isWhitespace }.count)
    return TextLine(text: text, page: 5, x: 140, top: top, size: height, pageHeight: 640, width: advance * characters)
}
