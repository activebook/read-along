import Foundation
import Observation

/// Coordinates one open issue: PDF page state, audio playback, article linking rules, and progress persistence.
///
/// UI layers invoke intents on `ReadingSession` rather than mutating page or audio positions directly,
/// keeping all synchronization rules (`LINK-01` through `LINK-06`) enforced in one place.
@MainActor
@Observable
public final class ReadingSession {
    public private(set) var manifest: Manifest
    public let player: PlaybackController

    /// Current 1-based physical PDF page number.
    public private(set) var currentPage: Int
    /// Visible article corresponding to the current track and playback position.
    public private(set) var audioArticle: Article?
    /// Visible article covering `currentPage`.
    public private(set) var pageArticle: Article?
    /// Transient user-facing status hint; each unique `id` triggers display in the UI.
    public private(set) var hint: (id: UUID, text: String)?
    /// Automatically jump to the next article's start page when continuous playback crosses into a new article.
    public var autoTurnPageOnArticleAdvance = false

    /// Emitted when the session explicitly requests the PDF view to navigate to a page.
    public var onPageRequested: ((Int) -> Void)?
    /// Emitted whenever the issue manifest is modified by user edits.
    public var onManifestEdited: (() -> Void)?
    /// Emitted when reading progress (page + audio offset) should be saved.
    public var onProgressChanged: ((ReadingProgress) -> Void)?

    private let resolveAudio: (AudioTrack) -> URL
    /// Last viewed page within each article, used by "Return to Playing Article" (`LINK-05`).
    private var lastViewedPage: [String: Int] = [:]
    private var activeAudioArticleID: String?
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
        player.onPlayStateChanged = { [weak self] playing in
            guard let self else { return }
            if !playing, self.wasPlaying {
                self.reportProgress(immediately: true)
            }
            self.wasPlaying = playing
        }
        player.onError = { [weak self] message in self?.showHint(message) }
        syncDerivedArticles()
    }

    // MARK: - Derived State

    /// True when the viewed page is outside the page bounds of the currently playing article (`LINK-05`).
    public var isPageOutsideAudioArticle: Bool {
        guard let article = audioArticle, let start = article.pageStart else { return false }
        let end = manifest.pageEnd(of: article) ?? start
        return !(start...end).contains(currentPage)
    }

    /// Visible articles in reading order (start page first, page-less items trailing in audio order).
    public var articles: [Article] { manifest.visibleArticles }

    /// True only when audio tracks exist and at least one non-ignored article lacks user confirmation.
    public var needsConfirmation: Bool {
        !manifest.audio.isEmpty && manifest.articles.contains { $0.needsConfirmation && !$0.isIgnored }
    }

    // MARK: - Page Navigation

    /// Called when the PDF view scrolls to another page; never alters audio playback (`LINK-01`).
    public func viewChangedPage(_ page: Int) {
        let clamped = min(max(page, 1), max(manifest.pdf.pageCount, 1))
        guard clamped != currentPage else { return }
        currentPage = clamped
        syncDerivedArticles()
        rememberCurrentPage()
        reportProgress(immediately: true)
    }

    /// Navigates the PDF view to `page` without altering audio (`READ-02`, `LINK-01`).
    public func goToPage(_ page: Int) {
        let clamped = min(max(page, 1), max(manifest.pdf.pageCount, 1))
        guard clamped != currentPage else { return }
        currentPage = clamped
        syncDerivedArticles()
        onPageRequested?(clamped)
        rememberCurrentPage()
        reportProgress(immediately: true)
    }

    public func nextPage() { goToPage(currentPage + 1) }
    public func previousPage() { goToPage(currentPage - 1) }

    // MARK: - Article Navigation

    /// Jumps both audio and PDF page to `article` (`LINK-03`), or audio-only with a hint if no page is set (`LINK-06`).
    public func jump(to article: Article) {
        if let anchor = article.audioStart {
            expectedAudioArticleID = article.id
            startAudio(at: anchor, autoplay: player.isPlaying)
        }
        if let page = article.pageStart {
            goToPage(page)
        } else {
            showHint("No starting page is set for this article. Scroll to its first page and press ⌘P.")
        }
    }

    /// Steps to the next or previous article with audio (`AUD-05`).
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
        showHint(offset > 0 ? "No later articles with audio." : "No earlier articles with audio.")
    }

    /// Returns the PDF view to the last viewed page inside `audioArticle` (or its start page), leaving audio untouched (`LINK-05`).
    public func returnToAudioArticle() {
        guard let article = audioArticle, let start = article.pageStart else { return }
        let end = manifest.pageEnd(of: article) ?? start
        let target = lastViewedPage[article.id].map { (start...end).contains($0) ? $0 : start } ?? start
        goToPage(target)
    }

    /// Assigns `currentPage` as the starting page of the active article (`PAIR-04`).
    public func markCurrentPageAsStart() {
        guard let article = audioArticle ?? pageArticle else {
            showHint("Open Articles (⌘K) and select an article, or navigate to an article first.")
            return
        }
        markPageAsStart(for: article)
    }

    /// Assigns `currentPage` as the starting page of a specific article (`PAIR-04`).
    public func markPageAsStart(for article: Article) {
        guard article.pageStart != currentPage else {
            showHint("Page \(currentPage) is already the start of “\(article.title)”.")
            return
        }
        setPage(article, to: currentPage)
        showHint("Set page \(currentPage) as the start of “\(article.title)”.")
    }

    // MARK: - Audio Control

    /// Toggles playback; if no track is loaded yet, automatically starts from the current page's or first playable article.
    public func togglePlay() {
        if player.hasAudio {
            player.toggle()
            return
        }
        if let current = pageArticle, let anchor = current.audioStart {
            expectedAudioArticleID = current.id
            startAudio(at: anchor, autoplay: true)
        } else if let firstPlayable = articles.first(where: { $0.audioStart != nil }),
                  let anchor = firstPlayable.audioStart {
            expectedAudioArticleID = firstPlayable.id
            startAudio(at: anchor, autoplay: true)
        } else if let firstTrack = manifest.orderedAudio.first {
            startAudio(at: AudioAnchor(audioId: firstTrack.id, sec: 0), autoplay: true)
        } else {
            showHint("This issue has no audio yet. Press ⌘O to add audio.")
        }
    }

    public func skipAudio(by seconds: Double) {
        Task { await player.skip(by: seconds) }
    }

    /// Seeks audio to `seconds` without changing the current page (`LINK-02`).
    public func seekAudio(to seconds: Double) {
        Task { await player.seek(to: seconds) }
    }

    /// Stops playback and flushes reading progress when closing an issue.
    public func stop() {
        flushProgress()
        player.stop()
        syncDerivedArticles()
    }

    /// Advances continuously to the next playable article when a track finishes (`AUD-07`, `LINK-04`).
    private func advanceToNextArticle() {
        let list = articles
        guard let current = audioArticle, let index = list.firstIndex(of: current) else { return }
        let currentPos = player.position
        let currentTrackID = player.track?.id
        guard let next = list[(index + 1)...].first(where: { candidate in
            guard let anchor = candidate.audioStart else { return false }
            return anchor.audioId != currentTrackID || anchor.sec > currentPos + 0.5
        }), let anchor = next.audioStart else { return }
        startAudio(at: anchor, autoplay: true)
    }

    private func startAudio(at anchor: AudioAnchor, autoplay: Bool) {
        guard let track = manifest.track(id: anchor.audioId) else { return }
        player.startPlay(track, at: resolveAudio(track), from: anchor.sec, autoplay: autoplay)
    }

    private func audioDidMove() {
        syncDerivedArticles()
        if let article = audioArticle, article.id != activeAudioArticleID {
            activeAudioArticleID = article.id
            if wasPlaying, article.id != expectedAudioArticleID {
                if autoTurnPageOnArticleAdvance, let page = article.pageStart {
                    goToPage(page)
                } else {
                    showHint("Now playing “\(article.title)”. Click the title in the bar to jump to its page.")
                }
            }
            expectedAudioArticleID = nil
            reportProgress(immediately: true)
        }
        if wasPlaying, !player.isPlaying { reportProgress(immediately: true) }
        wasPlaying = player.isPlaying
        if player.hasAudio { reportProgress(immediately: false) }
    }

    // MARK: - Progress Persistence

    /// Restores saved page and audio position without starting playback (`READ-03`, `AUD-06`).
    public func restore(from progress: ReadingProgress) {
        goToPage(progress.page)
        guard let audioID = progress.audioID, let track = manifest.track(id: audioID) else { return }
        expectedAudioArticleID = manifest.visibleArticles
            .filter {
                guard let start = $0.audioStart else { return false }
                return start.audioId == audioID && start.sec <= (progress.audioSec ?? 0) + 0.001
            }
            .max { ($0.audioStart?.sec ?? 0) <= ($1.audioStart?.sec ?? 0) }?.id
        player.startPlay(track, at: resolveAudio(track), from: progress.audioSec ?? 0, autoplay: false)
    }

    /// Immediately emits the current reading progress (e.g. before app termination).
    public func flushProgress() {
        progressFlush?.cancel()
        progressFlush = nil
        emitProgress()
    }

    // MARK: - Manifest Editing

    public func rename(to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != manifest.title else { return }
        edit { $0.title = trimmed }
    }

    /// Links `article` to `track` (or unlinks when `track == nil`) and updates `releasedAudioIDs`.
    public func link(_ article: Article, to track: AudioTrack?) {
        var detached: [String] = []
        edit { manifest in
            guard let index = manifest.articles.firstIndex(where: { $0.id == article.id }) else { return }
            var copy = manifest.articles[index]
            detached = ManifestBuilder.link(&copy, to: track, in: &manifest.articles)
            if track == nil, copy.pageStart == nil, copy.descriptor == nil {
                manifest.articles.removeAll { $0.id == copy.id }
            } else if !manifest.articles.contains(where: { $0.id == copy.id }) {
                manifest.articles.append(copy)
            }
            let stillUsed = Set(manifest.articles.compactMap(\.audioStart?.audioId))
            let released = Set(manifest.releasedAudioIDs).union(detached).subtracting(stillUsed)
            manifest.releasedAudioIDs = released.sorted()
        }
    }

    public func renameArticle(_ article: Article, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        edit { manifest in
            guard let index = manifest.articles.firstIndex(where: { $0.id == article.id }) else { return }
            manifest.articles[index].title = trimmed
        }
    }

    /// Sets `article`'s starting page (clamped to `1...pageCount`), or clears it when `nil`.
    public func setPage(_ article: Article, to page: Int?) {
        let maxPage = max(manifest.pdf.pageCount, 1)
        let clamped = page.map { min(max($0, 1), maxPage) }
        edit { manifest in
            guard let index = manifest.articles.firstIndex(where: { $0.id == article.id }) else { return }
            manifest.articles[index].pageStart = clamped
            manifest.articles[index].pageSource = clamped == nil ? nil : .manual
            manifest.articles[index].confirmedBy = .user
        }
    }

    /// Shifts all non-ignored articles' page starts by `delta` (clamped to `1...pageCount`).
    public func shiftPages(by delta: Int) {
        guard delta != 0 else { return }
        let maxPage = max(manifest.pdf.pageCount, 1)
        edit { manifest in
            for index in manifest.articles.indices where !manifest.articles[index].isIgnored {
                guard let page = manifest.articles[index].pageStart else { continue }
                manifest.articles[index].pageStart = min(max(page + delta, 1), maxPage)
                manifest.articles[index].pageSource = .manual
                manifest.articles[index].confirmedBy = .user
            }
        }
        let signed = delta > 0 ? "+\(delta)" : "\(delta)"
        showHint("Adjusted article pages by \(signed).")
    }

    /// Creates a manual article starting at `page` (`PAIR-05`).
    public func createArticle(title: String, atPage page: Int) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showHint("Please enter an article title.")
            return
        }
        let clamped = min(max(page, 1), max(manifest.pdf.pageCount, 1))
        edit { manifest in
            let taken = Set(manifest.articles.map(\.id))
            var number = 1
            while taken.contains("n-\(number)") { number += 1 }
            manifest.articles.append(Article(
                id: "n-\(number)",
                title: trimmed,
                pageStart: clamped,
                pageSource: .manual,
                confirmedBy: .user
            ))
        }
        showHint("Created “\(trimmed)” starting on page \(clamped).")
    }

    public func setIgnored(_ article: Article, _ ignored: Bool) {
        edit { manifest in
            guard let index = manifest.articles.firstIndex(where: { $0.id == article.id }) else { return }
            manifest.articles[index].isIgnored = ignored
            manifest.articles[index].confirmedBy = .user
        }
    }

    public func confirm(_ article: Article) {
        guard article.confirmedBy != .user else { return }
        edit { manifest in
            guard let index = manifest.articles.firstIndex(where: { $0.id == article.id }) else { return }
            ManifestBuilder.confirm(&manifest.articles[index])
        }
    }

    public func confirmAll() {
        edit { manifest in ManifestBuilder.confirmAll(&manifest.articles) }
    }

    private func edit(_ change: (inout Manifest) -> Void) {
        var copy = manifest
        change(&copy)
        copy.modifiedAt = Timestamp.now()
        manifest = copy
        syncDerivedArticles()
        onManifestEdited?()
    }

    // MARK: - Helpers

    private func syncDerivedArticles() {
        let nextPageArticle = manifest.article(containingPage: currentPage)
        if pageArticle != nextPageArticle {
            pageArticle = nextPageArticle
        }

        let nextAudioArticle: Article?
        if let file = player.track {
            nextAudioArticle = manifest.visibleArticles
                .filter {
                    guard let start = $0.audioStart else { return false }
                    return start.audioId == file.id && start.sec <= player.position + 0.001
                }
                .max { ($0.audioStart?.sec ?? 0) <= ($1.audioStart?.sec ?? 0) }
        } else {
            nextAudioArticle = nil
        }
        if audioArticle != nextAudioArticle {
            audioArticle = nextAudioArticle
        }
    }

    private func rememberCurrentPage() {
        if let pageArticle { lastViewedPage[pageArticle.id] = currentPage }
    }

    private func showHint(_ text: String) {
        hint = (UUID(), text)
    }

    /// Throttles periodic audio position saves to once per second; flushes immediately on page turns and pauses.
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
            guard !Task.isCancelled else { return }
            self?.flushProgress()
        }
    }

    private func emitProgress() {
        onProgressChanged?(ReadingProgress(
            issueID: manifest.id,
            page: currentPage,
            audioID: player.track?.id,
            audioSec: player.hasAudio ? player.position : nil
        ))
    }
}
