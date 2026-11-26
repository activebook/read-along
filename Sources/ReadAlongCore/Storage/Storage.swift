import Foundation

/// 应用只写两处：用户看得见的读物库目录，和应用数据目录（进度、设置）。
/// 样本或下载目录永远是只读的。
public struct AppPaths: Hashable, Sendable {
    /// 默认 `~/Documents/ReadAlong/<读物ID>/{manifest.json, x.pdf, audio/}`
    public let libraryDirectory: URL
    /// 默认 `~/Library/Application Support/ReadAlong/`
    public let applicationSupportDirectory: URL

    public init(libraryDirectory: URL, applicationSupportDirectory: URL) {
        self.libraryDirectory = libraryDirectory
        self.applicationSupportDirectory = applicationSupportDirectory
    }

    public static func standard() -> AppPaths {
        // 自动化测试与冒烟脚本可把两处目录都指到临时位置
        if let root = ProcessInfo.processInfo.environment["READALONG_TEST_ROOT"], !root.isEmpty {
            let rootURL = URL(fileURLWithPath: root, isDirectory: true)
            return AppPaths(
                libraryDirectory: rootURL.appendingPathComponent("Library", isDirectory: true),
                applicationSupportDirectory: rootURL.appendingPathComponent("State", isDirectory: true)
            )
        }
        let fm = FileManager.default
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Documents", isDirectory: true)
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return AppPaths(
            libraryDirectory: documents.appendingPathComponent("ReadAlong", isDirectory: true),
            applicationSupportDirectory: support.appendingPathComponent("ReadAlong", isDirectory: true)
        )
    }

    public func issueDirectory(_ id: String) -> URL {
        libraryDirectory.appendingPathComponent(id, isDirectory: true)
    }

    public var stateFile: URL {
        applicationSupportDirectory.appendingPathComponent("state.json")
    }
}

/// JSON 读写：键有序、人可读、日期为带小数秒的 ISO-8601（落盘读回后日期完全相等）；写入用系统原子替换。
public enum FileStore {
    /// 日期格式：带小数秒的 ISO-8601。格式化器不跨线程共享，每个编码器/解码器各持一个。
    private static func makeFractionalFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // 编码闭包按 Sendable 声明，但它只在 encode() 的调用线程上同步执行，格式化器并不会真的跨线程；
        // 每个编码器各持一个，所以这里标记为“由调用方保证不并发访问”。
        nonisolated(unsafe) let formatter = makeFractionalFormatter()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(formatter.string(from: date))
        }
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        nonisolated(unsafe) let formatter = makeFractionalFormatter()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = formatter.date(from: text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "不是 ISO-8601 日期：\(text)")
            }
            return date
        }
        return decoder
    }

    public static func read<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ReadAlongError.fileNotFound(url.path)
        }
        do {
            return try makeDecoder().decode(T.self, from: Data(contentsOf: url))
        } catch {
            throw ReadAlongError.malformedFile(url.path)
        }
    }

    public static func write<T: Encodable>(_ value: T, to url: URL) throws {
        try writeData(try makeEncoder().encode(value), to: url)
    }

    public static func writeData(_ data: Data, to url: URL) throws {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            throw ReadAlongError.ioFailed("无法写入 \(url.path)：\(error.localizedDescription)")
        }
    }
}

public struct ReadingProgress: Codable, Hashable, Sendable {
    public var issueID: String
    public var page: Int
    public var audioID: String?
    public var audioSec: Double?
    public var updatedAt: Date

    public init(issueID: String, page: Int, audioID: String? = nil, audioSec: Double? = nil, updatedAt: Date = Timestamp.now()) {
        self.issueID = issueID
        self.page = page
        self.audioID = audioID
        self.audioSec = audioSec
        self.updatedAt = updatedAt
    }
}

/// 页面缩放方式。`custom` 是相对 PDF 原始尺寸（1pt = 1pt）的倍数，范围见 `customRange`
public enum ZoomMode: Codable, Hashable, Sendable {
    case fitWidth
    case fitPage
    case custom(Double)

    public static let customRange: ClosedRange<Double> = 0.5...3.0
    public static let customStep = 1.1

    /// 以“适合宽度”为基准放大或缩小一级；回到基准附近时回到适合宽度
    public func zoomedOut() -> ZoomMode {
        guard case .custom(let scale) = self else { return .custom(1 / Self.customStep) }
        let next = (scale / Self.customStep).rounded(scale)
        return next <= Self.customRange.lowerBound ? .custom(Self.customRange.lowerBound) : .custom(next)
    }

    public func zoomedIn() -> ZoomMode {
        guard case .custom(let scale) = self else { return .custom(Self.customStep) }
        let next = (scale * Self.customStep).rounded(scale)
        return next >= Self.customRange.upperBound ? .custom(Self.customRange.upperBound) : .custom(next)
    }

    public var displayName: String {
        switch self {
        case .fitWidth: "适合宽度"
        case .fitPage: "适合页面"
        case .custom(let scale): "\(Int((scale * 100).rounded()))%"
        }
    }
}

private extension Double {
    /// 乘除之后去掉浮点尾巴（保留三位小数）
    func rounded(_ scale: Double) -> Double { (self * 1000).rounded() / 1000 }
}

public struct Settings: Codable, Hashable, Sendable {
    /// 导入时默认把文件复制进库（否则引用原位置）
    public var copyOnImport: Bool = true
    public var playbackRate: Double = 1.0
    public var zoomMode: ZoomMode = .fitWidth
    /// 目录页标题的关键词，用于定位目录页
    public var contentsKeywords: [String] = ["Contents", "Table of Contents", "目录", "Inhaltsverzeichnis", "Sommaire", "Índice"]
    /// 音频文件名规则
    public var filenamePattern: String = FilenameRule.standard.pattern
    /// 板块名别名（归一化后两侧仍不一致时使用）
    public var sectionAliases: [String: String] = [:]
    /// 阅读时控制栏静置多少秒后淡出
    public var autoHideBarSeconds: Double = 3

    public init() {}
}

/// 应用数据目录里的全部状态
public struct AppState: Codable, Hashable, Sendable {
    public var recentIssueID: String?
    public var progress: [String: ReadingProgress]
    public var settings: Settings

    public init(recentIssueID: String? = nil, progress: [String: ReadingProgress] = [:], settings: Settings = Settings()) {
        self.recentIssueID = recentIssueID
        self.progress = progress
        self.settings = settings
    }
}

public struct AppStateStore: Sendable {
    public let paths: AppPaths

    public init(paths: AppPaths) {
        self.paths = paths
    }

    public func load() -> AppState {
        (try? FileStore.read(AppState.self, from: paths.stateFile)) ?? AppState()
    }

    public func save(_ state: AppState) throws {
        try FileStore.write(state, to: paths.stateFile)
    }
}

public struct IssueSummary: Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var pageCount: Int
    public var audioCount: Int
    public var articleCount: Int
    public var modifiedAt: Date
    /// PDF 是否还找得到（引用模式下原文件可能被移走）
    public var pdfIsReachable: Bool
}

/// 读物库：只认“目录里有 manifest.json”的文件夹
public struct LibraryStore: Sendable {
    public static let manifestFileName = "manifest.json"
    /// 目录页的提取结果（文本行 + 条目）。OCR 只在导入时跑一次，结果留在这里，之后加音频不必重新识别。
    public static let contentsFileName = "contents.json"

    public let paths: AppPaths

    public init(paths: AppPaths) {
        self.paths = paths
    }

    public func manifestURL(_ id: String) -> URL {
        paths.issueDirectory(id).appendingPathComponent(Self.manifestFileName)
    }

    public func issueIDs() -> [String] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: paths.libraryDirectory.path) else { return [] }
        return names
            .filter { fm.fileExists(atPath: manifestURL($0).path) }
            .sorted { lhs, rhs in
                let l = (try? fm.attributesOfItem(atPath: manifestURL(lhs).path)[.modificationDate] as? Date) ?? .distantPast
                let r = (try? fm.attributesOfItem(atPath: manifestURL(rhs).path)[.modificationDate] as? Date) ?? .distantPast
                return l != r ? l > r : lhs < rhs
            }
    }

    public func contentsURL(_ id: String) -> URL {
        manifestURL(id).deletingLastPathComponent().appendingPathComponent(Self.contentsFileName)
    }

    /// 读不到或格式对不上（比如升级后字段变了）就当没有，调用方重新提取
    public func loadContents(id: String) -> ContentsExtraction? {
        try? FileStore.read(ContentsExtraction.self, from: contentsURL(id))
    }

    public func saveContents(_ extraction: ContentsExtraction, id: String) throws {
        try FileStore.write(extraction, to: contentsURL(id))
    }

    public func loadManifest(id: String) throws -> Manifest {
        let manifest: Manifest = try FileStore.read(Manifest.self, from: manifestURL(id))
        guard manifest.schemaVersion == Manifest.currentSchemaVersion else {
            throw ReadAlongError.malformedFile(manifestURL(id).path)
        }
        return manifest
    }

    public func saveManifest(_ manifest: Manifest) throws {
        try FileStore.write(manifest, to: manifestURL(manifest.id))
    }

    public func summaries() -> [IssueSummary] {
        issueIDs().compactMap { id in
            guard let m = try? loadManifest(id: id) else { return nil }
            return IssueSummary(
                id: id, title: m.title, pageCount: m.pdf.pageCount, audioCount: m.audio.count,
                articleCount: m.visibleArticles.count, modifiedAt: m.modifiedAt,
                pdfIsReachable: FileManager.default.fileExists(atPath: pdfURL(m).path)
            )
        }
    }

    // MARK: 位置解析

    public func pdfURL(_ manifest: Manifest) -> URL {
        resolve(manifest.pdf.location, in: manifest.id)
    }

    public func audioURL(_ track: AudioTrack, in issueID: String) -> URL {
        resolve(track.location, in: issueID)
    }

    public func resolve(_ location: FileLocation, in issueID: String) -> URL {
        location.isReferenced
            ? URL(fileURLWithPath: location.file)
            : paths.issueDirectory(issueID).appendingPathComponent(location.file)
    }
}
