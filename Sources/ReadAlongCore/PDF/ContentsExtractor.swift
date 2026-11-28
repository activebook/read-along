import Foundation

public struct ExtractionSettings: Hashable, Sendable, Codable {
    /// Headings that identify a contents page (matched after normalization).
    public var keywords: [String] = Settings.defaultContentsKeywords
    /// Maximum number of leading pages to scan when a text layer is present.
    public var textScanLimit: Int = 12
    /// Maximum number of leading pages to OCR when searching for contents pages.
    public var ocrScanLimit: Int = 8
    public var ocrMaxDimension: Double = 2600
    public var recognitionLanguages: [String] = ["en-US"]

    public init() {}
}

/// Extracted contents metadata and raw text lines.
/// Retaining raw `lines` on disk lets later audio imports re-parse using discovered section names without re-running OCR.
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

    /// Empty extraction result when no contents source was found or recognition was skipped.
    public static func none(pageCount: Int) -> ContentsExtraction {
        ContentsExtraction(source: nil, contentsPages: [], entries: [], lines: [], pageCount: pageCount)
    }

    /// Re-parses stored text lines with an updated known-section vocabulary (no-op for outline sources).
    public func reparsed(knownSections: Set<String>) -> ContentsExtraction {
        guard source == .contents || source == .contentsOCR, !lines.isEmpty else { return self }
        var copy = self
        copy.entries = ContentsParser(pageCount: pageCount, knownSections: knownSections).parse(lines)
        return copy
    }
}

/// Hierarchical contents extraction:
/// 1. PDF outline -> 2. Contents page text layer -> 3. Contents page Vision OCR -> 4. Manual entry.
public enum ContentsExtractor {
    public static func extract(
        url: URL,
        probe: PDFProbe,
        settings: ExtractionSettings = ExtractionSettings(),
        knownSections: Set<String> = [],
        progress: @escaping @Sendable (String) -> Void = { _ in },
        shouldSkipRecognition: @Sendable () -> Bool = { false }
    ) async throws -> ContentsExtraction {
        // 1. Embedded PDF bookmarks take highest priority.
        if !probe.outline.isEmpty {
            let hasChildren = probe.outline.contains { $0.parentTitle != nil }
            let items = hasChildren ? probe.outline.filter { $0.parentTitle != nil } : probe.outline
            let entries = items.enumerated().map { index, item in
                ContentsEntry(
                    id: index,
                    sectionTitle: item.parentTitle,
                    page: item.page,
                    descriptor: item.title,
                    sourcePage: item.page
                )
            }
            return ContentsExtraction(
                source: .outline,
                contentsPages: [],
                entries: entries,
                lines: [],
                pageCount: probe.pageCount
            )
        }
        guard probe.pageCount > 0 else { return .none(pageCount: 0) }

        var pages: [Int] = []
        var lines: [TextLine] = []
        var source: PageSource = .contents

        // 2. Text layer scan.
        if probe.hasTextLayer {
            pages = try await PDFInspector.findContentsPages(
                url: url, keywords: settings.keywords, scanLimit: settings.textScanLimit)
            if !pages.isEmpty {
                lines = try await PDFInspector.textLines(url: url, pages: pages)
            }
        }

        // 3. OCR fallback (check page 0 last since cover pages rarely contain the TOC).
        if pages.isEmpty {
            source = .contentsOCR
            let count = probe.pageCount
            var order = Array(1..<min(count, settings.ocrScanLimit))
            if !order.contains(0) { order.append(0) }
            let keys = Set(settings.keywords.map(SectionNormalizer.normalize))

            for index in order {
                try Task.checkCancellation()
                if shouldSkipRecognition() { return .none(pageCount: probe.pageCount) }
                progress("Recognizing page \(index + 1) to locate contents…")
                let pageLines = try await VisionTextRecognizer.recognizePage(
                    pdfURL: url,
                    pageIndex: index,
                    maxDimension: settings.ocrMaxDimension,
                    languages: settings.recognitionLanguages
                )
                guard pageLines.contains(where: { keys.contains(SectionNormalizer.normalize($0.text)) }) else { continue }
                pages = [index]
                lines = pageLines
                // Immediately inspect up to 2 following pages for continuation contents pages.
                for next in (index + 1)..<min(index + 3, count) {
                    if shouldSkipRecognition() { break }
                    progress("Recognizing page \(next + 1) to check continuation…")
                    let more = try await VisionTextRecognizer.recognizePage(
                        pdfURL: url,
                        pageIndex: next,
                        maxDimension: settings.ocrMaxDimension,
                        languages: settings.recognitionLanguages
                    )
                    guard more.contains(where: { keys.contains(SectionNormalizer.normalize($0.text)) }) else { break }
                    pages.append(next)
                    lines.append(contentsOf: more)
                }
                break
            }
        }

        guard !pages.isEmpty else { return .none(pageCount: probe.pageCount) }
        let entries = ContentsParser(pageCount: probe.pageCount, knownSections: knownSections).parse(lines)
        return ContentsExtraction(
            source: source,
            contentsPages: pages.map { $0 + 1 },
            entries: entries,
            lines: lines,
            pageCount: probe.pageCount
        )
    }

    /// Extracts contents directly from user-specified 1-based physical page numbers (SRC-03 fallback).
    public static func extractFromPages(
        url: URL,
        probe: PDFProbe,
        pages oneBasedPages: [Int],
        settings: ExtractionSettings = ExtractionSettings(),
        knownSections: Set<String> = [],
        progress: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ContentsExtraction {
        let indices = Array(Set(oneBasedPages.map { $0 - 1 }.filter { (0..<probe.pageCount).contains($0) })).sorted()
        guard !indices.isEmpty else { return .none(pageCount: probe.pageCount) }

        var lines: [TextLine] = []
        var source: PageSource = .contents

        if probe.hasTextLayer {
            lines = try await PDFInspector.textLines(url: url, pages: indices)
        }

        if lines.isEmpty {
            source = .contentsOCR
            for index in indices {
                try Task.checkCancellation()
                progress("Recognizing page \(index + 1)…")
                let pageLines = try await VisionTextRecognizer.recognizePage(
                    pdfURL: url,
                    pageIndex: index,
                    maxDimension: settings.ocrMaxDimension,
                    languages: settings.recognitionLanguages
                )
                lines.append(contentsOf: pageLines)
            }
        }

        guard !lines.isEmpty else { return .none(pageCount: probe.pageCount) }
        let entries = ContentsParser(pageCount: probe.pageCount, knownSections: knownSections).parse(lines)
        return ContentsExtraction(
            source: source,
            contentsPages: indices.map { $0 + 1 },
            entries: entries,
            lines: lines,
            pageCount: probe.pageCount
        )
    }
}
