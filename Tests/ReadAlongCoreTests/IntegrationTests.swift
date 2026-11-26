import Testing
import Foundation
@testable import ReadAlongCore

/// 用真实读物跑完整导入链路。样本路径只从环境变量读取，不写进仓库：
///
///     READALONG_SAMPLE_PDF="/path/to/issue.pdf" \
///     READALONG_SAMPLE_AUDIO="/path/to/audio-dir" \
///     READALONG_SAMPLE_SCANNED_PDF="/path/to/image-only.pdf"   # 可选：纯图片 PDF，走 OCR
///     swift test --filter IntegrationTests
///
/// 样本文件全程只读，导入用“引用”模式，产物写到临时目录。
@Suite("真实样本集成")
struct IntegrationTests {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    private func temporaryPaths() -> AppPaths {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("readalong-it-\(UUID().uuidString)", isDirectory: true)
        return AppPaths(libraryDirectory: root.appendingPathComponent("Library", isDirectory: true),
                        applicationSupportDirectory: root.appendingPathComponent("State", isDirectory: true))
    }

    @Test("真实 PDF + 音频：目录提取、配对、落盘、重建",
          arguments: integrationSamples())
    func importIssue(sample: IntegrationSample) async throws {
        let paths = temporaryPaths()
        let importer = IssueImporter(paths: paths)
        let clock = ContinuousClock()

        let pdfStarted = clock.now
        let pdf = try await importer.importPDF(url: sample.pdfURL, copy: false)
        let pdfTime = pdfStarted.duration(to: clock.now)

        let audioStarted = clock.now
        let imported = try await importer.importAudio(
            directory: sample.audioURL, into: pdf.manifest, extraction: pdf.extraction, copy: false)
        let audioTime = audioStarted.duration(to: clock.now)

        let manifest = imported.manifest
        let byMethod = Dictionary(grouping: imported.pairing.pairs, by: \.method).mapValues(\.count)
        print("""

        ── 样本：\(sample.name) ──
        PDF：\(manifest.pdf.pageCount) 页，文字层=\(manifest.pdf.hasTextLayer)，篇目来源=\(imported.extraction.source.map(String.init(describing:)) ?? "无")，目录页=\(manifest.contentsPages)
        目录条目：\(imported.extraction.entries.count) 条，板块 \(Set(imported.extraction.entries.compactMap(\.sectionTitle)).count) 个
        音频：\(manifest.audio.count) 个，合计 \(Int(manifest.audio.compactMap(\.durationSec).reduce(0, +)) / 60) 分钟
        配对：\(imported.pairing.pairs.count) 对 \(byMethod)，未配目录 \(imported.pairing.unmatchedEntryIndices.count) 条，未分配音频 \(imported.pairing.unassignedAudioIDs.count) 个
        篇目：\(manifest.visibleArticles.count) 篇，需确认 \(manifest.visibleArticles.filter(\.needsConfirmation).count) 篇
        耗时：PDF \(pdfTime)，音频 \(audioTime)
        """)
        print("  原始板块名：\(Set(imported.extraction.entries.compactMap(\.sectionTitle)).sorted())")

        for group in manifest.sections {
            let pages = group.articles.map { $0.pageStart.map { "p\($0)" } ?? "p-" }.joined(separator: " ")
            print("  [\(group.title ?? "未分板块")] \(group.articles.count) 篇  \(pages)")
        }
        if !imported.pairing.unassignedAudioIDs.isEmpty {
            let names = imported.pairing.unassignedAudioIDs.compactMap { id in manifest.track(id: id)?.fileName }
            print("  未分配音频：\(names)")
        }

        // 结构性断言：不依赖某一期的具体篇数
        #expect(manifest.pdf.pageCount > 0)
        #expect(pdf.extraction.entries.count >= 20)
        #expect(manifest.audio.count >= 20)
        #expect(imported.pairing.pairs.count >= 20)
        #expect(manifest.visibleArticles.allSatisfy { ($0.pageStart.map { (1...manifest.pdf.pageCount).contains($0) } ?? true) })
        #expect(manifest.visibleArticles.allSatisfy { !$0.title.isEmpty })
        // 每条音频最多属于一篇
        let audioOwners = manifest.visibleArticles.compactMap(\.audioStart?.audioId)
        #expect(Set(audioOwners).count == audioOwners.count)
        // 同一板块内，页码顺序与音频编号顺序一致（配对没有“交叉”）
        for group in manifest.sections {
            let paired = group.articles.compactMap { article -> (Int, Int)? in
                guard let page = article.pageStart, let number = manifest.track(id: article.audioStart?.audioId ?? "")?.track else { return nil }
                return (page, number)
            }
            let pages = paired.map(\.0), numbers = paired.map(\.1)
            #expect(pages == pages.sorted(), "板块 \(group.title ?? "?") 页码乱序：\(pages) ↔ \(numbers)")
            #expect(numbers == numbers.sorted(), "板块 \(group.title ?? "?") 音频编号乱序：\(pages) ↔ \(numbers)")
        }

        // 落盘再读回
        let library = LibraryStore(paths: paths)
        try library.saveManifest(manifest)
        let reloaded = try library.loadManifest(id: manifest.id)
        #expect(reloaded == manifest)

        // 用户修正一篇后重建：修正保留，其余照常
        var edited = manifest
        let index = edited.articles.firstIndex { $0.audioStart != nil && $0.pageStart != nil }!
        edited.articles[index].pageStart = 1
        edited.articles[index].pageSource = .manual
        edited.articles[index].confirmedBy = .user
        edited.articles[index].title = "我改过的标题"
        let rebuilt = ManifestBuilder.build(
            entries: imported.extraction.entries, pageSource: imported.extraction.source ?? .contents,
            audio: edited.audio, existing: edited.articles)
        let kept = rebuilt.articles.first { $0.title == "我改过的标题" }
        #expect(kept?.pageStart == 1 && kept?.audioStart?.audioId == edited.articles[index].audioStart?.audioId)
    }
}

/// 样本路径只从环境变量读取；没设时不产生用例，测试整体跳过
private func integrationSamples() -> [IntegrationSample] {
    let environment = ProcessInfo.processInfo.environment
    guard let audio = environment["READALONG_SAMPLE_AUDIO"], !audio.isEmpty else { return [] }
    var samples: [IntegrationSample] = []
    if let pdf = environment["READALONG_SAMPLE_PDF"], !pdf.isEmpty {
        samples.append(IntegrationSample(name: "有文字层", pdfURL: URL(fileURLWithPath: pdf), audioURL: URL(fileURLWithPath: audio)))
    }
    if let scanned = environment["READALONG_SAMPLE_SCANNED_PDF"], !scanned.isEmpty {
        samples.append(IntegrationSample(name: "纯图片（OCR）", pdfURL: URL(fileURLWithPath: scanned), audioURL: URL(fileURLWithPath: audio)))
    }
    return samples
}

struct IntegrationSample: Sendable {
    var name: String
    var pdfURL: URL
    var audioURL: URL
}
