import Foundation
import Observation

/// 一次阅读：一个读物 + 当前页 + 音频，以及把它们连起来的规则。
///
/// 界面只调用这里的意图（翻页、跳篇、定位……），不自己改页码或音频位置，这样“翻页不动音频、
/// 拖进度条不翻页、跳转两边一起到位”这几条规则只在这一处实现。
@MainActor
@Observable
public final class ReadingSession {
    public private(set) var manifest: Manifest
    public let player: PlaybackController

    /// 当前页（物理页码，从 1 开始）。页面视图和会话都会改它，改完通过 `onPageRequested` 通知页面视图。
    public private(set) var currentPage: Int
    /// 给界面的一次性提示（比如“翻到这一篇的开头后按 ⌘P”）；`id` 每次不同，界面据此重新弹出
    public private(set) var hint: (id: UUID, text: String)?

    /// 会话想让页面视图滚到某一页
    public var onPageRequested: ((Int) -> Void)?
    /// 篇目数据被用户改动，需要保存
    public var onManifestEdited: (() -> Void)?
    /// 阅读进度（页码 + 音频位置）
    public var onProgressChanged: ((ReadingProgress) -> Void)?

    private let resolveAudio: (AudioTrack) -> URL
    /// 每一篇里用户最后看过的页，供“回到本篇”使用
    private var lastViewedPage: [String: Int] = [:]
    /// 音频此刻所在的篇目。它变了，说明音频跨进了一篇（无论是播过去的还是跳过去的）
    private var activeAudioArticleID: String?
    /// 用户主动跳到某篇后，音频跨进这一篇是预期内的，不再提示
    private var expectedAudioArticleID: String?
    private var wasPlaying = false
    private var progressFlush: Task<Void, Never>?

    public init(
        manifest: Manifest,
        player: PlaybackController,
        startPage: Int = 1,
        resolveAudio: @escaping (AudioTrack) -> URL
    ) {
        self.manifest = manifest
        self.player = player
        self.resolveAudio = resolveAudio
        self.currentPage = min(max(startPage, 1), max(manifest.pdf.pageCount, 1))
        player.onTrackEnded = { [weak self] in self?.advanceToNextArticle() }
        player.onPositionChanged = { [weak self] in self?.audioDidMove() }
    }

    // MARK: - 派生状态

    /// 音频当前所在的篇目：同一个文件里，起点不晚于播放位置的最后一篇
    public var audioArticle: Article? {
        guard let file = player.track else { return nil }
        return manifest.visibleArticles.last {
            guard let start = $0.audioStart else { return false }
            return start.audioId == file.id && start.sec <= player.position + 0.001
        }
    }

    /// 当前页所属的篇目
    public var pageArticle: Article? { manifest.article(containingPage: currentPage) }

    /// 当前页不在音频所在篇目的页范围内（LINK-05 的提示点）
    public var isPageOutsideAudioArticle: Bool {
        guard let article = audioArticle, let start = article.pageStart else { return false }
        return !(start...(manifest.pageEnd(of: article) ?? start)).contains(currentPage)
    }

    /// 篇目列表用的顺序：先按起始页，没有页的按音频顺序排在后面
    public var articles: [Article] { manifest.visibleArticles }

    public var needsConfirmation: Bool { manifest.articles.contains { $0.needsConfirmation && !$0.isIgnored } }

    // MARK: - 页面

    /// 页面视图报告“用户滚到了另一页”。只是翻页，不动音频（LINK-01）
    public func viewChangedPage(_ page: Int) {
        guard page != currentPage else { return }
        currentPage = page
        rememberCurrentPage()
        reportProgress(immediately: true)
    }

    /// 键盘翻页、抽屉跳页：请求页面视图滚过去，不动音频（READ-02）
    public func goToPage(_ page: Int) {
        let clamped = min(max(page, 1), max(manifest.pdf.pageCount, 1))
        guard clamped != currentPage else { return }
        currentPage = clamped
        onPageRequested?(clamped)
        rememberCurrentPage()
        reportProgress(immediately: true)
    }

    public func nextPage() { goToPage(currentPage + 1) }
    public func previousPage() { goToPage(currentPage - 1) }

    // MARK: - 跳转

    /// 跳到某一篇：音频到它的起点，页面到它的起始页（LINK-03）；没有页起点时只动音频并提示（LINK-06）。
    /// 正在播就接着播，暂停着就只换位置。
    public func jump(to article: Article) {
        if let anchor = article.audioStart {
            startAudio(at: anchor, autoplay: player.isPlaying)
            expectedAudioArticleID = article.id
        }
        if let page = article.pageStart {
            goToPage(page)
        } else {
            showHint("这一篇还不知道在第几页。翻到它的开头后按 ⌘P 记住。")
        }
    }

    /// 下一篇 / 上一篇：按篇目列表顺序，跳到相邻的**有音频**的篇目（AUD-05）
    public func nextArticle() { step(offset: 1) }
    public func previousArticle() { step(offset: -1) }

    private func step(offset: Int) {
        let list = articles
        guard !list.isEmpty else { return }
        let base = (audioArticle ?? pageArticle).flatMap { list.firstIndex(of: $0) } ?? (offset > 0 ? -1 : list.count)
        var index = base + offset
        while list.indices.contains(index) {
            if list[index].audioStart != nil {
                jump(to: list[index])
                return
            }
            index += offset
        }
        showHint(offset > 0 ? "后面已经没有带音频的篇目了。" : "前面已经没有带音频的篇目了。")
    }

    /// 回到音频所在的篇目：跳到这一篇里上次看过的页，没有就起始页；音频不变（LINK-05）
    public func returnToAudioArticle() {
        guard let article = audioArticle, let start = article.pageStart else { return }
        let end = manifest.pageEnd(of: article) ?? start
        let target = lastViewedPage[article.id].map { (start...end).contains($0) ? $0 : start } ?? start
        goToPage(target)
    }

    /// 把当前页设为“当前篇目”的起始页（PAIR-04）。
    /// “当前篇目”指音频所在的篇目；没有音频时指当前页所属的篇目。
    public func markCurrentPageAsStart() {
        guard let article = audioArticle ?? pageArticle else {
            showHint("先在篇目列表（⌘K）里选一篇，再把页面翻到它的开头。")
            return
        }
        guard article.pageStart != currentPage else {
            showHint("第 \(currentPage) 页已经是《\(article.title)》的起始页。")
            return
        }
        setPage(article, to: currentPage)
        showHint("已把第 \(currentPage) 页设为《\(article.title)》的起始页。")
    }

    // MARK: - 音频

    public func togglePlay() { player.toggle() }

    public func skipAudio(by seconds: Double) {
        Task { await player.skip(by: seconds) }
    }

    /// 当前文件播完了：接着播列表里下一篇带音频的篇目，页面不动（AUD-07、LINK-04）；已是最后就停住
    private func advanceToNextArticle() {
        let list = articles
        guard let current = audioArticle, let index = list.firstIndex(of: current) else { return }
        guard let next = list[(index + 1)...].first(where: { $0.audioStart != nil }),
              let anchor = next.audioStart
        else { return }
        startAudio(at: anchor, autoplay: true)
    }

    private func startAudio(at anchor: AudioAnchor, autoplay: Bool) {
        guard let track = manifest.track(id: anchor.audioId) else { return }
        Task { await player.play(track, at: resolveAudio(track), from: anchor.sec, autoplay: autoplay) }
    }

    /// 每次播放位置变化都会走到这里：识别“音频跨进了一篇”和“暂停了”两件事
    private func audioDidMove() {
        if let article = audioArticle, article.id != activeAudioArticleID {
            activeAudioArticleID = article.id
            if wasPlaying, article.id != expectedAudioArticleID {
                showHint("音频已经播到下一篇《\(article.title)》。页面没有动，点控制栏上的篇目可以回去。")
            }
            expectedAudioArticleID = nil
            reportProgress(immediately: true)
        }
        if wasPlaying, !player.isPlaying { reportProgress(immediately: true) }
        wasPlaying = player.isPlaying
        if player.hasAudio { reportProgress(immediately: false) }
    }

    // MARK: - 续读

    /// 恢复上次的页码和音频位置，不自动开始播放（READ-03、AUD-06）
    public func restore(from progress: ReadingProgress) {
        goToPage(progress.page)
        guard let audioID = progress.audioID, let track = manifest.track(id: audioID) else { return }
        Task { await player.play(track, at: resolveAudio(track), from: progress.audioSec ?? 0, autoplay: false) }
    }

    /// 立刻把进度交出去（退出应用前调用）
    public func flushProgress() {
        progressFlush?.cancel()
        progressFlush = nil
        emitProgress()
    }

    // MARK: - 篇目编辑（配对确认页与阅读态的菜单都走这里）

    public func rename(to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != manifest.title else { return }
        edit { $0.title = trimmed }
    }

    /// 解除一篇的音频（传 `nil`）或把它接到某条音频上。
    /// 被摘下来的音频不会再被自动配给别的篇目。
    public func link(_ article: Article, to track: AudioTrack?) {
        var detached: [String] = []
        edit { manifest in
            guard let index = manifest.articles.firstIndex(where: { $0.id == article.id }) else { return }
            var copy = manifest.articles[index]
            detached = ManifestBuilder.link(&copy, to: track, in: &manifest.articles)
            // `ManifestBuilder.link` 按 id 写回；万一找不到（不应发生），把这一篇补进去
            if !manifest.articles.contains(where: { $0.id == copy.id }) { manifest.articles.append(copy) }
            let stillUsed = Set(manifest.articles.compactMap(\.audioStart?.audioId))
            let released = Set(manifest.releasedAudioIDs).union(detached).subtracting(stillUsed)
            manifest.releasedAudioIDs = released.sorted()
        }
    }

    /// 改一篇的起始页；传 `nil` 表示“还不知道在第几页”
    public func setPage(_ article: Article, to page: Int?) {
        edit { manifest in
            guard let index = manifest.articles.firstIndex(where: { $0.id == article.id }) else { return }
            manifest.articles[index].pageStart = page
            manifest.articles[index].pageSource = page == nil ? nil : .manual
            manifest.articles[index].confirmedBy = .user
        }
    }

    public func setIgnored(_ article: Article, _ ignored: Bool) {
        edit { manifest in
            guard let index = manifest.articles.firstIndex(where: { $0.id == article.id }) else { return }
            manifest.articles[index].isIgnored = ignored
            manifest.articles[index].confirmedBy = .user
        }
    }

    /// 确认页点“确认”：剩下的篇目都视为用户确认过
    public func confirmAll() {
        edit { manifest in ManifestBuilder.confirmAll(&manifest.articles) }
    }

    private func edit(_ change: (inout Manifest) -> Void) {
        var copy = manifest
        change(&copy)
        copy.modifiedAt = Timestamp.now()
        manifest = copy
        onManifestEdited?()
    }

    // MARK: - 内部

    private func rememberCurrentPage() {
        if let pageArticle { lastViewedPage[pageArticle.id] = currentPage }
    }

    private func showHint(_ text: String) {
        hint = (UUID(), text)
    }

    /// 音频位置持续变化时节流上报；翻页、暂停、跨篇时立即上报
    private func reportProgress(immediately: Bool) {
        if immediately {
            progressFlush?.cancel()
            progressFlush = nil
            emitProgress()
            return
        }
        guard progressFlush == nil else { return }
        progressFlush = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.flushProgress()
        }
    }

    private func emitProgress() {
        onProgressChanged?(ReadingProgress(
            issueID: manifest.id, page: currentPage,
            audioID: player.track?.id, audioSec: player.hasAudio ? player.position : nil))
    }
}
