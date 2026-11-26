import Foundation

public struct BuildResult: Hashable, Sendable {
    public var articles: [Article]
    public var pairing: PairingResult

    public init(articles: [Article], pairing: PairingResult) {
        self.articles = articles
        self.pairing = pairing
    }
}

/// 由“目录条目 + 音频”生成篇目列表。
///
/// 篇目是两者的并集：有目录条目的以条目为主，配上音频；没配上目录条目的音频单独成篇（没有页码）。
/// 用户确认或修正过的篇目在重建时原样保留，它们对应的目录条目和音频不会再被自动配对拿走。
///
/// 用户定过的篇目靠“目录上的描述”对回条目：页码是用户会改的，条目编号会随解析结果变，描述两者都不受影响，
/// 而且每次重建都会从条目重新抄一遍。对不上时原样保留（宁可多出一篇可见的重复，也不静默丢掉用户的修改）。
/// 篇目的 `id` 一旦给了用户定过的篇目就不再改写，自动生成的篇目也不会占用已有的 `id`。
public enum ManifestBuilder {
    public static func build(
        entries: [ContentsEntry],
        pageSource: PageSource,
        audio: [AudioTrack],
        normalizer: SectionNormalizer = SectionNormalizer(),
        config: PairingConfig = PairingConfig(),
        existing: [Article] = [],
        releasedAudioIDs: [String] = []
    ) -> BuildResult {
        // 1. 用户定过的篇目先占位；用户摘下的音频不参与自动配对
        let pinned = existing.filter { $0.confirmedBy == .user && ($0.audioStart != nil || $0.pageStart != nil) }
        let reservedAudio = Set(pinned.compactMap(\.audioStart?.audioId))
        let released = Set(releasedAudioIDs).intersection(audio.map(\.id))

        // 这条目录条目归哪个用户定过的篇目。描述相同的候选里优先页码也相同的
        //(同一栏名可能出现在不同板块，比如两页都有一条 “The world this week”)
        func pinnedIndex(for entry: ContentsEntry) -> Int? {
            let descriptor = SectionNormalizer.normalize(entry.descriptor)
            let sameDescriptor = pinned.indices.filter {
                pinned[$0].descriptor.map { SectionNormalizer.normalize($0) == descriptor } ?? false
            }
            if let samePage = sameDescriptor.first(where: { pinned[$0].pageStart == entry.page }) { return samePage }
            if let any = sameDescriptor.first { return any }
            // 没有记录描述的（比如只在音频上补过页码的），才按页码对
            return pinned.firstIndex(where: { $0.descriptor == nil && $0.pageStart == entry.page })
        }

        // 2. 剩下的交给自动配对（下标相对于这里的 free* 数组）
        let freeEntries = entries.filter { pinnedIndex(for: $0) == nil }
        let freeAudio = audio.filter { !reservedAudio.contains($0.id) && !released.contains($0.id) }
        let automatic = PairingEngine.pair(entries: freeEntries, audio: freeAudio, normalizer: normalizer, config: config)
        let pairing = PairingResult(
            pairs: automatic.pairs,
            unmatchedEntryIndices: automatic.unmatchedEntryIndices,
            unassignedAudioIDs: automatic.unassignedAudioIDs + audio.filter { released.contains($0.id) }.map(\.id))
        let candidateByEntryID: [Int: PairCandidate] = Dictionary(
            pairing.pairs.map { (freeEntries[$0.entryIndex].id, $0) }, uniquingKeysWith: { first, _ in first })

        var articles: [Article] = []
        var placedPinnedIndices = Set<Int>()
        // 自动生成的 id 不能撞上用户定过的篇目（目录重新提取后条目编号可能变了）
        var takenIDs = Set(pinned.map(\.id))

        func derivedID(_ base: String) -> String {
            var candidate = base, suffix = 2
            while takenIDs.contains(candidate) { candidate = "\(base)-\(suffix)"; suffix += 1 }
            takenIDs.insert(candidate)
            return candidate
        }

        // 3. 目录条目 → 篇目
        for entry in entries {
            if let pinnedAt = pinnedIndex(for: entry) {
                var kept = pinned[pinnedAt]
                kept.pageSource = kept.pageSource ?? pageSource
                kept.descriptor = entry.descriptor
                if kept.section == nil { kept.section = entry.sectionTitle }
                articles.append(kept)
                placedPinnedIndices.insert(pinnedAt)
                continue
            }
            guard let candidate = candidateByEntryID[entry.id], let track = audio.first(where: { $0.id == candidate.audioID }) else {
                articles.append(Article(
                    id: derivedID("c\(entry.id)"),
                    title: entry.descriptor,
                    section: entry.sectionTitle,
                    descriptor: entry.descriptor,
                    pageStart: entry.page,
                    pageSource: pageSource))
                continue
            }
            articles.append(Article(
                id: derivedID("c\(entry.id)"),
                title: track.displayName,
                section: entry.sectionTitle ?? track.section,
                descriptor: entry.descriptor,
                pageStart: entry.page,
                pageSource: pageSource,
                audioStart: AudioAnchor(audioId: track.id, sec: 0),
                pairingMethod: candidate.method,
                confidence: candidate.confidence,
                confirmedBy: candidate.method == .title && candidate.confidence >= config.autoConfirmSimilarity ? .auto : nil))
        }

        // 4. 没有目录条目的音频单独成篇
        for audioID in pairing.unassignedAudioIDs {
            guard let track = audio.first(where: { $0.id == audioID }) else { continue }
            articles.append(Article(
                id: derivedID("a-\(track.id)"),
                title: track.displayName,
                section: track.section,
                audioStart: AudioAnchor(audioId: track.id, sec: 0)))
        }

        // 5. 用户定过、但目录里已经没有对应条目的篇目：原样保留，绝不静默丢弃
        for (index, kept) in pinned.enumerated() where !placedPinnedIndices.contains(index) {
            articles.append(kept)
        }

        return BuildResult(articles: articles, pairing: pairing)
    }

    /// 没有可用目录时的退化：一个音频文件就是一篇。
    /// 用户定过的篇目（改过页码、被忽略）按音频保留下来。
    public static func audioOnly(audio: [AudioTrack], existing: [Article] = []) -> [Article] {
        let pinned = existing.filter { $0.confirmedBy == .user }
        return audio.map { track in
            pinned.first { $0.audioStart?.audioId == track.id }
                ?? Article(
                    id: "a-\(track.id)",
                    title: track.displayName,
                    section: track.section,
                    audioStart: AudioAnchor(audioId: track.id, sec: 0))
        }
    }

    /// 确认页点“完成”：所有篇目视为用户确认
    public static func confirmAll(_ articles: inout [Article]) {
        for index in articles.indices where articles[index].confirmedBy != .user {
            articles[index].confirmedBy = .user
        }
    }

    /// 取消一条配对：音频留回“未分配”
    public static func unlink(_ article: inout Article) {
        guard article.audioStart != nil else { return }
        article.audioStart = nil
        article.pairingMethod = nil
        article.confidence = nil
        if let descriptor = article.descriptor, !descriptor.isEmpty {
            article.title = descriptor
        }
        article.confirmedBy = .user
    }

    /// 手工把一条音频接到一篇上（`nil` 表示只解除、不接新音频）。
    /// 同一条音频只能属于一篇，所以会先从别处摘掉。
    /// 返回因此被摘下来的音频 ID——调用方应把它们记进 `Manifest.releasedAudioIDs`。
    @discardableResult
    public static func link(_ article: inout Article, to track: AudioTrack?, in articles: inout [Article]) -> [String] {
        let previous = article.audioStart?.audioId
        unlink(&article)
        var detached = previous.map { [$0] } ?? []
        if let index = articles.firstIndex(where: { $0.id == article.id }) {
            articles[index] = article
        } else {
            articles.append(article)
        }
        guard let track else { return detached }

        // 同一条音频只能属于一篇：先从别处摘掉
        for index in articles.indices
        where articles[index].id != article.id && articles[index].audioStart?.audioId == track.id {
            unlink(&articles[index])
            detached.append(track.id)
        }
        article.audioStart = AudioAnchor(audioId: track.id, sec: 0)
        article.pairingMethod = .manual
        article.confidence = 1
        article.confirmedBy = .user
        if let index = articles.firstIndex(where: { $0.id == article.id }) {
            articles[index] = article
        }
        return detached
    }
}
