import Foundation

public struct ExtractionSettings: Hashable, Sendable, Codable {
    /// 目录页标题的关键词（归一化后整行相等才算）
    public var keywords: [String] = ["Contents", "Table of Contents", "目录", "Inhaltsverzeichnis", "Sommaire", "Índice"]
    /// 有文字层时最多翻多少页找目录
    public var textScanLimit: Int = 12
    /// 没有文字层时最多 OCR 多少页找目录（每页约 2–4 秒）
    public var ocrScanLimit: Int = 8
    public var ocrMaxDimension: Double = 2600
    public var recognitionLanguages: [String] = ["en-US"]

    public init() {}
}

/// 目录页提取的结果。`lines` 是目录页的原始文本行，随读物一起落盘：
/// 音频导入后可以用“音频里出现过的板块名”重新解析一遍，不必再跑一次 OCR。
public struct ContentsExtraction: Codable, Hashable, Sendable {
    public var source: PageSource?
    public var contentsPages: [Int]
    public var entries: [ContentsEntry]
    public var lines: [TextLine]
    public var pageCount: Int

    public init(source: PageSource?, contentsPages: [Int], entries: [ContentsEntry], lines: [TextLine], pageCount: Int) {
        self.source = source
        self.contentsPages = contentsPages
        self.entries = entries
        self.lines = lines
        self.pageCount = pageCount
    }

    /// 没有找到可用的目录
    public static func none(pageCount: Int) -> ContentsExtraction {
        ContentsExtraction(source: nil, contentsPages: [], entries: [], lines: [], pageCount: pageCount)
    }

    /// 用新的板块词典重新解析目录页文字（大纲来源的条目不需要也不能重解析）
    public func reparsed(knownSections: Set<String>) -> ContentsExtraction {
        guard source == .contents || source == .contentsOCR, !lines.isEmpty else { return self }
        var copy = self
        copy.entries = ContentsParser(pageCount: pageCount, knownSections: knownSections).parse(lines)
        return copy
    }
}

/// 篇目来源的分级（见 docs/DECISIONS.md ADR-008）：
/// PDF 大纲 → 目录页文字层 → 目录页 OCR → 没有目录（用户用 ⌘P 手工指定）。
public enum ContentsExtractor {
    public static func extract(
        url: URL,
        probe: PDFProbe,
        settings: ExtractionSettings = ExtractionSettings(),
        knownSections: Set<String> = [],
        progress: @escaping @Sendable (String) -> Void = { _ in },
        // OCR 开始前逐页询问；返回 true 就放弃识别（用户选了“跳过”），导入本身继续
        shouldSkipRecognition: @Sendable () -> Bool = { false }
    ) async throws -> ContentsExtraction {
        // 1. PDF 自带书签：最可靠，直接用
        if !probe.outline.isEmpty {
            let hasChildren = probe.outline.contains { $0.parentTitle != nil }
            let items = hasChildren ? probe.outline.filter { $0.parentTitle != nil } : probe.outline
            let entries = items.enumerated().map { index, item in
                ContentsEntry(id: index, sectionTitle: item.parentTitle, page: item.page,
                              descriptor: item.title, sourcePage: item.page)
            }
            return ContentsExtraction(source: .outline, contentsPages: [], entries: entries,
                                      lines: [], pageCount: probe.pageCount)
        }
        guard probe.pageCount > 0 else { return .none(pageCount: 0) }

        var pages: [Int] = []
        var lines: [TextLine] = []
        var source: PageSource = .contents

        // 2. 文字层：找标题为关键词的页
        if probe.hasTextLayer {
            pages = try await PDFInspector.findContentsPages(
                url: url, keywords: settings.keywords, scanLimit: settings.textScanLimit)
            if !pages.isEmpty {
                lines = try await PDFInspector.textLines(url: url, pages: pages)
            }
        }

        // 3. 兜底：OCR。封面几乎不会是目录，所以排在最后再试
        if pages.isEmpty {
            source = .contentsOCR
            let count = probe.pageCount
            var order = Array(1..<min(count, settings.ocrScanLimit))
            if !order.contains(0) { order.append(0) }
            let keys = Set(settings.keywords.map(SectionNormalizer.normalize))

            for index in order {
                try Task.checkCancellation()
                if shouldSkipRecognition() { return .none(pageCount: probe.pageCount) }
                progress("正在识别第 \(index + 1) 页，寻找目录…")
                let pageLines = try await VisionTextRecognizer.recognizePage(
                    pdfURL: url, pageIndex: index, maxDimension: settings.ocrMaxDimension,
                    languages: settings.recognitionLanguages)
                guard pageLines.contains(where: { keys.contains(SectionNormalizer.normalize($0.text)) }) else { continue }
                pages = [index]
                lines = pageLines
                // 紧接着的下一页标题相同 = 目录续页
                for next in (index + 1)..<min(index + 3, count) {
                    if shouldSkipRecognition() { break }
                    progress("正在识别第 \(next + 1) 页，寻找目录…")
                    let more = try await VisionTextRecognizer.recognizePage(
                        pdfURL: url, pageIndex: next, maxDimension: settings.ocrMaxDimension,
                        languages: settings.recognitionLanguages)
                    guard more.contains(where: { keys.contains(SectionNormalizer.normalize($0.text)) }) else { break }
                    pages.append(next)
                    lines.append(contentsOf: more)
                }
                break
            }
        }

        guard !pages.isEmpty else { return .none(pageCount: probe.pageCount) }
        let entries = ContentsParser(pageCount: probe.pageCount, knownSections: knownSections).parse(lines)
        return ContentsExtraction(source: source, contentsPages: pages.map { $0 + 1 }, entries: entries,
                                  lines: lines, pageCount: probe.pageCount)
    }
}
