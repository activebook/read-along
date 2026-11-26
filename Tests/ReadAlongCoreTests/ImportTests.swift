import Testing
import Foundation
import CoreGraphics
import CoreText
import os
@testable import ReadAlongCore

/// 导入流程，用现场生成的 PDF 和 WAV，不依赖任何外部样本。
///
/// 覆盖的是流程本身的承诺：先分析后落盘（取消不留半成品）、同一份 PDF 重复导入回到同一个读物、
/// 目录页文字只读一次、用户跳过的识别不被当成结论缓存、音频按内容去重。
@Suite("导入流程")
struct ImportTests {
    private var scratch: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("readalong-import-\(UUID().uuidString)", isDirectory: true)
    }

    private func makePaths(_ root: URL) -> AppPaths {
        AppPaths(libraryDirectory: root.appendingPathComponent("Library", isDirectory: true),
                 applicationSupportDirectory: root.appendingPathComponent("State", isDirectory: true))
    }

    /// 库里已经落盘的读物目录名；库目录还不存在就是空
    private func issueDirectories(_ paths: AppPaths) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: paths.libraryDirectory.path)) ?? []
    }

    private func writeContentsPDF(in root: URL) throws -> URL {
        let url = root.appendingPathComponent("Sample_2026-01-03.pdf")
        try writePDF(at: url, pages: ImportFixtures.contentsPDF)
        return url
    }

    private func writeImageOnlyPDF(in root: URL) throws -> URL {
        let url = root.appendingPathComponent("Scanned.pdf")
        try writePDF(at: url, pages: ImportFixtures.imageOnlyPDF)
        return url
    }

    // MARK: - PDF

    @Test("导入 PDF：读到目录页，PDF 复制进库，位置记成相对路径")
    func importPDFWithContents() async throws {
        let root = scratch
        let pdf = try writeContentsPDF(in: root)
        let paths = makePaths(root)

        let result = try await IssueImporter(paths: paths).importPDF(url: pdf, copy: true)

        let sha = try Hashing.sha256(of: pdf)
        #expect(result.manifest.id == "issue-" + sha.prefix(12))
        #expect(result.manifest.pdf.pageCount == ImportFixtures.contentsPDF.count)
        #expect(result.manifest.pdf.hasTextLayer)
        #expect(result.extraction.source == .contents)
        #expect(result.extraction.contentsPages == [1])
        #expect(result.extraction.entries.map(\.descriptor) == ImportFixtures.entryDescriptors)
        #expect(result.manifest.contentsPages == [1])
        // 还没导入音频，篇目先按目录建出来
        #expect(result.manifest.articles.count == ImportFixtures.entryDescriptors.count)

        // 复制进库：位置是相对读物目录的路径，文件真的在那儿
        #expect(result.manifest.pdf.location.isReferenced == false)
        #expect(result.manifest.pdf.location.file == pdf.lastPathComponent)
        #expect(FileManager.default.fileExists(atPath: LibraryStore(paths: paths).pdfURL(result.manifest).path))
        // 目录页文字留了一份，下次不用再读
        #expect(LibraryStore(paths: paths).loadContents(id: result.manifest.id) == result.extraction)
        // 用户选中的原文件还在（只读）
        #expect(FileManager.default.fileExists(atPath: pdf.path))
    }

    @Test("引用模式：不复制，记下原位置", arguments: [true, false])
    func importPDFReferenceMode(copy: Bool) async throws {
        let root = scratch
        let pdf = try writeContentsPDF(in: root)
        let result = try await IssueImporter(paths: makePaths(root)).importPDF(url: pdf, copy: copy)
        #expect(result.manifest.pdf.location.isReferenced == !copy)
        #expect(result.manifest.pdf.location.file == (copy ? pdf.lastPathComponent : pdf.path))
    }

    @Test("取消导入不留半成品：任何一步取消，库里什么都没有",
          arguments: ["读取 PDF", "分析 PDF", "提取篇目"])
    func cancelledImportLeavesNothing(stageToCancel: String) async throws {
        let root = scratch
        // 纯图片 PDF：三步都会走到（没有文字层时“提取篇目”要靠识别）
        let pdf = try writeImageOnlyPDF(in: root)
        let paths = makePaths(root)

        await #expect(throws: CancellationError.self) {
            try await IssueImporter(paths: paths).importPDF(url: pdf, copy: true, progress: { progress in
                if progress.stage == stageToCancel { withUnsafeCurrentTask { $0?.cancel() } }
            })
        }
        #expect(issueDirectories(paths).isEmpty)
    }

    @Test("同一份 PDF 重复导入：回到同一个读物，已有的篇目、音频和改过的标题都还在")
    func reimportKeepsExistingData() async throws {
        let root = scratch
        let pdf = try writeContentsPDF(in: root)
        let paths = makePaths(root)
        let library = LibraryStore(paths: paths)
        let importer = IssueImporter(paths: paths)

        let first = try await importer.importPDF(url: pdf, copy: true)
        let audio = try writeAudio(in: root, names: ImportFixtures.audioNames)
        let withAudio = try await importer.importAudio(files: audio, into: first.manifest, extraction: first.extraction, copy: true)

        // 用户改过标题、确认过一篇
        var edited = withAudio.manifest
        edited.title = "我改过的标题"
        let index = try #require(edited.articles.firstIndex { $0.audioStart != nil })
        edited.articles[index].confirmedBy = .user
        try library.saveManifest(edited)

        let second = try await importer.importPDF(url: pdf, copy: true)
        #expect(second.manifest.id == edited.id)
        #expect(second.manifest.title == "我改过的标题")
        #expect(second.manifest.articles == edited.articles)
        #expect(second.manifest.audio == edited.audio)

        // 明确传了新标题才覆盖
        let renamed = try await importer.importPDF(url: pdf, copy: true, title: "新的名字")
        #expect(renamed.manifest.title == "新的名字")
        #expect(renamed.manifest.articles == edited.articles)
    }

    @Test("目录页文字只读一次：第二次导入同一份 PDF 不再提取")
    func secondImportSkipsExtraction() async throws {
        let root = scratch
        let pdf = try writeContentsPDF(in: root)
        let importer = IssueImporter(paths: makePaths(root))

        let first = try await importer.importPDF(url: pdf, copy: false)
        let stages = StageLog()
        let second = try await importer.importPDF(url: pdf, copy: false, progress: { stages.record($0.stage) })

        #expect(second.extraction == first.extraction)
        #expect(stages.all.isEmpty == false)
        #expect(stages.all.contains("提取篇目") == false)
    }

    @Test("用户跳过的识别不被当成结论：下次导入同一份 PDF 还会再问")
    func skippedRecognitionIsNotCached() async throws {
        let root = scratch
        let pdf = try writeImageOnlyPDF(in: root)
        let paths = makePaths(root)

        // 第一次：问到要不要识别时用户选了跳过。PDF 照样入库，只是没有篇目
        let skipped = try await IssueImporter(paths: paths).importPDF(url: pdf, copy: false, skipRecognition: { true })
        #expect(skipped.extraction.source == nil)
        #expect(skipped.manifest.articles.isEmpty)
        #expect(LibraryStore(paths: paths).loadContents(id: skipped.manifest.id) == nil)

        // 第二次：还会再问一遍
        let asked = StageLog()
        let again = try await IssueImporter(paths: paths).importPDF(
            url: pdf, copy: false, skipRecognition: { asked.record("asked"); return true })
        #expect(asked.all.contains("asked"))
        #expect(again.manifest.id == skipped.manifest.id)
    }

    // MARK: - 音频

    @Test("导入音频：按文件列表导入、同一文件不重复、和目录篇目按标题配上")
    func importAudioFiles() async throws {
        let root = scratch
        let pdf = try writeContentsPDF(in: root)
        let paths = makePaths(root)
        let importer = IssueImporter(paths: paths)
        let first = try await importer.importPDF(url: pdf, copy: true)
        let files = try writeAudio(in: root, names: ImportFixtures.audioNames)

        let imported = try await importer.importAudio(files: files, into: first.manifest, extraction: first.extraction, copy: true)

        #expect(imported.manifest.audio.count == files.count)
        // 时长是读文件读出来的
        #expect(imported.manifest.audio.allSatisfy { ($0.durationSec ?? 0) > 0.5 })
        #expect(imported.manifest.audio.map(\.track) == [1, 2])
        // 复制进读物目录的 audio/ 下
        #expect(imported.manifest.audio.allSatisfy { !$0.location.isReferenced && $0.location.file.hasPrefix("audio/") })
        // 两条音频都按标题配给了目录里对应的篇目
        #expect(imported.pairing.pairs.count == files.count)
        for article in imported.manifest.articles {
            guard let anchor = article.audioStart else { continue }
            #expect(article.pairingMethod == .title)
            #expect(imported.manifest.track(id: anchor.audioId)?.title == article.title)
        }
        #expect(imported.manifest.articles.count == ImportFixtures.entryDescriptors.count)

        // 同一批文件再导一次：内容相同，不重复入库
        let again = try await importer.importAudio(files: files, into: imported.manifest, extraction: first.extraction, copy: true)
        #expect(again.manifest.audio == imported.manifest.audio)
        let stored = try FileManager.default.contentsOfDirectory(
            at: paths.issueDirectory(imported.manifest.id).appendingPathComponent(IssueImporter.audioDirectoryName),
            includingPropertiesForKeys: nil)
        #expect(stored.count == files.count)
    }

    @Test("先导音频后导 PDF 的另一半：没有传目录结果时，用库里留下的那份，不重新读 PDF")
    func audioImportUsesSavedContents() async throws {
        let root = scratch
        let pdf = try writeContentsPDF(in: root)
        let paths = makePaths(root)
        let importer = IssueImporter(paths: paths)
        let first = try await importer.importPDF(url: pdf, copy: true)
        try LibraryStore(paths: paths).saveManifest(first.manifest)
        let files = try writeAudio(in: root, names: ImportFixtures.audioNames)

        let imported = try await importer.importAudio(files: files, into: first.manifest, extraction: nil, copy: true)
        #expect(imported.extraction.entries.map(\.descriptor) == ImportFixtures.entryDescriptors)
        #expect(imported.pairing.pairs.count == files.count)
    }

    @Test("空文件夹里导入音频：报错，不改动读物")
    func emptyAudioDirectoryFails() async throws {
        let root = scratch
        let empty = root.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let manifest = Manifest(id: "issue-x", title: "x",
                                pdf: PDFReference(location: FileLocation(file: "x.pdf", isReferenced: true), sha256: nil,
                                                  pageCount: 10, hasTextLayer: true))
        await #expect(throws: ReadAlongError.self) {
            try await IssueImporter(paths: makePaths(root)).importAudio(
                directory: empty, into: manifest, extraction: nil, copy: true)
        }
        #expect(issueDirectories(makePaths(root)).isEmpty)
    }
}

// MARK: - 现场生成的素材

private enum ImportFixtures {
    /// 目录页上的三条
    static let entryDescriptors = ["How to fix the world economy", "Ukraine's long fight", "The coming jobs shock"]

    /// 第 1 页是目录页：标题、一个板块名加两条、另一个板块名加一条，最后混一行订阅小字；
    /// 其余页只有正文
    static var contentsPDF: [[String]] {
        [["Contents", "Leaders", "5 How to fix the world economy", "6 Ukraine's long fight",
          "Briefing", "9 The coming jobs shock", "Subscribe today and save on your annual subscription"]]
        + Array(repeating: ["The quick brown fox jumps over the lazy dog again and again."], count: 10)
    }

    /// 两页空白：没有文字层，只能靠识别
    static let imageOnlyPDF: [[String]] = [[], []]

    /// 和目录里第 1、3 条同名的两个音频
    static let audioNames = [
        "001 Leaders - How to fix the world economy-0123456789abcdef0123456789abcdef.wav",
        "002 Briefing - The coming jobs shock-1123456789abcdef0123456789abcdef.wav",
    ]
}

/// 记录导入过程中出现过的阶段名（进度回调在后台线程上调用）
private final class StageLog: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: Set<String>())
    func record(_ stage: String) { _ = lock.withLock { $0.insert(stage) } }
    var all: Set<String> { lock.withLock { $0 } }
}

private enum FixtureError: Error { case cannotWrite }

/// 用 CoreGraphics 生成一份带文字层的 PDF：每页若干行，同一字体、同一字号
private func writePDF(at url: URL, pages: [[String]]) throws {
    let box = CGRect(x: 0, y: 0, width: 600, height: 800)
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let consumer = CGDataConsumer(url: url as CFURL) else { throw FixtureError.cannotWrite }
    var mediaBox = box
    guard let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { throw FixtureError.cannotWrite }
    let font = CTFontCreateWithName("Helvetica" as CFString, 11, nil)
    let auxiliaryInfo: CFDictionary? = nil
    for lines in pages {
        context.beginPDFPage(auxiliaryInfo)
        for (row, line) in lines.enumerated() {
            let attributed = NSAttributedString(string: line, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
            context.textPosition = CGPoint(x: 40, y: 740 - Double(row) * 16)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
        }
        context.endPDFPage()
    }
    context.closePDF()
}

/// 生成 1 秒 8kHz 单声道 16 位 PCM 的 WAV
private func writeAudio(in root: URL, names: [String]) throws -> [URL] {
    let directory = root.appendingPathComponent("audio", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    // 时长各不相同：内容相同的文件会被当成同一个音频去重
    return try names.enumerated().map { index, name in
        let url = directory.appendingPathComponent(name)
        try Data.wav(seconds: index + 1).write(to: url)
        return url
    }
}

private extension Data {
    static func wav(seconds: Int) -> Data {
        let sampleRate: UInt32 = 8000
        let samples = sampleRate * UInt32(seconds)
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            Swift.withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        func append(_ text: String) { data.append(contentsOf: Array(text.utf8)) }
        append("RIFF"); append(UInt32(36 + samples * 2)); append("WAVE")
        append("fmt "); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(sampleRate); append(sampleRate * 2); append(UInt16(2)); append(UInt16(16))
        append("data"); append(UInt32(samples * 2))
        for index in 0..<samples { append(Int16(truncatingIfNeeded: index & 0xFF)) }
        return data
    }
}
