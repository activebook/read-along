import Foundation

public struct BuildResult: Hashable, Sendable {
    public var articles: [Article]
    public var pairing: PairingResult

    public init(articles: [Article], pairing: PairingResult) {
        self.articles = articles
        self.pairing = pairing
    }
}

/// Combines contents entries and audio tracks into an issue's article list.
///
/// User-confirmed or manually edited articles (`confirmedBy == .user`) are preserved verbatim during rebuilds,
/// and their matched entries and audio tracks are excluded from re-pairing. Remaining unassigned audio tracks
/// become page-less audio-only articles so everything remains playable.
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
        // 1. Reserve user-pinned articles and explicitly unlinked audio tracks (1-to-1 claim).
        let pinned = existing.filter { $0.confirmedBy == .user && ($0.audioStart != nil || $0.pageStart != nil) }
        let reservedAudio = Set(pinned.compactMap(\.audioStart?.audioId))
        let released = Set(releasedAudioIDs).intersection(audio.map(\.id))

        var entryToPinned: [Int: Int] = [:]
        var claimedPinned = Set<Int>()

        // Pass 1: normalized descriptor + matching page.
        for (idx, entry) in entries.enumerated() {
            let descriptor = SectionNormalizer.normalize(entry.descriptor)
            if let match = pinned.indices.first(where: {
                !claimedPinned.contains($0)
                    && pinned[$0].descriptor.map { SectionNormalizer.normalize($0) == descriptor } == true
                    && pinned[$0].pageStart == entry.page
            }) {
                entryToPinned[idx] = match
                claimedPinned.insert(match)
            }
        }
        // Pass 2: normalized descriptor (covers entries whose start page was adjusted by the user).
        for (idx, entry) in entries.enumerated() where entryToPinned[idx] == nil {
            let descriptor = SectionNormalizer.normalize(entry.descriptor)
            if let match = pinned.indices.first(where: {
                !claimedPinned.contains($0)
                    && pinned[$0].descriptor.map { SectionNormalizer.normalize($0) == descriptor } == true
            }) {
                entryToPinned[idx] = match
                claimedPinned.insert(match)
            }
        }
        // Pass 3: descriptor-less pinned articles (e.g. audio tracks assigned a manual page) matched by page.
        for (idx, entry) in entries.enumerated() where entryToPinned[idx] == nil {
            if let match = pinned.indices.first(where: {
                !claimedPinned.contains($0)
                    && pinned[$0].descriptor == nil
                    && pinned[$0].pageStart == entry.page
            }) {
                entryToPinned[idx] = match
                claimedPinned.insert(match)
            }
        }

        // 2. Run automatic pairing on the remaining entries and audio tracks.
        let freeEntryOffsets = entries.indices.filter { entryToPinned[$0] == nil }
        let freeEntries = freeEntryOffsets.map { entries[$0] }
        let freeAudio = audio.filter { !reservedAudio.contains($0.id) && !released.contains($0.id) }
        let automatic = PairingEngine.pair(entries: freeEntries, audio: freeAudio, normalizer: normalizer, config: config)
        let pairing = PairingResult(
            pairs: automatic.pairs.map {
                PairCandidate(
                    entryIndex: freeEntryOffsets[$0.entryIndex],
                    audioID: $0.audioID,
                    method: $0.method,
                    confidence: $0.confidence
                )
            },
            unmatchedEntryIndices: automatic.unmatchedEntryIndices.map { freeEntryOffsets[$0] },
            unassignedAudioIDs: automatic.unassignedAudioIDs + audio.filter { released.contains($0.id) }.map(\.id)
        )
        let candidateByEntryOffset: [Int: PairCandidate] = Dictionary(
            pairing.pairs.map { ($0.entryIndex, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var articles: [Article] = []
        var placedPinnedIndices = Set<Int>()
        var takenIDs = Set(pinned.map(\.id))

        func derivedID(_ base: String) -> String {
            var candidate = base, suffix = 2
            while takenIDs.contains(candidate) { candidate = "\(base)-\(suffix)"; suffix += 1 }
            takenIDs.insert(candidate)
            return candidate
        }

        // 3. Emit articles from contents entries.
        for (idx, entry) in entries.enumerated() {
            if let pinnedAt = entryToPinned[idx] {
                var kept = pinned[pinnedAt]
                kept.pageSource = kept.pageSource ?? pageSource
                kept.descriptor = entry.descriptor
                if kept.section == nil { kept.section = entry.sectionTitle }
                articles.append(kept)
                placedPinnedIndices.insert(pinnedAt)
                continue
            }
            guard let candidate = candidateByEntryOffset[idx],
                  let track = audio.first(where: { $0.id == candidate.audioID }) else {
                articles.append(Article(
                    id: derivedID("c\(entry.id)"),
                    title: entry.descriptor,
                    section: entry.sectionTitle,
                    descriptor: entry.descriptor,
                    pageStart: entry.page,
                    pageSource: pageSource
                ))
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
                confirmedBy: candidate.method == .title && candidate.confidence >= config.autoConfirmSimilarity ? .auto : nil
            ))
        }

        // 4. Emit standalone articles for unassigned audio tracks.
        for audioID in pairing.unassignedAudioIDs {
            guard let track = audio.first(where: { $0.id == audioID }) else { continue }
            articles.append(Article(
                id: derivedID("a-\(track.id)"),
                title: track.displayName,
                section: track.section,
                audioStart: AudioAnchor(audioId: track.id, sec: 0)
            ))
        }

        // 5. Retain any user-confirmed articles not matched to the current contents list.
        for (index, kept) in pinned.enumerated() where !placedPinnedIndices.contains(index) {
            articles.append(kept)
        }

        return BuildResult(articles: articles, pairing: pairing)
    }

    /// Fallback when no contents list is available: creates one article per audio track while preserving user edits.
    public static func audioOnly(audio: [AudioTrack], existing: [Article] = []) -> [Article] {
        let pinned = existing.filter { $0.confirmedBy == .user }
        return audio.map { track in
            pinned.first { $0.audioStart?.audioId == track.id }
                ?? Article(
                    id: "a-\(track.id)",
                    title: track.displayName,
                    section: track.section,
                    audioStart: AudioAnchor(audioId: track.id, sec: 0)
                )
        }
    }

    /// Marks an individual article as user-confirmed.
    public static func confirm(_ article: inout Article) {
        article.confirmedBy = .user
    }

    /// Marks all unconfirmed articles as user-confirmed.
    public static func confirmAll(_ articles: inout [Article]) {
        for index in articles.indices where articles[index].confirmedBy != .user {
            articles[index].confirmedBy = .user
        }
    }

    /// Unlinks an article's audio track and restores its contents descriptor title when available.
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

    /// Links `article` to `track` (or unlinks when `track == nil`), enforcing 1-to-1 audio ownership.
    /// Cleans up orphan audio-only wrapper articles whose audio was reassigned elsewhere,
    /// and returns detached track IDs so callers can update `Manifest.releasedAudioIDs`.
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

        for index in articles.indices
        where articles[index].id != article.id && articles[index].audioStart?.audioId == track.id {
            unlink(&articles[index])
            detached.append(track.id)
        }
        // Remove empty audio-only wrapper stubs left behind when reassigning an unassigned track.
        articles.removeAll { candidate in
            candidate.id != article.id
                && candidate.pageStart == nil
                && candidate.audioStart == nil
                && candidate.descriptor == nil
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
