import Testing
import Foundation
@testable import ReadAlongCore

/// 假的播放引擎：只记录“被要求做什么”，不真的出声
@MainActor
private final class FakeEngine: AudioEngine {
    var isPlaying = false
    var position: Double = 0
    var duration: Double?
    var rate: Double = 1
    var loads: [URL] = []
    var seeks: [Double] = []
    var onTick: (@MainActor (Double) -> Void)?
    var onPlayingChanged: (@MainActor (Bool) -> Void)?
    var onEnded: (@MainActor () -> Void)?

    func load(url: URL) async throws {
        loads.append(url)
        duration = 100
    }
    func setPlaying(_ playing: Bool) { isPlaying = playing }
    func seek(to seconds: Double) async {
        position = seconds
        seeks.append(seconds)
    }

    /// 模拟播放推进到某一秒
    func advance(to seconds: Double) { position = seconds; onTick?(seconds) }
}

private func track(_ id: String, _ number: Int, duration: Double = 100) -> AudioTrack {
    AudioTrack(id: id, location: FileLocation(file: "/lib/\(id).mp3", isReferenced: false), sha256: nil,
               track: number, section: "Leaders", title: "标题 \(id)", durationSec: duration)
}

private func article(_ id: String, page: Int?, audio: String?, sec: Double = 0) -> Article {
    Article(id: id, title: "篇目 \(id)", section: "Leaders", pageStart: page, pageSource: page == nil ? nil : .contents,
            audioStart: audio.map { AudioAnchor(audioId: $0, sec: sec) }, confirmedBy: .user)
}

/// 测试用读物。文件 a 里有两篇（0 秒起、60 秒起）；p15 是没有音频的纯页面篇目；c3 没有页起点。
/// 按页排序的篇目顺序：p5、p8、p12、p15、p20、c3（c3 没有页，排在最后）。
@MainActor
private func makeSession() -> (session: ReadingSession, engine: FakeEngine, manifest: Manifest) {
    let manifest = Manifest(
        id: "issue-t", title: "测试读物",
        pdf: PDFReference(location: FileLocation(file: "t.pdf", isReferenced: false), sha256: nil, pageCount: 40, hasTextLayer: true),
        audio: [track("a", 1), track("b", 2), track("c", 3), track("d", 4)],
        articles: [
            article("p5", page: 5, audio: "a"),
            article("p8", page: 8, audio: "a", sec: 60),
            article("p12", page: 12, audio: "b"),
            article("p15", page: 15, audio: nil),
            article("p20", page: 20, audio: "d"),
            article("c3", page: nil, audio: "c"),
        ])
    let engine = FakeEngine()
    let player = PlaybackController(engine: engine)
    let session = ReadingSession(manifest: manifest, player: player) { URL(fileURLWithPath: "/lib/\($0.id).mp3") }
    return (session, engine, manifest)
}

/// 会话里的音频操作是异步发出的，等它们落地
private func settle() async {
    for _ in 0..<20 { await Task.yield() }
}

// MARK: - 播放控制

@Test("同一个文件只换位置不重新加载，换文件才加载")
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

@Test("前进 / 后退 10 秒停在文件边界上")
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

@Test("播到底再按播放，从头开始")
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

@Test("倍速交给引擎")
@MainActor
func playerAppliesRate() {
    let engine = FakeEngine()
    let player = PlaybackController(engine: engine, rate: 1.4)
    #expect(engine.rate == 1.4)
    player.rate = 0.7
    #expect(engine.rate == 0.7)
}

// MARK: - 联动

@Test("翻页不动音频；页面视图报告的页码不触发回滚（LINK-01）", arguments: [false, true])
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
        // 页面视图自己滚过去的不该再被要求滚一次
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

@Test("首末页不越界（READ-02）")
@MainActor
func pagingStaysInBounds() {
    let (session, _, _) = makeSession()
    var requested: [Int] = []
    session.onPageRequested = { requested.append($0) }
    session.goToPage(40)
    session.nextPage()       // 已经是最后一页：什么都不发生
    session.goToPage(999)
    #expect(requested == [40])
    session.goToPage(1)
    session.previousPage()
    session.goToPage(0)
    #expect(requested == [40, 1])
    #expect(session.currentPage == 1)
}

@Test("跳到某一篇：页面和音频同时到位；暂停着就只换位置（LINK-03）", arguments: [false, true])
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

@Test("没有页起点的篇目：只定位音频并提示（LINK-06）")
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

@Test("拖进度条不翻页（LINK-02）")
@MainActor
func seekingAudioKeepsPage() async {
    let (session, engine, _) = makeSession()
    session.goToPage(12)
    var requested: [Int] = []
    session.onPageRequested = { requested.append($0) }
    session.skipAudio(by: 10)
    await settle()
    #expect(requested.isEmpty)
    #expect(engine.position == 10)
}

@Test("一篇播完接着播下一篇，页面不动（AUD-07、LINK-04）")
@MainActor
func trackEndAdvancesWithoutPaging() async {
    let (session, engine, manifest) = makeSession()
    var requested: [Int] = []
    session.onPageRequested = { requested.append($0) }
    session.togglePlay()                       // 正在听
    session.jump(to: manifest.article(id: "p8")!)
    await settle()
    #expect(requested == [8])
    #expect(engine.isPlaying)

    engine.onEnded?()
    await settle()
    // 文件 a 播完，接的是列表里下一篇带音频的 p12（文件 b）
    #expect(session.audioArticle?.id == "p12")
    #expect(engine.loads.last?.path == "/lib/b.mp3")
    #expect(engine.position == 0)
    #expect(engine.isPlaying)
    #expect(requested == [8])
    #expect(session.hint?.text.contains("下一篇") == true)
}

@Test("读物最后一篇播完就停住，不循环")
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

@Test("同一文件里播过下一篇的起点：音频算作进入下一篇，页面不动")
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
    // 页面还停在第 5 页，已经不在音频所在篇目的范围内
    #expect(session.isPageOutsideAudioArticle)
}

@Test("下一篇 / 上一篇跳过没有音频的篇目，到头有提示")
@MainActor
func steppingSkipsArticlesWithoutAudio() async {
    let (session, engine, manifest) = makeSession()
    var requested: [Int] = []
    session.onPageRequested = { requested.append($0) }

    session.jump(to: manifest.article(id: "p5")!)
    await settle()
    session.nextArticle()          // p8
    await settle()
    session.nextArticle()          // p12
    await settle()
    session.nextArticle()          // 跳过没有音频的 p15，到 p20
    await settle()
    #expect(requested == [5, 8, 12, 20])
    session.nextArticle()          // c3：有音频但没有页
    await settle()
    #expect(requested == [5, 8, 12, 20])
    #expect(session.audioArticle?.id == "c3")
    session.nextArticle()
    #expect(session.hint?.text.contains("没有带音频") == true)

    session.previousArticle()      // 回到 p20
    await settle()
    #expect(session.audioArticle?.id == "p20")
    #expect(engine.position == 0)
    #expect(requested.last == 20)
}

@Test("回到本篇：跳到这一篇里上次看过的页，音频不变（LINK-05）")
@MainActor
func returnToAudioArticle() async {
    let (session, engine, manifest) = makeSession()
    var requested: [Int] = []
    session.onPageRequested = { requested.append($0) }
    session.jump(to: manifest.article(id: "p12")!)
    await settle()
    let seeksBefore = engine.seeks.count

    session.viewChangedPage(14)     // 还在这一篇里
    session.viewChangedPage(30)     // 翻到别的篇目去了
    #expect(session.isPageOutsideAudioArticle)

    session.returnToAudioArticle()
    #expect(requested.last == 14)
    #expect(engine.seeks.count == seeksBefore)
}

@Test("⌘P 把当前页设为当前篇目的起始页并保存（PAIR-04）")
@MainActor
func markCurrentPageAsStart() {
    let (session, _, _) = makeSession()
    var saved = 0
    session.onManifestEdited = { saved += 1 }
    session.goToPage(6)

    session.markCurrentPageAsStart()
    let edited = session.manifest.article(id: "p5")!
    #expect(edited.pageStart == 6 && edited.pageSource == .manual && edited.confirmedBy == .user)
    #expect(saved == 1)
    // 篇目顺序跟着变：现在第 6 页属于它
    #expect(session.pageArticle?.id == "p5")
}

@Test("恢复进度：页码和音频位置一起恢复，不自动播放（READ-03、AUD-06）")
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

@Test("进度上报：翻页立即上报，播放中被节流")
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
    // 5 秒的播放位置变化，最多每秒上报一次
    #expect(reports.count - baseline <= 7)
    #expect(reports.dropFirst(baseline).allSatisfy { $0.audioID == "a" && $0.page == 7 })
    session.flushProgress()
    #expect(reports.last?.audioSec == 5)
}

// MARK: - 篇目编辑

@Test("解除关联：音频回到未分配，并且不会再被自动配给别的篇目")
@MainActor
func unlinkReleasesAudio() {
    let (session, _, manifest) = makeSession()
    session.link(manifest.article(id: "p12")!, to: nil)
    let unlinked = session.manifest.article(id: "p12")!
    #expect(unlinked.audioStart == nil && unlinked.confirmedBy == .user)
    #expect(session.manifest.releasedAudioIDs == ["b"])
    // 重建后这条音频单独成篇，而不是被配回 p12
    let rebuilt = ManifestBuilder.build(entries: [], pageSource: .contents, audio: session.manifest.audio,
                                        existing: session.manifest.articles,
                                        releasedAudioIDs: session.manifest.releasedAudioIDs)
    #expect(rebuilt.articles.contains { $0.id == "a-b" && $0.audioStart?.audioId == "b" })
}

@Test("把一条音频接到另一篇上：原来那篇被摘掉")
@MainActor
func linkMovesAudio() {
    let (session, _, manifest) = makeSession()
    session.link(manifest.article(id: "p15")!, to: manifest.track(id: "b"))
    #expect(session.manifest.article(id: "p15")?.audioStart?.audioId == "b")
    #expect(session.manifest.article(id: "p12")?.audioStart == nil)
    // 音频仍然在用，不算“被摘下”
    #expect(session.manifest.releasedAudioIDs.isEmpty)
}

@Test("改页码、忽略、确认")
@MainActor
func articleEditing() {
    let (session, _, manifest) = makeSession()
    session.setPage(manifest.article(id: "c3")!, to: 3)
    #expect(session.manifest.article(id: "c3")?.pageStart == 3)
    #expect(session.manifest.article(id: "c3")?.pageSource == .manual)

    session.setIgnored(manifest.article(id: "p15")!, true)
    #expect(session.articles.contains { $0.id == "p15" } == false)

    // 确认：没确认过的都算确认过
    var unconfirmed = manifest
    for index in unconfirmed.articles.indices { unconfirmed.articles[index].confirmedBy = .auto }
    let fresh = ReadingSession(manifest: unconfirmed, player: session.player) { URL(fileURLWithPath: $0.location.file) }
    #expect(fresh.needsConfirmation)
    fresh.confirmAll()
    #expect(fresh.needsConfirmation == false)
}
