import Foundation
import AVFoundation

public struct ImportSettings: Hashable, Sendable, Codable {
    public var filenameRule: FilenameRule = .standard
    public var pairing = PairingConfig()
    public var extraction = ExtractionSettings()
    /// 板块名别名（归一化后两侧仍不一致时使用）
    public var sectionAliases: [String: String] = [:]
    public var audioExtensions: Set<String> = ["mp3", "m4a", "m4b", "aac", "wav", "aiff", "caf"]

    public init() {}
}

public struct ImportProgress: Hashable, Sendable {
    public var stage: String
    public var detail: String
    public var current: Int?
    public var total: Int?

    public init(_ stage: String, _ detail: String = "", current: Int? = nil, total: Int? = nil) {
        self.stage = stage
        self.detail = detail
        self.current = current
        self.total = total
    }
}

public struct PDFImportResult: Hashable, Sendable {
    public var manifest: Manifest
    public var extraction: ContentsExtraction

    public init(manifest: Manifest, extraction: ContentsExtraction) {
        self.manifest = manifest
        self.extraction = extraction
    }
}

public struct AudioImportResult: Hashable, Sendable {
    public var manifest: Manifest
    public var extraction: ContentsExtraction
    public var pairing: PairingResult

    public init(manifest: Manifest, extraction: ContentsExtraction, pairing: PairingResult) {
        self.manifest = manifest
        self.extraction = extraction
        self.pairing = pairing
    }
}

/// 导入流程。用户选中的文件只读；需要落盘的只有读物库目录。
/// 读物 ID = PDF 内容指纹，所以同一份 PDF 重复导入会落到同一个读物上。
public struct IssueImporter: Sendable {
    public static let audioDirectoryName = "audio"

    public let paths: AppPaths
    public var settings: ImportSettings

    public init(paths: AppPaths, settings: ImportSettings = ImportSettings()) {
        self.paths = paths
        self.settings = settings
    }

    public static func issueID(pdfSHA256: String) -> String {
        "issue-" + pdfSHA256.prefix(12)
    }

    // MARK: - PDF

    public func importPDF(
        url: URL,
        copy: Bool,
        title: String? = nil,
        progress: @escaping @Sendable (ImportProgress) -> Void = { _ in }
    ) async throws -> PDFImportResult {
        progress(ImportProgress("读取 PDF"))
        let sha = try await Task.detached(priority: .userInitiated) { try Hashing.sha256(of: url) }.value
        try Task.checkCancellation()

        let issueID = Self.issueID(pdfSHA256: sha)
        let issueDirectory = paths.issueDirectory(issueID)
        progress(ImportProgress(copy ? "复制 PDF 进库" : "登记 PDF 位置"))
        let location = try place(url, in: issueDirectory, relativePrefix: nil, copy: copy)
        let storedURL = location.isReferenced ? url : issueDirectory.appendingPathComponent(location.file)

        progress(ImportProgress("分析 PDF"))
        let probe = try await PDFInspector.probe(url: storedURL)
        try Task.checkCancellation()

        let needsOCR = probe.outline.isEmpty && !probe.hasTextLayer
        if needsOCR { progress(ImportProgress("提取篇目", "这份 PDF 没有文字层，需要先识别目录页")) }
        let extraction = try await ContentsExtractor.extract(
            url: storedURL, probe: probe, settings: settings.extraction,
            progress: { message in progress(ImportProgress("提取篇目", message)) })
        try Task.checkCancellation()

        let articles: [Article]
        if let source = extraction.source {
            articles = ManifestBuilder.build(
                entries: extraction.entries, pageSource: source, audio: [],
                normalizer: normalizer, config: settings.pairing
            ).articles
        } else {
            articles = []
        }

        let defaultTitle = url.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
        var manifest = Manifest(
            id: issueID,
            title: title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? defaultTitle,
            pdf: PDFReference(location: location, sha256: sha, pageCount: probe.pageCount, hasTextLayer: probe.hasTextLayer),
            contentsPages: extraction.contentsPages,
            audio: [], articles: articles)
        manifest.articles = manifest.orderedArticles
        return PDFImportResult(manifest: manifest, extraction: extraction)
    }

    // MARK: - 音频

    /// 导入一个文件夹里的全部音频，并与已有篇目配对。
    /// `extraction` 为空但读物是从目录页得到篇目的，会重新提取一次目录（有音频后板块名可以认得更准）。
    public func importAudio(
        directory: URL,
        into manifest: Manifest,
        extraction: ContentsExtraction?,
        copy: Bool,
        progress: @escaping @Sendable (ImportProgress) -> Void = { _ in }
    ) async throws -> AudioImportResult {
        let files = try audioFiles(in: directory)
        guard !files.isEmpty else { throw ReadAlongError.noAudioFiles(directory.path) }

        let audioDirectory = paths.issueDirectory(manifest.id)
            .appendingPathComponent(Self.audioDirectoryName, isDirectory: true)
        var tracks = manifest.audio

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            progress(ImportProgress("导入音频", file.lastPathComponent, current: index + 1, total: files.count))
            let sha = try await Task.detached(priority: .userInitiated) { try Hashing.sha256(of: file) }.value
            let id = "au-" + sha.prefix(16)
            if tracks.contains(where: { $0.id == id }) { continue }

            let parsed = try AudioFilenameParser.parse(file.lastPathComponent, rule: settings.filenameRule)
            let duration = try? await Self.audioDuration(of: file)
            let location = try place(file, in: audioDirectory,
                                     relativePrefix: Self.audioDirectoryName, copy: copy)
            tracks.append(AudioTrack(
                id: id, location: location, sha256: sha,
                track: parsed?.track, section: parsed?.section, title: parsed?.title, durationSec: duration))
        }

        var updated = manifest
        updated.audio = tracks
        updated.audio.sort { lhs, rhs in
            let a = (lhs.track ?? Int.max, lhs.title ?? "", lhs.fileName)
            let b = (rhs.track ?? Int.max, rhs.title ?? "", rhs.fileName)
            return a != b ? a < b : false
        }

        let normalizer = normalizer
        let knownSections = Set(updated.audio.compactMap(\.section).map { SectionNormalizer.normalize($0) })

        var resolved = extraction
        if resolved == nil {
            resolved = try await reextract(from: updated, progress: progress)
        }
        resolved = resolved?.reparsed(knownSections: knownSections)

        progress(ImportProgress("配对篇目与音频"))
        let result: BuildResult
        if let resolved, let source = resolved.source, !resolved.entries.isEmpty {
            result = ManifestBuilder.build(
                entries: resolved.entries, pageSource: source, audio: updated.audio,
                normalizer: normalizer, config: settings.pairing, existing: updated.articles,
                releasedAudioIDs: updated.releasedAudioIDs)
        } else {
            result = BuildResult(
                articles: ManifestBuilder.audioOnly(audio: updated.audio, existing: updated.articles),
                pairing: PairingResult(unassignedAudioIDs: updated.audio.map(\.id)))
            resolved = ContentsExtraction.none(pageCount: updated.pdf.pageCount)
        }

        updated.articles = result.articles
        updated.contentsPages = resolved?.contentsPages ?? updated.contentsPages
        updated.modifiedAt = Timestamp.now()
        return AudioImportResult(manifest: updated, extraction: resolved ?? .none(pageCount: updated.pdf.pageCount),
                                 pairing: result.pairing)
    }

    // MARK: - 内部

    private var normalizer: SectionNormalizer {
        SectionNormalizer(aliases: settings.sectionAliases)
    }

    private func reextract(
        from manifest: Manifest,
        progress: @escaping @Sendable (ImportProgress) -> Void
    ) async throws -> ContentsExtraction? {
        let needsContents = manifest.articles.contains { $0.pageSource == .contents || $0.pageSource == .contentsOCR }
        guard needsContents else { return nil }
        let url = LibraryStore(paths: paths).pdfURL(manifest)
        let probe = try await PDFInspector.probe(url: url)
        return try await ContentsExtractor.extract(
            url: url, probe: probe, settings: settings.extraction,
            progress: { message in progress(ImportProgress("提取篇目", message)) })
    }

    public func audioFiles(in directory: URL) throws -> [URL] {
        let entries = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        return entries
            .filter { url in
                let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
                return isFile && settings.audioExtensions.contains(url.pathExtension.lowercased())
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    public static func audioDuration(of url: URL) async throws -> Double {
        let seconds = try await AVURLAsset(url: url).load(.duration).seconds
        return seconds.isFinite && seconds > 0 ? seconds : 0
    }

    /// 复制进库（相对路径）或登记原位置（绝对路径）。目标已存在且大小一致时不重复复制。
    private func place(_ source: URL, in directory: URL, relativePrefix: String?, copy: Bool) throws -> FileLocation {
        guard copy else { return FileLocation(file: source.path, isReferenced: true) }
        let destination = directory.appendingPathComponent(source.lastPathComponent)
        let fm = FileManager.default
        if let size = try? fm.attributesOfItem(atPath: source.path)[.size] as? Int,
           let existing = try? fm.attributesOfItem(atPath: destination.path)[.size] as? Int, existing == size {
            // 已有同一份文件
        } else {
            do {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
                try fm.copyItem(at: source, to: destination)
            } catch {
                throw ReadAlongError.ioFailed("无法复制 \(source.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        let relative = relativePrefix.map { "\($0)/\(source.lastPathComponent)" } ?? source.lastPathComponent
        return FileLocation(file: relative, isReferenced: false)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
