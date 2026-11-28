import Testing
import Foundation
@testable import ReadAlongCore

private let tracks = [
    AudioTrack(
        id: "a7",
        location: FileLocation(file: "audio/007.mp3", isReferenced: false),
        sha256: nil,
        track: 7,
        section: "Leaders",
        title: "Fireworks",
        durationSec: 100
    ),
    AudioTrack(
        id: "a9",
        location: FileLocation(file: "audio/009.mp3", isReferenced: false),
        sha256: nil,
        track: 9,
        section: "Leaders",
        title: "Turkey and Israel",
        durationSec: 200
    ),
]

private func makeManifest() -> Manifest {
    Manifest(
        id: "issue-test",
        title: "Sample Issue",
        createdAt: Date(timeIntervalSince1970: 1_700_000_000.25),
        modifiedAt: Date(timeIntervalSince1970: 1_700_000_001.5),
        pdf: PDFReference(
            location: FileLocation(file: "x.pdf", isReferenced: false),
            sha256: "abc",
            pageCount: 92,
            hasTextLayer: true
        ),
        contentsPages: [3, 4],
        audio: tracks.reversed(),
        articles: [
            Article(
                id: "c1",
                title: "Turkey and Israel",
                section: "Leaders",
                pageStart: 9,
                pageSource: .contents,
                audioStart: AudioAnchor(audioId: "a9", sec: 0),
                confirmedBy: .auto
            ),
            Article(
                id: "c0",
                title: "Fireworks",
                section: "Leaders",
                pageStart: 7,
                pageSource: .contents,
                audioStart: AudioAnchor(audioId: "a7", sec: 0),
                confirmedBy: .auto
            ),
            Article(id: "c2", title: "Advertisement", pageStart: 6, isIgnored: true),
            Article(id: "a68", title: "068", audioStart: AudioAnchor(audioId: "a68", sec: 0)),
        ]
    )
}

@Suite("Models & Storage")
struct ModelTests {
    @Test("Reading order sorts by page first, trailing page-less items in audio order, and hides ignored items")
    func manifestOrdering() {
        let manifest = makeManifest()
        #expect(manifest.orderedArticles.map(\.id) == ["c2", "c0", "c1", "a68"])
        #expect(manifest.visibleArticles.map(\.id) == ["c0", "c1", "a68"])
        #expect(manifest.orderedAudio.map(\.id) == ["a7", "a9"])
    }

    @Test("Page and audio end bounds are derived from subsequent visible articles")
    func manifestRanges() {
        let manifest = makeManifest()
        let fireworks = manifest.article(id: "c0")!
        let turkey = manifest.article(id: "c1")!
        #expect(manifest.pageEnd(of: fireworks) == 8)
        #expect(manifest.pageEnd(of: turkey) == 92)
        #expect(manifest.audioEnd(of: fireworks) == AudioAnchor(audioId: "a7", sec: 100))
        #expect(manifest.audioEnd(of: turkey) == AudioAnchor(audioId: "a9", sec: 200))
        #expect(manifest.pageEnd(of: manifest.article(id: "a68")!) == nil)
        #expect(manifest.article(containingPage: 8)?.id == "c0")
        #expect(manifest.article(containingPage: 60)?.id == "c1")
        #expect(manifest.article(containingPage: 5) == nil)
    }

    @Test("Ignored articles do not truncate page or audio ranges of active articles")
    func ignoredArticlesDoNotTruncateRanges() {
        var manifest = makeManifest()
        manifest.articles.append(Article(
            id: "ignored-mid",
            title: "Ignored Insert",
            pageStart: 8,
            audioStart: AudioAnchor(audioId: "a9", sec: 50),
            isIgnored: true
        ))
        let fireworks = manifest.article(id: "c0")!
        let turkey = manifest.article(id: "c1")!
        #expect(manifest.pageEnd(of: fireworks) == 8)
        #expect(manifest.article(containingPage: 8)?.id == "c0")
        #expect(manifest.audioEnd(of: turkey) == AudioAnchor(audioId: "a9", sec: 200))
        #expect(manifest.pageEnd(of: manifest.article(id: "ignored-mid")!) == nil)
    }

    @Test("Out-of-bounds pageStart clamps safely without trapping")
    func pageEndClampsOutOfRangeStart() {
        var manifest = makeManifest()
        manifest.articles.append(Article(id: "over", title: "Overflow", pageStart: 120))
        let over = manifest.article(id: "over")!
        #expect(manifest.pageEnd(of: over) == 120)
        #expect(manifest.article(containingPage: 120)?.id == "over")
    }

    @Test("Two articles sharing an audio track derive the first end bound from the second start")
    func manifestAudioRangeSharedFile() {
        var manifest = makeManifest()
        manifest.articles.append(Article(
            id: "c3",
            title: "Second Segment",
            pageStart: 20,
            audioStart: AudioAnchor(audioId: "a9", sec: 120)
        ))
        #expect(manifest.audioEnd(of: manifest.article(id: "c1")!) == AudioAnchor(audioId: "a9", sec: 120))
        #expect(manifest.audioEnd(of: manifest.article(id: "c3")!) == AudioAnchor(audioId: "a9", sec: 200))
    }

    @Test("Articles group cleanly by section preserving appearance order")
    func manifestSections() {
        let groups = makeManifest().sections
        #expect(groups.map(\.title) == ["Leaders", nil])
        #expect(groups[0].articles.map(\.id) == ["c0", "c1"])
    }

    @Test("Manifest round-trips cleanly with schemaVersion 1")
    func manifestCodableRoundTrip() throws {
        let manifest = makeManifest()
        let data = try FileStore.makeEncoder().encode(manifest)
        let decoded = try FileStore.makeDecoder().decode(Manifest.self, from: data)
        #expect(decoded == manifest)
        #expect(decoded.schemaVersion == 1)
        #expect(decoded.visibleArticles.count == 3)
    }

    @Test("Partial Settings JSON decodes gracefully with default fallbacks")
    func settingsDecodesPartialJSON() throws {
        let json = Data(#"{"playbackRate": 1.25}"#.utf8)
        let decoded = try FileStore.makeDecoder().decode(Settings.self, from: json)
        #expect(decoded.playbackRate == 1.25)
        #expect(decoded.copyOnImport == true)
        #expect(decoded.autoHideBar == true)
        #expect(decoded.autoTurnPage == false)
        #expect(decoded.contentsKeywords == Settings.defaultContentsKeywords)
    }

    @Test("AppStateStore round-trips state and falls back to defaults when missing")
    func appStateStore() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ra-state-\(UUID().uuidString)")
        let paths = AppPaths(
            libraryDirectory: root.appendingPathComponent("lib"),
            applicationSupportDirectory: root.appendingPathComponent("state")
        )
        let store = AppStateStore(paths: paths)
        #expect(store.load() == AppState())

        var state = AppState(recentIssueID: "issue-1", settings: Settings())
        state.settings.playbackRate = 1.5
        state.progress["issue-1"] = ReadingProgress(
            issueID: "issue-1",
            page: 12,
            audioID: "a7",
            audioSec: 33,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000.25)
        )
        try store.save(state)
        #expect(store.load() == state)
    }

    @Test("AppStateStore backs up corrupted state.json instead of overwriting silently")
    func appStateStoreBacksUpCorruptedJSON() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ra-corrupt-\(UUID().uuidString)")
        let paths = AppPaths(
            libraryDirectory: root.appendingPathComponent("lib"),
            applicationSupportDirectory: root.appendingPathComponent("state")
        )
        let rawCorrupt = Data("{ not valid json".utf8)
        try FileStore.writeData(rawCorrupt, to: paths.stateFile)

        let store = AppStateStore(paths: paths)
        let result = store.loadWithDiagnostics()
        #expect(result.state == AppState())
        #expect(result.warning != nil)
        let backupURL = paths.applicationSupportDirectory.appendingPathComponent(AppStateStore.corruptedBackupName)
        #expect(try Data(contentsOf: backupURL) == rawCorrupt)
    }

    @Test("LibraryStore lists valid issues, resolves referenced paths, and safely deletes issues")
    func libraryStore() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ra-lib-\(UUID().uuidString)")
        let externalPDF = root.appendingPathComponent("external.pdf")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("pdf".utf8).write(to: externalPDF)

        let paths = AppPaths(
            libraryDirectory: root.appendingPathComponent("library"),
            applicationSupportDirectory: root.appendingPathComponent("state")
        )
        let library = LibraryStore(paths: paths)
        try FileManager.default.createDirectory(at: paths.issueDirectory("not-an-issue"), withIntermediateDirectories: true)
        #expect(library.issueIDs().isEmpty)

        var manifest = makeManifest()
        manifest.pdf.location = FileLocation(file: externalPDF.path, isReferenced: true)
        try library.saveManifest(manifest)
        #expect(library.issueIDs() == ["issue-test"])
        #expect(library.summaries().first?.articleCount == 3)
        #expect(library.pdfURL(manifest).path == externalPDF.path)
        #expect(library.audioURL(tracks[0], in: manifest.id).path.hasSuffix("/issue-test/audio/007.mp3"))
        let loaded = try library.loadManifest(id: "issue-test")
        #expect(loaded == manifest)

        // Path traversal is strictly rejected.
        #expect(throws: ReadAlongError.self) {
            try library.deleteIssue(id: "../library")
        }
        #expect(throws: ReadAlongError.self) {
            try library.deleteIssue(id: "a/b")
        }

        // Deleting a referenced issue removes its library folder while preserving external files.
        try library.deleteIssue(id: "issue-test")
        #expect(library.issueIDs().isEmpty)
        #expect(FileManager.default.fileExists(atPath: externalPDF.path))
    }

    @Test("Time formatting renders m:ss, h:mm:ss, and handles invalid inputs")
    func timeFormat() {
        #expect(TimeFormat.clock(0) == "0:00")
        #expect(TimeFormat.clock(59.9) == "0:59")
        #expect(TimeFormat.clock(1412) == "23:32")
        #expect(TimeFormat.clock(3661) == "1:01:01")
        #expect(TimeFormat.clock(.nan) == "0:00")
    }

    @Test("Timestamps use millisecond precision so persisted dates round-trip identically")
    func timestampIsMillisecondPrecision() throws {
        let precise = Date(timeIntervalSince1970: 1_700_000_000.123456)
        #expect(Timestamp.now(precise).timeIntervalSince1970 == 1_700_000_000.123)

        var manifest = makeManifest()
        manifest.createdAt = Timestamp.now(precise)
        manifest.modifiedAt = Timestamp.now()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ra-ts-\(UUID().uuidString)")
        let library = LibraryStore(paths: AppPaths(
            libraryDirectory: root,
            applicationSupportDirectory: root.appendingPathComponent("state")
        ))
        try library.saveManifest(manifest)
        #expect(try library.loadManifest(id: manifest.id) == manifest)
    }

    @Test("Derived Manifest index stays coherent across mutations and answers 2,000 queries in under 200ms")
    func manifestDerivedIndexCoherenceAndPerformance() {
        let trackList = (1...85).map { idx in
            AudioTrack(
                id: "t-\(idx)",
                location: FileLocation(file: "audio/\(idx) Section \(idx % 12) - Track \(idx).mp3", isReferenced: false),
                sha256: nil,
                track: idx,
                section: "Section \(idx % 12)",
                title: "Track \(idx)",
                durationSec: 180
            )
        }
        let articleList = (1...90).map { idx in
            Article(
                id: "art-\(idx)",
                title: "Article \(idx)",
                section: "Section \(idx % 12)",
                pageStart: idx + 5,
                pageSource: .contents,
                audioStart: idx <= 85 ? AudioAnchor(audioId: "t-\(idx)", sec: 0) : nil
            )
        }
        var manifest = Manifest(
            id: "bench",
            title: "Benchmark Issue",
            pdf: PDFReference(location: FileLocation(file: "bench.pdf", isReferenced: false), sha256: nil, pageCount: 120, hasTextLayer: true),
            audio: trackList.reversed(),
            articles: articleList.reversed()
        )

        // Mutate articles, audio, and pdf in place and verify index coherence.
        if let idx = manifest.articles.firstIndex(where: { $0.id == "art-10" }) {
            manifest.articles[idx].isIgnored = true
        }
        #expect(manifest.article(containingPage: 15)?.id == "art-9")
        #expect(manifest.pageEnd(of: manifest.article(id: "art-9")!) == 15)

        if let idx = manifest.articles.firstIndex(where: { $0.id == "art-9" }) {
            manifest.articles[idx].pageStart = 2
        }
        #expect(manifest.article(containingPage: 2)?.id == "art-9")
        #expect(manifest.pageEnd(of: manifest.article(id: "art-9")!) == 5)
        #expect(manifest.article(containingPage: 14)?.id == "art-8")

        manifest.pdf.pageCount = 150
        #expect(manifest.pageEnd(of: manifest.article(id: "art-90")!) == 150)

        let lastArticle = manifest.article(id: "art-90")!
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for round in 0..<2_000 {
                let page = (round % 120) + 1
                _ = manifest.article(containingPage: page)
                _ = manifest.sections
                _ = manifest.pageEnd(of: lastArticle)
                _ = manifest.track(id: "t-\((round % 85) + 1)")
            }
        }
        #expect(elapsed < .milliseconds(200), "Expected < 200ms, got \(elapsed)")
    }
}
