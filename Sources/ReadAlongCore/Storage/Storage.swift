import Foundation

/// ReadAlong writes only to two directories: the user-visible library directory and Application Support.
/// Original files outside these directories remain strictly read-only.
public struct AppPaths: Hashable, Sendable {
    /// Default: `~/Documents/ReadAlong/<issueID>/{manifest.json, <file>.pdf, audio/}`
    public let libraryDirectory: URL
    /// Default: `~/Library/Application Support/ReadAlong/`
    public let applicationSupportDirectory: URL

    public init(libraryDirectory: URL, applicationSupportDirectory: URL) {
        self.libraryDirectory = libraryDirectory
        self.applicationSupportDirectory = applicationSupportDirectory
    }

    public static func standard() -> AppPaths {
        // Automated tests and CLI smoke scripts can redirect both roots to a temporary directory.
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

/// Deterministic, human-readable JSON persistence using fractional-second ISO-8601 dates and atomic writes.
public enum FileStore {
    private static func makeFractionalFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // Each encoder owns its formatter and executes synchronously during `encode()`.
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
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid ISO-8601 timestamp: \(text)"
                )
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
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
        } catch {
            throw ReadAlongError.ioFailed("Unable to write \(url.path): \(error.localizedDescription)")
        }
    }
}

public struct ReadingProgress: Codable, Hashable, Sendable {
    public var issueID: String
    public var page: Int
    public var audioID: String?
    public var audioSec: Double?
    public var updatedAt: Date

    public init(
        issueID: String,
        page: Int,
        audioID: String? = nil,
        audioSec: Double? = nil,
        updatedAt: Date = Timestamp.now()
    ) {
        self.issueID = issueID
        self.page = page
        self.audioID = audioID
        self.audioSec = audioSec
        self.updatedAt = updatedAt
    }
}

/// Page zoom mode. `.custom` represents a scale factor relative to PDF points (`1pt = 1pt`) clamped to `customRange`.
public enum ZoomMode: Codable, Hashable, Sendable {
    case fitWidth
    case fitPage
    case custom(Double)

    public static let customRange: ClosedRange<Double> = 0.5...3.0
    public static let customStep = 1.1

    public func zoomedOut() -> ZoomMode {
        guard case .custom(let scale) = self else { return .custom(1 / Self.customStep) }
        let next = (scale / Self.customStep).roundedToThousandths()
        return next <= Self.customRange.lowerBound ? .custom(Self.customRange.lowerBound) : .custom(next)
    }

    public func zoomedIn() -> ZoomMode {
        guard case .custom(let scale) = self else { return .custom(Self.customStep) }
        let next = (scale * Self.customStep).roundedToThousandths()
        return next >= Self.customRange.upperBound ? .custom(Self.customRange.upperBound) : .custom(next)
    }

    public var displayName: String {
        switch self {
        case .fitWidth: "Fit Width"
        case .fitPage: "Fit Page"
        case .custom(let scale): "\(Int((scale * 100).rounded()))%"
        }
    }
}

private extension Double {
    func roundedToThousandths() -> Double { (self * 1000).rounded() / 1000 }
}

public struct Settings: Codable, Hashable, Sendable {
    public static let defaultContentsKeywords = ["Contents", "Table of Contents", "In This Issue"]

    /// Copy imported files into the library directory by default (otherwise reference original paths).
    public var copyOnImport: Bool = true
    public var playbackRate: Double = 1.0
    public var zoomMode: ZoomMode = .fitWidth
    /// Heading keywords used to locate table-of-contents pages.
    public var contentsKeywords: [String] = Settings.defaultContentsKeywords
    /// Regex rule used to parse audio track numbers, sections, and titles from filenames.
    public var filenamePattern: String = FilenameRule.standard.pattern
    /// User-defined section aliases applied after normalization.
    public var sectionAliases: [String: String] = [:]
    /// Whether the bottom control bar automatically fades out while playing and pointer-idle.
    public var autoHideBar: Bool = true
    /// Idle delay (in seconds) before auto-hiding the control bar.
    public var autoHideBarSeconds: Double = 3
    /// Automatically jump to the next article's page when playback crosses into the next article.
    public var autoTurnPage: Bool = false

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case copyOnImport
        case playbackRate
        case zoomMode
        case contentsKeywords
        case filenamePattern
        case sectionAliases
        case autoHideBar
        case autoHideBarSeconds
        case autoTurnPage
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        copyOnImport = try values.decodeIfPresent(Bool.self, forKey: .copyOnImport) ?? true
        playbackRate = try values.decodeIfPresent(Double.self, forKey: .playbackRate) ?? 1.0
        zoomMode = try values.decodeIfPresent(ZoomMode.self, forKey: .zoomMode) ?? .fitWidth
        contentsKeywords = try values.decodeIfPresent([String].self, forKey: .contentsKeywords) ?? Self.defaultContentsKeywords
        filenamePattern = try values.decodeIfPresent(String.self, forKey: .filenamePattern) ?? FilenameRule.standard.pattern
        sectionAliases = try values.decodeIfPresent([String: String].self, forKey: .sectionAliases) ?? [:]
        autoHideBar = try values.decodeIfPresent(Bool.self, forKey: .autoHideBar) ?? true
        autoHideBarSeconds = try values.decodeIfPresent(Double.self, forKey: .autoHideBarSeconds) ?? 3
        autoTurnPage = try values.decodeIfPresent(Bool.self, forKey: .autoTurnPage) ?? false
    }
}

/// Complete application state persisted in Application Support.
public struct AppState: Codable, Hashable, Sendable {
    public var recentIssueID: String?
    public var progress: [String: ReadingProgress]
    public var settings: Settings

    public init(
        recentIssueID: String? = nil,
        progress: [String: ReadingProgress] = [:],
        settings: Settings = Settings()
    ) {
        self.recentIssueID = recentIssueID
        self.progress = progress
        self.settings = settings
    }

    private enum CodingKeys: String, CodingKey {
        case recentIssueID, progress, settings
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        recentIssueID = try values.decodeIfPresent(String.self, forKey: .recentIssueID)
        progress = try values.decodeIfPresent([String: ReadingProgress].self, forKey: .progress) ?? [:]
        settings = try values.decodeIfPresent(Settings.self, forKey: .settings) ?? Settings()
    }
}

public struct AppStateStore: Sendable {
    public static let corruptedBackupName = "state.corrupted.json"

    public let paths: AppPaths

    public init(paths: AppPaths) {
        self.paths = paths
    }

    public func load() -> AppState {
        loadWithDiagnostics().state
    }

    /// Loads state from disk, backing up corrupted JSON to `state.corrupted.json` rather than losing it silently.
    public func loadWithDiagnostics() -> (state: AppState, warning: String?) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.stateFile.path) else {
            return (AppState(), nil)
        }
        do {
            return (try FileStore.read(AppState.self, from: paths.stateFile), nil)
        } catch {
            let backupURL = paths.applicationSupportDirectory.appendingPathComponent(Self.corruptedBackupName)
            try? fm.removeItem(at: backupURL)
            try? fm.copyItem(at: paths.stateFile, to: backupURL)
            return (
                AppState(),
                "Settings file was corrupted and has been backed up to \(Self.corruptedBackupName)."
            )
        }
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
    /// Whether the PDF exists at its resolved path (referenced PDFs may be moved externally).
    public var pdfIsReachable: Bool

    public init(
        id: String,
        title: String,
        pageCount: Int,
        audioCount: Int,
        articleCount: Int,
        modifiedAt: Date,
        pdfIsReachable: Bool
    ) {
        self.id = id
        self.title = title
        self.pageCount = pageCount
        self.audioCount = audioCount
        self.articleCount = articleCount
        self.modifiedAt = modifiedAt
        self.pdfIsReachable = pdfIsReachable
    }
}

/// Library persistence: recognizes folders under `libraryDirectory` containing a valid `manifest.json`.
public struct LibraryStore: Sendable {
    public static let manifestFileName = "manifest.json"
    public static let manifestBackupFileName = "manifest.backup.json"
    /// Cached TOC extraction lines & entries so adding audio later avoids re-running OCR.
    public static let contentsFileName = "contents.json"

    public let paths: AppPaths

    public init(paths: AppPaths) {
        self.paths = paths
    }

    public func manifestURL(_ id: String) -> URL {
        paths.issueDirectory(id).appendingPathComponent(Self.manifestFileName)
    }

    public func manifestBackupURL(_ id: String) -> URL {
        paths.issueDirectory(id).appendingPathComponent(Self.manifestBackupFileName)
    }

    public func issueIDs() -> [String] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: paths.libraryDirectory.path) else { return [] }
        return names
            .filter { !$0.hasPrefix(".") && fm.fileExists(atPath: manifestURL($0).path) }
            .sorted { lhs, rhs in
                let l = (try? fm.attributesOfItem(atPath: manifestURL(lhs).path)[.modificationDate] as? Date) ?? .distantPast
                let r = (try? fm.attributesOfItem(atPath: manifestURL(rhs).path)[.modificationDate] as? Date) ?? .distantPast
                return l != r ? l > r : lhs < rhs
            }
    }

    public func contentsURL(_ id: String) -> URL {
        manifestURL(id).deletingLastPathComponent().appendingPathComponent(Self.contentsFileName)
    }

    /// Missing or incompatible cached extraction is treated as absent so callers can re-extract.
    public func loadContents(id: String) -> ContentsExtraction? {
        try? FileStore.read(ContentsExtraction.self, from: contentsURL(id))
    }

    public func saveContents(_ extraction: ContentsExtraction, id: String) throws {
        try FileStore.write(extraction, to: contentsURL(id))
    }

    public func loadManifest(id: String) throws -> Manifest {
        let url = manifestURL(id)
        let manifest: Manifest = try FileStore.read(Manifest.self, from: url)
        guard manifest.schemaVersion == Manifest.currentSchemaVersion else {
            throw ReadAlongError.unsupportedSchema(url.path, manifest.schemaVersion)
        }
        return manifest
    }

    public func saveManifest(_ manifest: Manifest) throws {
        try FileStore.write(manifest, to: manifestURL(manifest.id))
    }

    /// Preserves the current `manifest.json` bytes as `manifest.backup.json` before reconciliation.
    public func backupManifest(id: String) throws {
        let source = manifestURL(id)
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw ReadAlongError.fileNotFound(source.path)
        }
        do {
            let data = try Data(contentsOf: source)
            try FileStore.writeData(data, to: manifestBackupURL(id))
        } catch let error as ReadAlongError {
            throw error
        } catch {
            throw ReadAlongError.ioFailed("Unable to back up manifest for \(id): \(error.localizedDescription)")
        }
    }

    /// Removes an issue directory inside the library without touching external referenced files.
    public func deleteIssue(id: String) throws {
        guard !id.isEmpty,
              id != ".",
              !id.contains(".."),
              !id.contains("/"),
              !id.contains("\\")
        else {
            throw ReadAlongError.ioFailed("Invalid issue identifier: \(id)")
        }
        let target = paths.issueDirectory(id).standardizedFileURL
        let expectedParent = paths.libraryDirectory.standardizedFileURL
        guard target.deletingLastPathComponent() == expectedParent else {
            throw ReadAlongError.ioFailed("Refusing to delete outside library directory: \(target.path)")
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: target.path) else {
            throw ReadAlongError.fileNotFound(target.path)
        }
        do {
            try fm.removeItem(at: target)
        } catch {
            throw ReadAlongError.ioFailed("Unable to delete issue \(id): \(error.localizedDescription)")
        }
    }

    public func summaries() -> [IssueSummary] {
        issueIDs().compactMap { id in
            guard let m = try? loadManifest(id: id) else { return nil }
            return IssueSummary(
                id: id,
                title: m.title,
                pageCount: m.pdf.pageCount,
                audioCount: m.audio.count,
                articleCount: m.visibleArticles.count,
                modifiedAt: m.modifiedAt,
                pdfIsReachable: FileManager.default.fileExists(atPath: pdfURL(m).path)
            )
        }
    }

    // MARK: Path Resolution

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
