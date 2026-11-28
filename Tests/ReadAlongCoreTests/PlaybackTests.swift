import Testing
import Foundation
@testable import ReadAlongCore

@MainActor
private final class FakeEngine: AudioEngine {
    var isPlaying = false
    var position: Double = 0
    var duration: Double?
    var rate: Double = 1
    var loads: [URL] = []
    var seeks: [Double] = []
    var stopCount = 0
    var shouldFailLoad = false
    var onTick: (@MainActor (Double) -> Void)?
    var onPlayingChanged: (@MainActor (Bool) -> Void)?
    var onEnded: (@MainActor () -> Void)?

    func load(url: URL) async throws {
        if shouldFailLoad { throw ReadAlongError.fileNotFound(url.path) }
        loads.append(url)
        duration = 100
    }
    func setPlaying(_ playing: Bool) { isPlaying = playing }
    func seek(to seconds: Double) async {
        position = seconds
        seeks.append(seconds)
    }
    func stop() {
        stopCount += 1
        isPlaying = false
        position = 0
        duration = nil
    }

    func advance(to seconds: Double) { position = seconds; onTick?(seconds) }
}

private func track(_ id: String, _ number: Int, duration: Double = 100) -> AudioTrack {
    AudioTrack(
        id: id,
        location: FileLocation(file: "/lib/\(id).mp3", isReferenced: false),
        sha256: nil,
        track: number,
        section: "Leaders",
        title: "Title \(id)",
        durationSec: duration
    )
}

private func article(_ id: String, page: Int?, audio: String?, sec: Double = 0) -> Article {
    Article(
        id: id,
        title: "Article \(id)",
        section: "Leaders",
        pageStart: page,
        pageSource: page == nil ? nil : .contents,
        audioStart: audio.map { AudioAnchor(audioId: $0, sec: sec) },
        confirmedBy: .user
    )
}

/// Test issue: track `a` hosts two articles (`p5` at 0s, `p8` at 60s), `p15` has no audio, `c3` has no start page.
@MainActor
private func makeSession() -> (session: ReadingSession, engine: FakeEngine, manifest: Manifest) {
    let manifest = Manifest(
        id: "issue-t",
        title: "Sample Issue",
        pdf: PDFReference(location: FileLocation(file: "t.pdf", isReferenced: false), sha256: nil, pageCount: 40, hasTextLayer: true),
        audio: [track("a", 1), track("b", 2), track("c", 3), track("d", 4)],
        articles: [
            article("p5", page: 5, audio: "a"),
            article("p8", page: 8, audio: "a", sec: 60),
            article("p12", page: 12, audio: "b"),
            article("p15", page: 15, audio: nil),
            article("p20", page: 20, audio: "d"),
            article("c3", page: nil, audio: "c"),
        ]
    )
    let engine = FakeEngine()
    let player = PlaybackController(engine: engine)
    let session = ReadingSession(manifest: manifest, player: player) { URL(fileURLWithPath: "/lib/\($0.id).mp3") }
    return (session, engine, manifest)
}

private func settle() async {
    for _ in 0..<20 { await Task.yield() }
}

@Suite("Playback & Reading Session")
struct PlaybackTests {
    // MARK: - Playback Controller

    @Test("Reuses loaded audio file for intra-track jumps and reloads only on file changes")
    @MainActor
    func playerReusesLoadedFile() async {
        let engine = FakeEngine()
        let player = PlaybackController(engine: engine)
        await player.play(track("a", 1), at: URL(fileURLWithPath: "/a.mp3"), from: 0, autoplay: true)
        await player.play(track("a", 1), at: URL(fileURLWithPath: "/a.mp3"), from: 60, autoplay: true)
        #expect(engine.loads.count == 1)
        #expect(engine.seeks == [0, 60])
        await player.play(track("b", 2), at: URL(fileURLWithPath: "/b.mp3"), from: 0, autoplay: false)
        #expect(engine.loads.count == 2)
        #expect(player.isPlaying == false)
    }

    @Test("Skipping 10s clamps safely to file start and duration")
    @MainActor
    func playerSkipClampsToFile() async {
        let engine = FakeEngine()
        let player = PlaybackController(engine: engine)
        await player.play(track("a", 1, duration: 100), at: URL(fileURLWithPath: "/a.mp3"), from: 5, autoplay: false)
        await player.skip(by: -10)
        #expect(player.position == 0)
        await player.skip(by: 10)
        #expect(player.position == 10)
        await player.seek(to: 150)
        #expect(player.position == 100)
    }

    @Test("Toggling play at track end restarts from 0 seconds")
    @MainActor
    func playerRestartsAfterEnd() async {
        let engine = FakeEngine()
        let player = PlaybackController(engine: engine)
        await player.play(track("a", 1), at: URL(fileURLWithPath: "/a.mp3"), from: 0, autoplay: true)
        engine.advance(to: 100)
        engine.onEnded?()
        #expect(player.isPlaying == false)
        player.toggle()
        await settle()
        #expect(player.position == 0)
        #expect(player.isPlaying == true)
    }

    @Test("Playback rate clamps to allowed range and forwards to engine")
    @MainActor
    func playerAppliesRate() {
        let engine = FakeEngine()
        let player = PlaybackController(engine: engine, rate: 1.4)
        #expect(engine.rate == 1.4)
        player.rate = 0.7
        #expect(engine.rate == 0.7)
        player.rate = 9.0
        #expect(player.rate == 2.0)
        #expect(engine.rate == 2.0)
    }

    @Test("Engine load failure resets playback state and emits an error")
    @MainActor
    func playerHandlesEngineLoadErrorCleanly() async {
        let engine = FakeEngine()
        engine.shouldFailLoad = true
        let player = PlaybackController(engine: engine)
        var errors: [String] = []
        player.onError = { errors.append($0) }

        await player.play(track("a", 1), at: URL(fileURLWithPath: "/missing.mp3"), from: 0, autoplay: true)
        #expect(player.isPlaying == false)
        #expect(player.track == nil)
        #expect(errors.count == 1)
    }

    // MARK: - Synchronization Rules

    @Test("Turning pages never seeks audio or triggers circular scroll requests (LINK-01)", arguments: [false, true])
    @MainActor
    func pagingNeverSeeksAudio(fromView: Bool) async {
        let (session, engine, _) = makeSession()
        await session.player.play(track("b", 2), at: URL(fileURLWithPath: "/b.mp3"), from: 0, autoplay: true)
        let seeksBefore = engine.seeks.count
        var requested: [Int] = []
        session.onPageRequested = { requested.append($0) }

        if fromView {
            session.viewChangedPage(9)
            session.viewChangedPage(11)
            #expect(requested.isEmpty)
        } else {
            session.goToPage(9)
            session.goToPage(11)
            #expect(requested == [9, 11])
        }
        #expect(session.currentPage == 11)
        #expect(engine.seeks.count == seeksBefore)
        #expect(engine.isPlaying)
    }

    @Test("Page navigation stays strictly within 1...pageCount (READ-02)")
    @MainActor
    func pagingStaysInBounds() {
        let (session, _, _) = makeSession()
        var requested: [Int] = []
        session.onPageRequested = { requested.append($0) }
        session.goToPage(40)
        session.nextPage()
        session.goToPage(999)
        #expect(requested == [40])
        session.goToPage(1)
        session.previousPage()
        session.goToPage(0)
        #expect(requested == [40, 1])
        #expect(session.currentPage == 1)
    }

    @Test("Jumping to an article moves both page and audio while preserving play/pause state (LINK-03)", arguments: [false, true])
    @MainActor
    func jumpMovesPageAndAudio(playing: Bool) async {
        let (session, engine, manifest) = makeSession()
        await session.player.play(track("a", 1), at: URL(fileURLWithPath: "/a.mp3"), from: 0, autoplay: playing)
        var requested: [Int] = []
        session.onPageRequested = { requested.append($0) }

        session.jump(to: manifest.article(id: "p20")!)
        await settle()
        #expect(requested == [20])
        #expect(engine.loads.last?.path == "/lib/d.mp3")
        #expect(engine.position == 0)
        #expect(engine.isPlaying == playing)
    }

    @Test("Jumping to an article without a start page plays audio and displays ⌘P hint (LINK-06)")
    @MainActor
    func jumpWithoutPageOnlyMovesAudio() async {
        let (session, engine, manifest) = makeSession()
        var requested: [Int] = []
        session.onPageRequested = { requested.append($0) }
        session.jump(to: manifest.article(id: "c3")!)
        await settle()
        #expect(requested.isEmpty)
        #expect(engine.loads.last?.path == "/lib/c.mp3")
        #expect(session.hint?.text.contains("⌘P") == true)
    }

    @Test("Seeking or skipping audio never turns the PDF page (LINK-02)")
    @MainActor
    func seekingAudioKeepsPage() async {
        let (session, engine, _) = makeSession()
        await session.player.play(track("b", 2), at: URL(fileURLWithPath: "/b.mp3"), from: 0, autoplay: false)
        session.goToPage(12)
        var requested: [Int] = []
        session.onPageRequested = { requested.append($0) }
        session.skipAudio(by: 10)
        await settle()
        #expect(requested.isEmpty)
        #expect(engine.position == 10)
    }

    @Test("Toggle play on a fresh session loads current page's or first playable article")
    @MainActor
    func togglePlayStartsFromCurrentOrFirstArticle() async {
        let (session, engine, _) = makeSession()
        session.goToPage(13) // inside p12 (track b)
        session.togglePlay()
        await settle()
        #expect(engine.loads.last?.path == "/lib/b.mp3")
        #expect(engine.isPlaying)

        // Issue without audio tracks shows a helpful hint instead of flipping isPlaying.
        let pdfOnly = Manifest(
            id: "pdf-only",
            title: "PDF Only",
            pdf: PDFReference(location: FileLocation(file: "p.pdf", isReferenced: false), sha256: nil, pageCount: 10, hasTextLayer: true),
            articles: [Article(id: "c0", title: "Intro", pageStart: 2)]
        )
        let silentEngine = FakeEngine()
        let silentSession = ReadingSession(manifest: pdfOnly, player: PlaybackController(engine: silentEngine)) {
            URL(fileURLWithPath: $0.location.file)
        }
        #expect(silentSession.needsConfirmation == false)
        silentSession.togglePlay()
        #expect(silentSession.player.isPlaying == false)
        #expect(silentSession.hint?.text.contains("⌘O") == true)
    }

    @Test("Track completion advances to next article without turning page by default (AUD-07, LINK-04)")
    @MainActor
    func trackEndAdvancesWithoutPaging() async {
        let (session, engine, manifest) = makeSession()
        var requested: [Int] = []
        session.onPageRequested = { requested.append($0) }
        session.togglePlay()
        session.jump(to: manifest.article(id: "p8")!)
        await settle()
        #expect(requested == [8])
        #expect(engine.isPlaying)

        engine.onEnded?()
        await settle()
        #expect(session.audioArticle?.id == "p12")
        #expect(engine.loads.last?.path == "/lib/b.mp3")
        #expect(engine.position == 0)
        #expect(engine.isPlaying)
        #expect(requested == [8])
        #expect(session.hint?.text.contains("Now playing") == true)
    }

    @Test("Auto-turn page setting jumps page when playback advances to the next article")
    @MainActor
    func autoTurnPageOnArticleAdvance() async {
        let (session, engine, manifest) = makeSession()
        session.autoTurnPageOnArticleAdvance = true
        var requested: [Int] = []
        session.onPageRequested = { requested.append($0) }
        session.jump(to: manifest.article(id: "p8")!)
        await settle()
        session.player.setPlaying(true)

        engine.onEnded?()
        await settle()
        #expect(session.audioArticle?.id == "p12")
        #expect(requested.last == 12)
        #expect(session.currentPage == 12)
    }

    @Test("Stops cleanly at the final playable article without looping")
    @MainActor
    func trackEndStopsAtLastArticle() async {
        let (session, engine, manifest) = makeSession()
        session.jump(to: manifest.article(id: "c3")!)
        await settle()
        engine.onEnded?()
        await settle()
        #expect(session.audioArticle?.id == "c3")
        #expect(engine.isPlaying == false)
    }

    @Test("Crossing an intra-track anchor updates audioArticle and triggers off-page indicator")
    @MainActor
    func crossingAnchorSwitchesArticle() async {
        let (session, engine, manifest) = makeSession()
        var requested: [Int] = []
        session.onPageRequested = { requested.append($0) }
        session.jump(to: manifest.article(id: "p5")!)
        await settle()
        #expect(session.audioArticle?.id == "p5")

        engine.advance(to: 61)
        #expect(session.audioArticle?.id == "p8")
        #expect(requested == [5])
        #expect(session.isPageOutsideAudioArticle)
    }

    @Test("audioArticle selects the greatest anchor <= position even if page order differs")
    @MainActor
    func audioArticleResolvesMaxOffsetRegardlessOfPageOrder() async {
        let manifest = Manifest(
            id: "out-of-order",
            title: "Out of Order",
            pdf: PDFReference(location: FileLocation(file: "t.pdf", isReferenced: false), sha256: nil, pageCount: 20, hasTextLayer: true),
            audio: [track("a", 1, duration: 200)],
            articles: [
                article("early-page-late-audio", page: 5, audio: "a", sec: 60),
                article("late-page-early-audio", page: 10, audio: "a", sec: 0),
            ]
        )
        let engine = FakeEngine()
        let session = ReadingSession(manifest: manifest, player: PlaybackController(engine: engine)) {
            URL(fileURLWithPath: $0.location.file)
        }
        await session.player.play(track("a", 1, duration: 200), at: URL(fileURLWithPath: "/a.mp3"), from: 10, autoplay: false)
        #expect(session.audioArticle?.id == "late-page-early-audio")
        engine.advance(to: 65)
        #expect(session.audioArticle?.id == "early-page-late-audio")
    }

    @Test("Next/Previous article skips audio-less articles and hints at boundaries")
    @MainActor
    func steppingSkipsArticlesWithoutAudio() async {
        let (session, engine, manifest) = makeSession()
        var requested: [Int] = []
        session.onPageRequested = { requested.append($0) }

        session.jump(to: manifest.article(id: "p5")!)
        await settle()
        session.nextArticle()
        await settle()
        session.nextArticle()
        await settle()
        session.nextArticle()
        await settle()
        #expect(requested == [5, 8, 12, 20])
        session.nextArticle()
        await settle()
        #expect(requested == [5, 8, 12, 20])
        #expect(session.audioArticle?.id == "c3")
        session.nextArticle()
        #expect(session.hint?.text.contains("No later articles") == true)

        session.previousArticle()
        await settle()
        #expect(session.audioArticle?.id == "p20")
        #expect(engine.position == 0)
        #expect(requested.last == 20)
    }

    @Test("Return to playing article restores last viewed page inside that article without seeking audio (LINK-05)")
    @MainActor
    func returnToAudioArticle() async {
        let (session, engine, manifest) = makeSession()
        var requested: [Int] = []
        session.onPageRequested = { requested.append($0) }
        session.jump(to: manifest.article(id: "p12")!)
        await settle()
        let seeksBefore = engine.seeks.count

        session.viewChangedPage(14)
        session.viewChangedPage(30)
        #expect(session.isPageOutsideAudioArticle)

        session.returnToAudioArticle()
        #expect(requested.last == 14)
        #expect(engine.seeks.count == seeksBefore)
    }

    @Test("⌘P sets current page as start for active or explicit article and saves manifest (PAIR-04)")
    @MainActor
    func markCurrentPageAsStart() {
        let (session, _, manifest) = makeSession()
        var saved = 0
        session.onManifestEdited = { saved += 1 }
        session.goToPage(6)

        session.markCurrentPageAsStart()
        let edited = session.manifest.article(id: "p5")!
        #expect(edited.pageStart == 6 && edited.pageSource == .manual && edited.confirmedBy == .user)
        #expect(saved == 1)
        #expect(session.pageArticle?.id == "p5")

        // Explicit target variant (used by ArticleDrawer context menu).
        session.goToPage(22)
        session.markPageAsStart(for: manifest.article(id: "c3")!)
        #expect(session.manifest.article(id: "c3")?.pageStart == 22)
    }

    @Test("Restoring saved progress sets page and audio offset without autoplaying (READ-03, AUD-06)")
    @MainActor
    func restoreDoesNotAutoplay() async {
        let (session, engine, _) = makeSession()
        var requested: [Int] = []
        session.onPageRequested = { requested.append($0) }
        session.restore(from: ReadingProgress(issueID: "issue-t", page: 13, audioID: "b", audioSec: 44.5))
        await settle()
        #expect(requested == [13])
        #expect(engine.loads.first?.path == "/lib/b.mp3")
        #expect(engine.position == 44.5)
        #expect(engine.isPlaying == false)
    }

    @Test("Progress reporting fires immediately on page change and throttles periodic playback updates")
    @MainActor
    func progressReporting() async {
        let (session, engine, _) = makeSession()
        var reports: [ReadingProgress] = []
        session.onProgressChanged = { reports.append($0) }
        session.goToPage(7)
        #expect(reports.count == 1)
        #expect(reports[0].page == 7 && reports[0].audioID == nil)

        await session.player.play(track("a", 1), at: URL(fileURLWithPath: "/a.mp3"), from: 0, autoplay: true)
        await settle()
        let baseline = reports.count
        for second in stride(from: 1.0, through: 5.0, by: 0.25) { engine.advance(to: second) }
        #expect(reports.count - baseline <= 7)
        #expect(reports.dropFirst(baseline).allSatisfy { $0.audioID == "a" && $0.page == 7 })
        session.flushProgress()
        #expect(reports.last?.audioSec == 5)
    }

    // MARK: - Manifest Editing

    @Test("Unlinking moves audio back to unassigned and records releasedAudioIDs")
    @MainActor
    func unlinkReleasesAudio() {
        let (session, _, manifest) = makeSession()
        session.link(manifest.article(id: "p12")!, to: nil)
        let unlinked = session.manifest.article(id: "p12")!
        #expect(unlinked.audioStart == nil && unlinked.confirmedBy == .user)
        #expect(session.manifest.releasedAudioIDs == ["b"])
        let rebuilt = ManifestBuilder.build(
            entries: [],
            pageSource: .contents,
            audio: session.manifest.audio,
            existing: session.manifest.articles,
            releasedAudioIDs: session.manifest.releasedAudioIDs
        )
        #expect(rebuilt.articles.contains { $0.id == "a-b" && $0.audioStart?.audioId == "b" })
    }

    @Test("Linking audio onto another article detaches previous owner without marking released")
    @MainActor
    func linkMovesAudio() {
        let (session, _, manifest) = makeSession()
        session.link(manifest.article(id: "p15")!, to: manifest.track(id: "b"))
        #expect(session.manifest.article(id: "p15")?.audioStart?.audioId == "b")
        #expect(session.manifest.article(id: "p12")?.audioStart == nil)
        #expect(session.manifest.releasedAudioIDs.isEmpty)
    }

    @Test("Creates manual article at clamped page with unique ID (PAIR-05)")
    @MainActor
    func createArticleAtPage() {
        let (session, _, _) = makeSession()
        var saved = 0
        session.onManifestEdited = { saved += 1 }

        session.createArticle(title: "  ", atPage: 3)
        #expect(session.manifest.articles.count == 6 && saved == 0)

        session.createArticle(title: " New Article ", atPage: 3)
        let created = session.manifest.article(id: "n-1")
        #expect(created?.title == "New Article" && created?.pageStart == 3 && created?.pageSource == .manual)
        #expect(created?.confirmedBy == .user && created?.audioStart == nil)
        #expect(saved == 1)
        #expect(session.manifest.article(containingPage: 3)?.id == "n-1")

        session.createArticle(title: "Another Article", atPage: 999)
        #expect(session.manifest.article(id: "n-2")?.pageStart == 40)
    }

    @Test("Seeks audio without changing page and renames articles cleanly (LINK-02)")
    @MainActor
    func seekAudioAndRename() async {
        let (session, engine, manifest) = makeSession()
        var requested: [Int] = []
        session.onPageRequested = { requested.append($0) }
        await session.player.play(track("b", 2), at: URL(fileURLWithPath: "/b.mp3"), from: 0, autoplay: false)
        session.seekAudio(to: 9999)
        await settle()
        #expect(engine.position == 100)
        #expect(requested.isEmpty)

        let before = manifest.article(id: "p12")!
        session.renameArticle(before, to: "  ")
        #expect(session.manifest.article(id: "p12")?.title == before.title)
        session.renameArticle(before, to: " Renamed Article ")
        let renamed = session.manifest.article(id: "p12")!
        #expect(renamed.title == "Renamed Article" && renamed.audioStart == before.audioStart)
    }

    @Test("Editing page numbers, shifting page offsets, ignoring, and confirming articles")
    @MainActor
    func articleEditing() {
        let (session, _, manifest) = makeSession()
        session.setPage(manifest.article(id: "c3")!, to: 3)
        #expect(session.manifest.article(id: "c3")?.pageStart == 3)
        #expect(session.manifest.article(id: "c3")?.pageSource == .manual)

        session.shiftPages(by: 2)
        #expect(session.manifest.article(id: "c3")?.pageStart == 5)
        #expect(session.manifest.article(id: "p5")?.pageStart == 7)

        session.setIgnored(manifest.article(id: "p15")!, true)
        #expect(session.articles.contains { $0.id == "p15" } == false)

        var unconfirmed = manifest
        for index in unconfirmed.articles.indices { unconfirmed.articles[index].confirmedBy = .auto }
        let fresh = ReadingSession(manifest: unconfirmed, player: session.player) { URL(fileURLWithPath: $0.location.file) }
        #expect(fresh.needsConfirmation)
        fresh.confirm(fresh.manifest.articles[0])
        #expect(fresh.manifest.articles[0].confirmedBy == .user)
        fresh.confirmAll()
        #expect(fresh.needsConfirmation == false)

        session.stop()
    }
}
