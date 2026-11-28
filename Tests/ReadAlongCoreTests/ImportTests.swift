import Testing
import Foundation
import CoreGraphics
import CoreText
import os
@testable import ReadAlongCore

/// Covers the full import pipeline using dynamically generated PDF and WAV fixtures.
@Suite("Import Pipeline")
struct ImportTests {
    private var scratch: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("readalong-import-\(UUID().uuidString)", isDirectory: true)
    }

    private func makePaths(_ root: URL) -> AppPaths {
        AppPaths(
            libraryDirectory: root.appendingPathComponent("Library", isDirectory: true),
            applicationSupportDirectory: root.appendingPathComponent("State", isDirectory: true)
        )
    }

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

    // MARK: - PDF Import

    @Test("Imports PDF with contents page, copies into library, and caches extraction")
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
        #expect(result.manifest.articles.count == ImportFixtures.entryDescriptors.count)

        #expect(result.manifest.pdf.location.isReferenced == false)
        #expect(result.manifest.pdf.location.file == pdf.lastPathComponent)
        #expect(FileManager.default.fileExists(atPath: LibraryStore(paths: paths).pdfURL(result.manifest).path))
        #expect(LibraryStore(paths: paths).loadContents(id: result.manifest.id) == result.extraction)
        #expect(FileManager.default.fileExists(atPath: pdf.path))
    }

    @Test("Supports both Copy and Reference import modes", arguments: [true, false])
    func importPDFReferenceMode(copy: Bool) async throws {
        let root = scratch
        let pdf = try writeContentsPDF(in: root)
        let result = try await IssueImporter(paths: makePaths(root)).importPDF(url: pdf, copy: copy)
        #expect(result.manifest.pdf.location.isReferenced == !copy)
        #expect(result.manifest.pdf.location.file == (copy ? pdf.lastPathComponent : pdf.path))
    }

    @Test(
        "Cancelling import at any stage leaves no partial files in the library",
        arguments: [
            ImportStage.readingPDF.rawValue,
            ImportStage.analyzingPDF.rawValue,
            ImportStage.extractingContents.rawValue,
        ]
    )
    func cancelledImportLeavesNothing(stageToCancel: String) async throws {
        let root = scratch
        let pdf = try writeImageOnlyPDF(in: root)
        let paths = makePaths(root)

        await #expect(throws: CancellationError.self) {
            try await IssueImporter(paths: paths).importPDF(url: pdf, copy: true, progress: { progress in
                if progress.stage == stageToCancel { withUnsafeCurrentTask { $0?.cancel() } }
            })
        }
        #expect(issueDirectories(paths).isEmpty)
    }

    @Test("Re-importing the same PDF merges into the existing issue and preserves user edits")
    func reimportKeepsExistingData() async throws {
        let root = scratch
        let pdf = try writeContentsPDF(in: root)
        let paths = makePaths(root)
        let library = LibraryStore(paths: paths)
        let importer = IssueImporter(paths: paths)

        let first = try await importer.importPDF(url: pdf, copy: true)
        let audio = try writeAudio(in: root, names: ImportFixtures.audioNames)
        let withAudio = try await importer.importAudio(
            files: audio,
            into: first.manifest,
            extraction: first.extraction,
            copy: true
        )

        var edited = withAudio.manifest
        edited.title = "Custom Issue Title"
        let index = try #require(edited.articles.firstIndex { $0.audioStart != nil })
        edited.articles[index].confirmedBy = .user
        try library.saveManifest(edited)

        let second = try await importer.importPDF(url: pdf, copy: true)
        #expect(second.manifest.id == edited.id)
        #expect(second.manifest.title == "Custom Issue Title")
        #expect(second.manifest.articles == edited.articles)
        #expect(second.manifest.audio == edited.audio)

        let renamed = try await importer.importPDF(url: pdf, copy: true, title: "Override Title")
        #expect(renamed.manifest.title == "Override Title")
        #expect(renamed.manifest.articles == edited.articles)
    }

    @Test("Reuses cached contents extraction on subsequent imports of the same PDF")
    func secondImportSkipsExtraction() async throws {
        let root = scratch
        let pdf = try writeContentsPDF(in: root)
        let importer = IssueImporter(paths: makePaths(root))

        let first = try await importer.importPDF(url: pdf, copy: false)
        let stages = StageLog()
        let second = try await importer.importPDF(url: pdf, copy: false, progress: { stages.record($0.stage) })

        #expect(second.extraction == first.extraction)
        #expect(!stages.all.isEmpty)
        #expect(!stages.all.contains(ImportStage.extractingContents.rawValue))
    }

    @Test("Skipped OCR recognition is never cached so future imports prompt again")
    func skippedRecognitionIsNotCached() async throws {
        let root = scratch
        let pdf = try writeImageOnlyPDF(in: root)
        let paths = makePaths(root)

        let skipped = try await IssueImporter(paths: paths).importPDF(url: pdf, copy: false, skipRecognition: { true })
        #expect(skipped.extraction.source == nil)
        #expect(skipped.manifest.articles.isEmpty)
        #expect(LibraryStore(paths: paths).loadContents(id: skipped.manifest.id) == nil)

        let asked = StageLog()
        let again = try await IssueImporter(paths: paths).importPDF(
            url: pdf,
            copy: false,
            skipRecognition: { asked.record("asked"); return true }
        )
        #expect(asked.all.contains("asked"))
        #expect(again.manifest.id == skipped.manifest.id)
    }

    // MARK: - Audio Import

    @Test("Imports audio tracks, reads durations, deduplicates identical content, and pairs by title")
    func importAudioFiles() async throws {
        let root = scratch
        let pdf = try writeContentsPDF(in: root)
        let paths = makePaths(root)
        let importer = IssueImporter(paths: paths)
        let first = try await importer.importPDF(url: pdf, copy: true)
        let files = try writeAudio(in: root, names: ImportFixtures.audioNames)

        let imported = try await importer.importAudio(
            files: files,
            into: first.manifest,
            extraction: first.extraction,
            copy: true
        )

        #expect(imported.manifest.audio.count == files.count)
        #expect(imported.manifest.audio.allSatisfy { ($0.durationSec ?? 0) > 0.5 })
        #expect(imported.manifest.audio.map(\.track) == [1, 2])
        #expect(imported.manifest.audio.allSatisfy { !$0.location.isReferenced && $0.location.file.hasPrefix("audio/") })
        #expect(imported.pairing.pairs.count == files.count)
        for article in imported.manifest.articles {
            guard let anchor = article.audioStart else { continue }
            #expect(article.pairingMethod == .title)
            #expect(imported.manifest.track(id: anchor.audioId)?.title == article.title)
        }
        #expect(imported.manifest.articles.count == ImportFixtures.entryDescriptors.count)

        let again = try await importer.importAudio(
            files: files,
            into: imported.manifest,
            extraction: first.extraction,
            copy: true
        )
        #expect(again.manifest.audio == imported.manifest.audio)
        let stored = try FileManager.default.contentsOfDirectory(
            at: paths.issueDirectory(imported.manifest.id).appendingPathComponent(IssueImporter.audioDirectoryName),
            includingPropertiesForKeys: nil
        )
        #expect(stored.count == files.count)
    }

    @Test("Disambiguates colliding audio filenames from different folders when contents differ")
    func importAudioDisambiguatesCollidingFilenames() async throws {
        let root = scratch
        let pdf = try writeContentsPDF(in: root)
        let paths = makePaths(root)
        let importer = IssueImporter(paths: paths)
        let first = try await importer.importPDF(url: pdf, copy: true)

        let part1 = root.appendingPathComponent("part1", isDirectory: true)
        let part2 = root.appendingPathComponent("part2", isDirectory: true)
        try FileManager.default.createDirectory(at: part1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: part2, withIntermediateDirectories: true)

        let file1 = part1.appendingPathComponent("001 Leaders - SameName.wav")
        let file2 = part2.appendingPathComponent("001 Leaders - SameName.wav")
        // Same byte length (1 second WAV), different audio waveform samples -> distinct SHA-256.
        try Data.wav(seconds: 1, seed: 0).write(to: file1)
        try Data.wav(seconds: 1, seed: 7).write(to: file2)

        let imported = try await importer.importAudio(
            files: [file1, file2],
            into: first.manifest,
            extraction: first.extraction,
            copy: true
        )
        #expect(imported.manifest.audio.count == 2)
        let storedPaths = imported.manifest.audio.map(\.location.file)
        #expect(Set(storedPaths).count == 2)
    }

    @Test("Audio-only second step uses cached contents without re-reading PDF")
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

    @Test("Manual contents extraction parses user-specified pages")
    func extractContentsFromExplicitPages() async throws {
        let root = scratch
        let pages: [[String]] = [
            ["Cover Page"],
            ["Preface text that has plenty of characters for text layer detection."],
            ["Leaders", "4 How to fix the world economy"],
            ["Body page 4"],
        ]
        let pdf = root.appendingPathComponent("NoKeyword.pdf")
        try writePDF(at: pdf, pages: pages)
        let paths = makePaths(root)
        let library = LibraryStore(paths: paths)
        let importer = IssueImporter(paths: paths)

        // Initial import finds no "Contents" heading keyword.
        let initial = try await importer.importPDF(url: pdf, copy: true)
        #expect(initial.manifest.articles.isEmpty)
        try library.saveManifest(initial.manifest)

        // Manual extraction on page 3 recovers the article cleanly.
        let extracted = try await importer.extractContents(pages: [3], for: initial.manifest)
        #expect(extracted.manifest.contentsPages == [3])
        #expect(extracted.manifest.articles.map(\.title) == ["How to fix the world economy"])
        #expect(extracted.manifest.articles.map(\.pageStart) == [4])
    }

    @Test("Detects modified referenced PDFs, backs up manifest, and preserves user-confirmed edits")
    func verifyIntegrityAndReconcileChangedPDF() async throws {
        let root = scratch
        let pdf = try writeContentsPDF(in: root)
        let paths = makePaths(root)
        let library = LibraryStore(paths: paths)
        let importer = IssueImporter(paths: paths)

        var imported = try await importer.importPDF(url: pdf, copy: false).manifest
        let firstID = imported.articles[0].id
        imported.articles[0].title = "Pinned User Title"
        imported.articles[0].confirmedBy = .user
        try library.saveManifest(imported)

        let cleanReport = await importer.verifyIntegrity(of: imported)
        #expect(!cleanReport.hasIssues)

        // Mutate the referenced PDF on disk by adding another contents entry and page.
        var updatedPages = ImportFixtures.contentsPDF
        updatedPages[0].append("10 Newly added article")
        updatedPages.append(["Extra page"])
        try writePDF(at: pdf, pages: updatedPages)

        let dirtyReport = await importer.verifyIntegrity(of: imported)
        #expect(dirtyReport.pdfChanged)
        #expect(!dirtyReport.pdfMissing)

        let reconciled = try await importer.reconcileChangedPDF(of: imported)
        #expect(FileManager.default.fileExists(atPath: library.manifestBackupURL(imported.id).path))
        #expect(reconciled.manifest.pdf.pageCount == updatedPages.count)
        #expect(reconciled.manifest.article(id: firstID)?.title == "Pinned User Title")
        #expect(reconciled.manifest.articles.contains { $0.descriptor == "Newly added article" })
    }

    @Test("Importing from an empty audio folder throws without creating an issue directory")
    func emptyAudioDirectoryFails() async throws {
        let root = scratch
        let empty = root.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let manifest = Manifest(
            id: "issue-x",
            title: "x",
            pdf: PDFReference(
                location: FileLocation(file: "x.pdf", isReferenced: true),
                sha256: nil,
                pageCount: 10,
                hasTextLayer: true
            )
        )
        await #expect(throws: ReadAlongError.self) {
            try await IssueImporter(paths: makePaths(root)).importAudio(
                directory: empty,
                into: manifest,
                extraction: nil,
                copy: true
            )
        }
        #expect(issueDirectories(makePaths(root)).isEmpty)
    }

    @Test("ImportCandidates expands folders, skips hidden files/bundles, respects depth, and deduplicates")
    func scanDroppedItems() throws {
        let root = scratch
        let drop = root.appendingPathComponent("Drop", isDirectory: true)
        let fm = FileManager.default
        for folder in ["audio", "App.app", "deep/a/b/c/d/e", ".secret"] {
            try fm.createDirectory(at: drop.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        @discardableResult func touch(_ relativePath: String) throws -> URL {
            let url = drop.appendingPathComponent(relativePath)
            try Data().write(to: url)
            return url
        }
        let pdf = try touch("issue.pdf")
        let mp3 = try touch("audio/001 Leaders - Title.mp3")
        try touch("notes.txt")
        try touch(".hidden.pdf")
        try touch(".secret/x.mp3")
        try touch("App.app/inside.pdf")
        try touch("deep/a/b/c/d/e/too-deep.mp3")

        let candidates = ImportCandidates.scanSynchronously([drop, pdf], audioExtensions: ["mp3", "wav"])
        func real(_ urls: [URL]) -> [String] { urls.map { $0.resolvingSymlinksInPath().path } }
        #expect(real(candidates.pdfs) == real([pdf]))
        #expect(real(candidates.audio) == real([mp3]))
        #expect(candidates.unsupported.map(\.lastPathComponent) == ["App.app", "notes.txt"])
        #expect(candidates.isEmpty == false)

        let nothing = ImportCandidates.scanSynchronously([], audioExtensions: ["mp3"])
        #expect(nothing.isEmpty)
    }
}

// MARK: - Synthetic Fixtures

private enum ImportFixtures {
    static let entryDescriptors = ["How to fix the world economy", "Ukraine's long fight", "The coming jobs shock"]

    static var contentsPDF: [[String]] {
        [[
            "Contents",
            "Leaders",
            "5 How to fix the world economy",
            "6 Ukraine's long fight",
            "Briefing",
            "9 The coming jobs shock",
            "Subscribe today and save on your annual subscription",
        ]] + Array(repeating: ["The quick brown fox jumps over the lazy dog again and again."], count: 10)
    }

    static let imageOnlyPDF: [[String]] = [[], []]

    static let audioNames = [
        "001 Leaders - How to fix the world economy-0123456789abcdef0123456789abcdef.wav",
        "002 Briefing - The coming jobs shock-1123456789abcdef0123456789abcdef.wav",
    ]
}

private final class StageLog: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: Set<String>())
    func record(_ stage: String) { _ = lock.withLock { $0.insert(stage) } }
    var all: Set<String> { lock.withLock { $0 } }
}

private enum FixtureError: Error { case cannotWrite }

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
            let attributed = NSAttributedString(
                string: line,
                attributes: [kCTFontAttributeName as NSAttributedString.Key: font]
            )
            context.textPosition = CGPoint(x: 40, y: 740 - Double(row) * 16)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
        }
        context.endPDFPage()
    }
    context.closePDF()
}

private func writeAudio(in root: URL, names: [String]) throws -> [URL] {
    let directory = root.appendingPathComponent("audio", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return try names.enumerated().map { index, name in
        let url = directory.appendingPathComponent(name)
        try Data.wav(seconds: index + 1, seed: index).write(to: url)
        return url
    }
}

private extension Data {
    static func wav(seconds: Int, seed: Int = 0) -> Data {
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
        for index in 0..<samples { append(Int16(truncatingIfNeeded: (Int(index) + seed) & 0xFF)) }
        return data
    }
}
