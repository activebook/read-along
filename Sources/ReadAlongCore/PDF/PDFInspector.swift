import Foundation
import PDFKit
import CoreGraphics

public struct OutlineItem: Hashable, Sendable, Codable {
    public var title: String
    /// 物理页码，从 1 开始
    public var page: Int
    public var level: Int
    public var parentTitle: String?

    public init(title: String, page: Int, level: Int, parentTitle: String?) {
        self.title = title
        self.page = page
        self.level = level
        self.parentTitle = parentTitle
    }
}

public struct PDFProbe: Hashable, Sendable {
    public var pageCount: Int
    public var hasTextLayer: Bool
    public var outline: [OutlineItem]

    public init(pageCount: Int, hasTextLayer: Bool, outline: [OutlineItem]) {
        self.pageCount = pageCount
        self.hasTextLayer = hasTextLayer
        self.outline = outline
    }
}

/// 对 PDF 的只读访问。PDFKit 的对象不是线程安全的，所以每次操作都在独立的后台任务里打开、用完即弃，
/// 调用方只拿到纯值。
public enum PDFInspector {
    public static func probe(url: URL) async throws -> PDFProbe {
        try await Task.detached(priority: .userInitiated) {
            let document = try open(url)
            let count = document.pageCount
            var hasText = false
            for index in 0..<min(count, 10) {
                let text = document.page(at: index)?.string ?? ""
                if text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 20 {
                    hasText = true
                    break
                }
            }
            return PDFProbe(pageCount: count, hasTextLayer: hasText, outline: flattenOutline(document))
        }.value
    }

    /// 在前若干页里找标题为关键词的页；紧接着的下一页如果标题相同（“目录续”）也一并返回。
    public static func findContentsPages(url: URL, keywords: [String], scanLimit: Int) async throws -> [Int] {
        try await Task.detached(priority: .userInitiated) {
            let document = try open(url)
            let keys = Set(keywords.map(SectionNormalizer.normalize))
            func matches(_ index: Int) -> Bool {
                guard let text = document.page(at: index)?.string else { return false }
                return text.split(separator: "\n").contains { keys.contains(SectionNormalizer.normalize(String($0))) }
            }
            let limit = min(document.pageCount, scanLimit)
            guard let start = (0..<limit).first(where: matches) else { return [] }
            var pages = [start]
            for index in (start + 1)..<min(start + 4, document.pageCount) where matches(index) {
                pages.append(index)
            }
            return pages
        }.value
    }

    /// 取若干页的文字行（含位置与字号）
    public static func textLines(url: URL, pages: [Int]) async throws -> [TextLine] {
        try await Task.detached(priority: .userInitiated) {
            let document = try open(url)
            var result: [TextLine] = []
            for index in pages where index >= 0 && index < document.pageCount {
                guard let page = document.page(at: index) else { continue }
                result.append(contentsOf: textLines(of: page, index: index))
            }
            return result
        }.value
    }

    // MARK: - 内部

    static func open(_ url: URL) throws -> PDFDocument {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ReadAlongError.fileNotFound(url.path)
        }
        guard let document = PDFDocument(url: url), document.pageCount > 0 else {
            throw ReadAlongError.pdfUnreadable(url.path)
        }
        return document
    }

    private static func textLines(of page: PDFPage, index: Int) -> [TextLine] {
        guard let attributed = page.attributedString else { return [] }
        let box = page.bounds(for: .cropBox)
        let nsText = attributed.string as NSString
        let fontKey = NSAttributedString.Key(kCTFontAttributeName as String)
        var result: [TextLine] = []

        nsText.enumerateSubstrings(in: NSRange(location: 0, length: nsText.length), options: [.byLines]) { substring, range, _, _ in
            guard let substring else { return }
            let text = substring.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, let selection = page.selection(for: range) else { return }
            let bounds = selection.bounds(for: page)
            guard bounds.width > 0, bounds.height > 0 else { return }
            var attributeRange = NSRange(location: 0, length: 0)
            let size = (attributed.attributes(at: range.location, effectiveRange: &attributeRange)[fontKey] as? NSFont).map { Double($0.pointSize) }
            result.append(TextLine(
                text: text, page: index + 1,
                x: bounds.minX - box.minX,
                top: box.maxY - bounds.maxY,
                size: size, pageHeight: box.height, width: bounds.width))
        }
        return result
    }

    private static func flattenOutline(_ document: PDFDocument) -> [OutlineItem] {
        guard let root = document.outlineRoot, root.numberOfChildren > 0 else { return [] }
        var items: [OutlineItem] = []

        func walkIndexed(_ node: PDFOutline, level: Int, parent: String?) {
            for index in 0..<node.numberOfChildren {
                guard let current = node.child(at: index) else { continue }
                let title = current.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let page: PDFPage? = (current.action as? PDFActionGoTo)?.destination.page
                let pageIndex = page.map { document.index(for: $0) } ?? -1
                if !title.isEmpty, pageIndex >= 0 {
                    items.append(OutlineItem(title: title, page: pageIndex + 1, level: level, parentTitle: parent))
                }
                walkIndexed(current, level: level + 1, parent: title.isEmpty ? parent : title)
            }
        }

        walkIndexed(root, level: 1, parent: nil)
        return items
    }
}
