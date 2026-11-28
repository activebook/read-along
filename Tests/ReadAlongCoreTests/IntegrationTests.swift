import Testing
import Foundation
@testable import ReadAlongCore

/// End-to-end integration tests driven by real issue samples passed via environment variables:
///
///     READALONG_SAMPLE_PDF="/path/to/issue.pdf" \
///     READALONG_SAMPLE_AUDIO="/path/to/audio-dir" \
///     READALONG_SAMPLE_SCANNED_PDF="/path/to/image-only.pdf" \
///     swift test --filter IntegrationTests
///
/// Sample files remain strictly read-only; imports run in reference mode into temporary directories.
@Suite("Real Sample Integration")
struct IntegrationTests {
    private func temporaryPaths() -> AppPaths {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("readalong-it-\(UUID().uuidString)", isDirectory: true)
        return AppPaths(
            libraryDirectory: root.appendingPathComponent("Library", isDirectory: true),
            applicationSupportDirectory: root.appendingPathComponent("State", isDirectory: true)
        )
    }

    @Test("Real PDF + audio: extraction, pairing, persistence, and rebuild", arguments: integrationSamples())
    func importIssue(sample: IntegrationSample) async throws {
        let paths = temporaryPaths()
        let importer = IssueImporter(paths: paths)
        let clock = ContinuousClock()

        let pdfStarted = clock.now
        let pdf = try await importer.importPDF(url: sample.pdfURL, copy: false)
        let pdfTime = pdfStarted.duration(to: clock.now)

        let audioStarted = clock.now
        let imported = try await importer.importAudio(
            directory: sample.audioURL,
            into: pdf.manifest,
            extraction: pdf.extraction,
            copy: false
        )
        let audioTime = audioStarted.duration(to: clock.now)

        let manifest = imported.manifest
        let byMethod = Dictionary(grouping: imported.pairing.pairs, by: \.method).mapValues(\.count)
        print("""

        -- Sample: \(sample.name) --
        PDF: \(manifest.pdf.pageCount) pages, textLayer=\(manifest.pdf.hasTextLayer), source=\(imported.extraction.source.map(String.init(describing:)) ?? "none"), contentsPages=\(manifest.contentsPages)
        Entries: \(imported.extraction.entries.count), sections: \(Set(imported.extraction.entries.compactMap(\.sectionTitle)).count)
        Audio: \(manifest.audio.count) tracks, total \(Int(manifest.audio.compactMap(\.durationSec).reduce(0, +)) / 60) min
        Pairing: \(imported.pairing.pairs.count) pairs \(byMethod), unmatchedEntries=\(imported.pairing.unmatchedEntryIndices.count), unassignedAudio=\(imported.pairing.unassignedAudioIDs.count)
        Articles: \(manifest.visibleArticles.count), needsConfirmation=\(manifest.visibleArticles.filter(\.needsConfirmation).count)
        Timing: PDF \(pdfTime), Audio \(audioTime)
        """)

        #expect(manifest.pdf.pageCount > 0)
        #expect(pdf.extraction.entries.count >= 20)
        #expect(manifest.audio.count >= 20)
        #expect(imported.pairing.pairs.count >= 20)
        #expect(manifest.visibleArticles.allSatisfy { ($0.pageStart.map { (1...manifest.pdf.pageCount).contains($0) } ?? true) })
        #expect(manifest.visibleArticles.allSatisfy { !$0.title.isEmpty })

        let audioOwners = manifest.visibleArticles.compactMap(\.audioStart?.audioId)
        #expect(Set(audioOwners).count == audioOwners.count)

        for group in manifest.sections {
            let paired = group.articles.compactMap { article -> (Int, Int)? in
                guard let page = article.pageStart,
                      let number = manifest.track(id: article.audioStart?.audioId ?? "")?.track
                else { return nil }
                return (page, number)
            }
            let pages = paired.map(\.0), numbers = paired.map(\.1)
            #expect(pages == pages.sorted(), "Section \(group.title ?? "?") page order mismatch: \(pages)")
            #expect(numbers == numbers.sorted(), "Section \(group.title ?? "?") track order mismatch: \(numbers)")
        }

        let library = LibraryStore(paths: paths)
        try library.saveManifest(manifest)
        let reloaded = try library.loadManifest(id: manifest.id)
        #expect(reloaded == manifest)

        var edited = manifest
        let index = edited.articles.firstIndex { $0.audioStart != nil && $0.pageStart != nil }!
        edited.articles[index].pageStart = 1
        edited.articles[index].pageSource = .manual
        edited.articles[index].confirmedBy = .user
        edited.articles[index].title = "Custom Edited Title"
        let rebuilt = ManifestBuilder.build(
            entries: imported.extraction.entries,
            pageSource: imported.extraction.source ?? .contents,
            audio: edited.audio,
            existing: edited.articles
        )
        let kept = rebuilt.articles.first { $0.title == "Custom Edited Title" }
        #expect(kept?.pageStart == 1 && kept?.audioStart?.audioId == edited.articles[index].audioStart?.audioId)
    }
}

private func integrationSamples() -> [IntegrationSample] {
    let environment = ProcessInfo.processInfo.environment
    guard let audio = environment["READALONG_SAMPLE_AUDIO"], !audio.isEmpty else { return [] }
    var samples: [IntegrationSample] = []
    if let pdf = environment["READALONG_SAMPLE_PDF"], !pdf.isEmpty {
        samples.append(IntegrationSample(name: "Text Layer", pdfURL: URL(fileURLWithPath: pdf), audioURL: URL(fileURLWithPath: audio)))
    }
    if let scanned = environment["READALONG_SAMPLE_SCANNED_PDF"], !scanned.isEmpty {
        samples.append(IntegrationSample(name: "Scanned (OCR)", pdfURL: URL(fileURLWithPath: scanned), audioURL: URL(fileURLWithPath: audio)))
    }
    return samples
}

struct IntegrationSample: Sendable {
    var name: String
    var pdfURL: URL
    var audioURL: URL
}
