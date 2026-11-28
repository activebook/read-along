import Foundation
import AVFoundation

public struct ImportSettings: Hashable, Sendable, Codable {
    public var filenameRule: FilenameRule = .standard
    public var pairing = PairingConfig()
    public var extraction = ExtractionSettings()
    /// Section aliases applied after normalization.
    public var sectionAliases: [String: String] = [:]
    public var audioExtensions: Set<String> = ["mp3", "m4a", "m4b", "aac", "wav", "aiff", "caf"]

    public init() {}
}

public enum ImportStage: String, Hashable, Sendable, Codable {
    case readingPDF = "Reading PDF"
    case analyzingPDF = "Analyzing PDF"
    case extractingContents = "Extracting contents"
    case copyingPDF = "Copying PDF to library"
    case linkingPDF = "Linking PDF location"
    case importingAudio = "Importing audio"
    case pairing = "Pairing articles and audio"
}

public struct ImportProgress: Hashable, Sendable {
    public var stage: String
    public var detail: String
    public var current: Int?
    public var total: Int?
    /// Indicates the current step can be skipped safely (used during OCR scanning).
    public var canSkip: Bool

    public init(_ stage: String, _ detail: String = "", current: Int? = nil, total: Int? = nil, canSkip: Bool = false) {
        self.stage = stage
        self.detail = detail
        self.current = current
        self.total = total
        self.canSkip = canSkip
    }

    public init(_ stage: ImportStage, _ detail: String = "", current: Int? = nil, total: Int? = nil, canSkip: Bool = false) {
        self.init(stage.rawValue, detail, current: current, total: total, canSkip: canSkip)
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

public struct IntegrityReport: Hashable, Sendable {
    public var pdfMissing: Bool
    public var pdfChanged: Bool
    public var missingAudioIDs: [String]
    public var changedAudioIDs: [String]

    public init(
        pdfMissing: Bool = false,
        pdfChanged: Bool = false,
        missingAudioIDs: [String] = [],
        changedAudioIDs: [String] = []
    ) {
        self.pdfMissing = pdfMissing
        self.pdfChanged = pdfChanged
        self.missingAudioIDs = missingAudioIDs
        self.changedAudioIDs = changedAudioIDs
    }

    public var hasIssues: Bool {
        pdfMissing || pdfChanged || !missingAudioIDs.isEmpty || !changedAudioIDs.isEmpty
    }
}

/// Orchestrates PDF and audio imports while treating original user source files as strictly read-only.
/// Issue IDs are derived from the PDF's SHA-256 digest so re-importing the same PDF merges into the same issue.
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

    // MARK: - PDF Import

    /// Imports a PDF into the library (copied or referenced).
    /// All fallible analysis (hashing, inspection, contents extraction) completes before writing to disk,
    /// ensuring cancellation never leaves partial issue directories.
    public func importPDF(
        url: URL,
        copy: Bool,
        title: String? = nil,
        progress: @escaping @Sendable (ImportProgress) -> Void = { _ in },
        skipRecognition: @Sendable () -> Bool = { false }
    ) async throws -> PDFImportResult {
        progress(ImportProgress(.readingPDF))
        let sha = try await Task.detached(priority: .userInitiated) { try Hashing.sha256(of: url) }.value
        try Task.checkCancellation()

        let issueID = Self.issueID(pdfSHA256: sha)
        let library = LibraryStore(paths: paths)
        let previous = try? library.loadManifest(id: issueID)

        progress(ImportProgress(.analyzingPDF))
        let probe = try await PDFInspector.probe(url: url)
        try Task.checkCancellation()

        // Reuse cached contents lines when present and matching page count; never cache skipped/empty OCR runs.
        let cached = previous != nil ? library.loadContents(id: issueID) : nil
        let extraction: ContentsExtraction
        if let cached, cached.pageCount == probe.pageCount {
            extraction = cached
        } else {
            if probe.outline.isEmpty && !probe.hasTextLayer {
                progress(ImportProgress(
                    .extractingContents,
                    "This PDF has no text layer; scanning early pages for contents…",
                    canSkip: true
                ))
            }
            extraction = try await ContentsExtractor.extract(
                url: url,
                probe: probe,
                settings: settings.extraction,
                progress: { message in progress(ImportProgress(.extractingContents, message, canSkip: true)) },
                shouldSkipRecognition: skipRecognition
            )
            try Task.checkCancellation()
            if !extraction.lines.isEmpty {
                try library.saveContents(extraction, id: issueID)
            }
        }

        progress(ImportProgress(copy ? .copyingPDF : .linkingPDF))
        let location = try place(url, sha256: sha, in: paths.issueDirectory(issueID), relativePrefix: nil, copy: copy)

        let defaultTitle = url.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
        var manifest = previous ?? Manifest(
            id: issueID,
            title: title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? defaultTitle,
            pdf: PDFReference(location: location, sha256: sha, pageCount: probe.pageCount, hasTextLayer: probe.hasTextLayer)
        )
        if let newTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty {
            manifest.title = newTitle
        }
        manifest.pdf = PDFReference(location: location, sha256: sha, pageCount: probe.pageCount, hasTextLayer: probe.hasTextLayer)
        manifest.contentsPages = extraction.contentsPages
        if manifest.articles.isEmpty, let source = extraction.source {
            manifest.articles = ManifestBuilder.build(
                entries: extraction.entries,
                pageSource: source,
                audio: [],
                normalizer: normalizer,
                config: settings.pairing
            ).articles
        }
        return PDFImportResult(manifest: manifest, extraction: extraction)
    }

    // MARK: - Audio Import

    public func importAudio(
        directory: URL,
        into manifest: Manifest,
        extraction: ContentsExtraction?,
        copy: Bool,
        progress: @escaping @Sendable (ImportProgress) -> Void = { _ in }
    ) async throws -> AudioImportResult {
        let files = try audioFiles(in: directory)
        guard !files.isEmpty else { throw ReadAlongError.noAudioFiles(directory.path) }
        return try await importAudio(files: files, into: manifest, extraction: extraction, copy: copy, progress: progress)
    }

    public func importAudio(
        files: [URL],
        into manifest: Manifest,
        extraction: ContentsExtraction?,
        copy: Bool,
        progress: @escaping @Sendable (ImportProgress) -> Void = { _ in }
    ) async throws -> AudioImportResult {
        guard !files.isEmpty else { throw ReadAlongError.noAudioFiles("") }

        let audioDirectory = paths.issueDirectory(manifest.id)
            .appendingPathComponent(Self.audioDirectoryName, isDirectory: true)
        var tracks = manifest.audio

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            progress(ImportProgress(.importingAudio, file.lastPathComponent, current: index + 1, total: files.count))
            let sha = try await Task.detached(priority: .userInitiated) { try Hashing.sha256(of: file) }.value
            let id = "au-" + sha.prefix(16)
            if tracks.contains(where: { $0.id == id }) { continue }

            let parsed = try AudioFilenameParser.parse(file.lastPathComponent, rule: settings.filenameRule)
            let duration = try? await Self.audioDuration(of: file)
            let location = try place(
                file,
                sha256: sha,
                in: audioDirectory,
                relativePrefix: Self.audioDirectoryName,
                copy: copy
            )
            tracks.append(AudioTrack(
                id: id,
                location: location,
                sha256: sha,
                track: parsed?.track,
                section: parsed?.section,
                title: parsed?.title,
                durationSec: duration
            ))
        }

        var updated = manifest
        updated.audio = tracks
        updated.audio.sort { lhs, rhs in
            let a = (lhs.track ?? Int.max, lhs.title ?? "", lhs.fileName)
            let b = (rhs.track ?? Int.max, rhs.title ?? "", rhs.fileName)
            return a != b ? a < b : false
        }

        let knownSections = Set(updated.audio.compactMap(\.section).map { SectionNormalizer.normalize($0) })
        let library = LibraryStore(paths: paths)

        var resolved = extraction ?? library.loadContents(id: updated.id)
        if resolved == nil {
            resolved = try await reextract(from: updated, progress: progress)
            if let resolved, !resolved.lines.isEmpty {
                try? library.saveContents(resolved, id: updated.id)
            }
        }
        resolved = resolved?.reparsed(knownSections: knownSections)

        progress(ImportProgress(.pairing))
        let result: BuildResult
        if let resolved, let source = resolved.source, !resolved.entries.isEmpty {
            result = ManifestBuilder.build(
                entries: resolved.entries,
                pageSource: source,
                audio: updated.audio,
                normalizer: normalizer,
                config: settings.pairing,
                existing: updated.articles,
                releasedAudioIDs: updated.releasedAudioIDs
            )
        } else {
            result = BuildResult(
                articles: ManifestBuilder.audioOnly(audio: updated.audio, existing: updated.articles),
                pairing: PairingResult(unassignedAudioIDs: updated.audio.map(\.id))
            )
            resolved = ContentsExtraction.none(pageCount: updated.pdf.pageCount)
        }

        updated.articles = result.articles
        updated.contentsPages = resolved?.contentsPages ?? updated.contentsPages
        updated.modifiedAt = Timestamp.now()
        return AudioImportResult(
            manifest: updated,
            extraction: resolved ?? .none(pageCount: updated.pdf.pageCount),
            pairing: result.pairing
        )
    }

    // MARK: - Manual Contents Extraction & Integrity Reconciliation

    /// Extracts contents from user-specified 1-based physical pages (SRC-03) and rebuilds pairing while keeping confirmed edits.
    public func extractContents(
        pages oneBasedPages: [Int],
        for manifest: Manifest,
        progress: @escaping @Sendable (ImportProgress) -> Void = { _ in }
    ) async throws -> AudioImportResult {
        let library = LibraryStore(paths: paths)
        let pdfURL = library.pdfURL(manifest)
        progress(ImportProgress(.analyzingPDF))
        let probe = try await PDFInspector.probe(url: pdfURL)
        try Task.checkCancellation()

        let knownSections = Set(manifest.audio.compactMap(\.section).map { SectionNormalizer.normalize($0) })
        let extraction = try await ContentsExtractor.extractFromPages(
            url: pdfURL,
            probe: probe,
            pages: oneBasedPages,
            settings: settings.extraction,
            knownSections: knownSections,
            progress: { message in progress(ImportProgress(.extractingContents, message)) }
        )
        try Task.checkCancellation()
        if !extraction.lines.isEmpty {
            try library.saveContents(extraction, id: manifest.id)
        }

        progress(ImportProgress(.pairing))
        let result: BuildResult
        if let source = extraction.source, !extraction.entries.isEmpty {
            result = ManifestBuilder.build(
                entries: extraction.entries,
                pageSource: source,
                audio: manifest.audio,
                normalizer: normalizer,
                config: settings.pairing,
                existing: manifest.articles,
                releasedAudioIDs: manifest.releasedAudioIDs
            )
        } else {
            result = BuildResult(
                articles: manifest.articles,
                pairing: PairingResult(unassignedAudioIDs: manifest.audio.map(\.id))
            )
        }

        var updated = manifest
        updated.articles = result.articles
        updated.contentsPages = extraction.contentsPages
        updated.modifiedAt = Timestamp.now()
        return AudioImportResult(manifest: updated, extraction: extraction, pairing: result.pairing)
    }

    /// Checks whether the PDF or any audio files have changed on disk or gone missing since import (IMP-07).
    public func verifyIntegrity(of manifest: Manifest) async -> IntegrityReport {
        let library = LibraryStore(paths: paths)
        let pdfURL = library.pdfURL(manifest)
        let expectedPDFSHA = manifest.pdf.sha256
        let audioItems = manifest.audio.map { (id: $0.id, url: library.audioURL($0, in: manifest.id), sha: $0.sha256) }

        return await Task.detached(priority: .utility) {
            let fm = FileManager.default
            var report = IntegrityReport()
            if !fm.fileExists(atPath: pdfURL.path) {
                report.pdfMissing = true
            } else if let expectedPDFSHA, (try? Hashing.sha256(of: pdfURL)) != expectedPDFSHA {
                report.pdfChanged = true
            }

            for item in audioItems {
                if !fm.fileExists(atPath: item.url.path) {
                    report.missingAudioIDs.append(item.id)
                } else if let expected = item.sha, (try? Hashing.sha256(of: item.url)) != expected {
                    report.changedAudioIDs.append(item.id)
                }
            }
            return report
        }.value
    }

    /// Backs up the existing `manifest.json`, re-extracts contents from the modified PDF, and rebuilds pairing
    /// while preserving all user-confirmed articles (PAIR-09).
    public func reconcileChangedPDF(
        of manifest: Manifest,
        progress: @escaping @Sendable (ImportProgress) -> Void = { _ in }
    ) async throws -> PDFImportResult {
        let library = LibraryStore(paths: paths)
        let pdfURL = library.pdfURL(manifest)
        try library.backupManifest(id: manifest.id)

        progress(ImportProgress(.readingPDF))
        let newSHA = try await Task.detached(priority: .userInitiated) { try Hashing.sha256(of: pdfURL) }.value
        try Task.checkCancellation()

        progress(ImportProgress(.analyzingPDF))
        let probe = try await PDFInspector.probe(url: pdfURL)
        try Task.checkCancellation()

        let knownSections = Set(manifest.audio.compactMap(\.section).map { SectionNormalizer.normalize($0) })
        let extraction = try await ContentsExtractor.extract(
            url: pdfURL,
            probe: probe,
            settings: settings.extraction,
            knownSections: knownSections,
            progress: { message in progress(ImportProgress(.extractingContents, message, canSkip: true)) }
        )
        try Task.checkCancellation()
        if !extraction.lines.isEmpty {
            try library.saveContents(extraction, id: manifest.id)
        }

        var updated = manifest
        updated.pdf = PDFReference(
            location: manifest.pdf.location,
            sha256: newSHA,
            pageCount: probe.pageCount,
            hasTextLayer: probe.hasTextLayer
        )
        updated.contentsPages = extraction.contentsPages
        if let source = extraction.source, !extraction.entries.isEmpty {
            updated.articles = ManifestBuilder.build(
                entries: extraction.entries,
                pageSource: source,
                audio: updated.audio,
                normalizer: normalizer,
                config: settings.pairing,
                existing: updated.articles,
                releasedAudioIDs: updated.releasedAudioIDs
            ).articles
        }
        updated.modifiedAt = Timestamp.now()
        return PDFImportResult(manifest: updated, extraction: extraction)
    }

    // MARK: - Helpers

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
            url: url,
            probe: probe,
            settings: settings.extraction,
            progress: { message in progress(ImportProgress(.extractingContents, message, canSkip: true)) }
        )
    }

    public func audioFiles(in directory: URL) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else {
            throw ReadAlongError.fileNotFound(directory.path)
        }
        return ImportCandidates.scanSynchronously([directory], audioExtensions: settings.audioExtensions).audio
    }

    public static func audioDuration(of url: URL) async throws -> Double {
        let seconds = try await AVURLAsset(url: url).load(.duration).seconds
        return seconds.isFinite && seconds > 0 ? seconds : 0
    }

    /// Copies a file into the library (disambiguating audio filename collisions by content hash) or records its original path.
    private func place(
        _ source: URL,
        sha256: String,
        in directory: URL,
        relativePrefix: String?,
        copy: Bool
    ) throws -> FileLocation {
        guard copy else { return FileLocation(file: source.path, isReferenced: true) }
        let fm = FileManager.default
        let primary = directory.appendingPathComponent(source.lastPathComponent)

        let destination: URL
        if fm.fileExists(atPath: primary.path) {
            if (try? Hashing.sha256(of: primary)) == sha256 {
                destination = primary
            } else if relativePrefix != nil {
                let stem = source.deletingPathExtension().lastPathComponent
                let ext = source.pathExtension
                let uniqueName = ext.isEmpty
                    ? "\(stem)-\(sha256.prefix(8))"
                    : "\(stem)-\(sha256.prefix(8)).\(ext)"
                destination = directory.appendingPathComponent(uniqueName)
            } else {
                destination = primary
            }
        } else {
            destination = primary
        }

        let alreadyMatches = fm.fileExists(atPath: destination.path)
            && ((try? Hashing.sha256(of: destination)) == sha256)
        if !alreadyMatches {
            do {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
                try fm.copyItem(at: source, to: destination)
            } catch {
                throw ReadAlongError.ioFailed("Unable to copy \(source.lastPathComponent): \(error.localizedDescription)")
            }
        }

        let fileName = destination.lastPathComponent
        let relative = relativePrefix.map { "\($0)/\(fileName)" } ?? fileName
        return FileLocation(file: relative, isReferenced: false)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
