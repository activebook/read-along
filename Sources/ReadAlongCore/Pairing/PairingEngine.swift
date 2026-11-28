import Foundation

/// Tunable parameters for article-to-audio pairing, calibrated against real issue samples (see docs/SAMPLE-ANALYSIS.md).
public struct PairingConfig: Hashable, Sendable, Codable {
    /// Minimum title similarity required for automatic confirmation.
    public var autoConfirmSimilarity: Double = 0.90
    /// Minimum title similarity classified as a `.title` match (below this falls back to `.order`).
    public var titleSimilarity: Double = 0.60
    public var nameWeight: Double = 0.40
    public var positionWeight: Double = 0.60
    /// Minimum combined score allowed for a candidate pair.
    public var minPairScore: Double = 0.45
    /// Penalty applied per skipped item to prefer fuller monotonic alignments when scores tie.
    public var skipPenalty: Double = 0.05

    public init() {}
}

public struct PairCandidate: Hashable, Sendable, Identifiable {
    /// Index into the `entries` array passed to `PairingEngine.pair`.
    public var entryIndex: Int
    public var audioID: String
    public var method: PairingMethod
    public var confidence: Double

    public var id: String { "\(entryIndex)-\(audioID)" }

    public init(entryIndex: Int, audioID: String, method: PairingMethod, confidence: Double) {
        self.entryIndex = entryIndex
        self.audioID = audioID
        self.method = method
        self.confidence = confidence
    }
}

public struct PairingResult: Hashable, Sendable {
    public var pairs: [PairCandidate]
    public var unmatchedEntryIndices: [Int]
    public var unassignedAudioIDs: [String]

    public init(pairs: [PairCandidate] = [], unmatchedEntryIndices: [Int] = [], unassignedAudioIDs: [String] = []) {
        self.pairs = pairs
        self.unmatchedEntryIndices = unmatchedEntryIndices
        self.unassignedAudioIDs = unassignedAudioIDs
    }

    public func candidate(entryIndex: Int) -> PairCandidate? {
        pairs.first { $0.entryIndex == entryIndex }
    }
}

/// Pure, deterministic engine that pairs contents entries with audio tracks.
///
/// Operates strictly within normalized section groups using order-preserving monotonic 1-to-1 alignment.
/// Unsectioned items (`section == nil`) are paired only when title similarity meets `titleSimilarity` so
/// unparsed audio files (e.g. `068.mp3`) are never blindly ordered onto unsectioned entries.
public enum PairingEngine {
    public static func pair(
        entries: [ContentsEntry],
        audio: [AudioTrack],
        normalizer: SectionNormalizer = SectionNormalizer(),
        config: PairingConfig = PairingConfig()
    ) -> PairingResult {
        var pairs: [PairCandidate] = []
        var matchedEntries = Set<Int>()
        var matchedAudio = Set<String>()

        let entryGroups = Dictionary(grouping: entries.indices, by: { normalizer.key(for: entries[$0].sectionTitle) })
        let audioGroups = Dictionary(grouping: audio, by: { normalizer.key(for: $0.section) })

        for (key, entryIndices) in entryGroups.sorted(by: { ($0.key ?? "~") < ($1.key ?? "~") }) {
            guard let tracks = audioGroups[key] else { continue }
            let orderedEntries = entryIndices.sorted { lhs, rhs in
                let a = entries[lhs], b = entries[rhs]
                return a.page != b.page ? a.page < b.page : lhs < rhs
            }
            let orderedTracks = tracks.sorted { lhs, rhs in
                let a = (lhs.track ?? Int.max, lhs.title ?? "", lhs.fileName)
                let b = (rhs.track ?? Int.max, rhs.title ?? "", rhs.fileName)
                return a < b
            }

            let n = orderedEntries.count, m = orderedTracks.count
            guard n > 0, m > 0 else { continue }
            let names: [[Double]] = (0..<n).map { (i: Int) -> [Double] in
                (0..<m).map { (j: Int) -> Double in
                    TextSimilarity.score(entries[orderedEntries[i]].descriptor, orderedTracks[j].displayName)
                }
            }
            // Positional prior: items at matching relative indices within the section score higher; reversed orders fall below threshold.
            let positions: [[Double]] = (0..<n).map { i in
                (0..<m).map { j -> Double in
                    1 - abs((Double(i) + 0.5) / Double(n) - (Double(j) + 0.5) / Double(m))
                }
            }
            let isUnsectioned = (key == nil)
            let scores: [[Double]] = (0..<n).map { i in
                (0..<m).map { j -> Double in
                    if isUnsectioned && names[i][j] < config.titleSimilarity { return -1 }
                    return config.nameWeight * names[i][j] + config.positionWeight * positions[i][j]
                }
            }

            for (i, j) in align(scores, config: config) {
                let similarity = names[i][j]
                let byTitle = similarity >= config.titleSimilarity
                if isUnsectioned && !byTitle { continue }
                pairs.append(PairCandidate(
                    entryIndex: orderedEntries[i],
                    audioID: orderedTracks[j].id,
                    method: byTitle ? .title : .order,
                    confidence: byTitle ? similarity : min(0.59, positions[i][j] * 0.59)
                ))
                matchedEntries.insert(orderedEntries[i])
                matchedAudio.insert(orderedTracks[j].id)
            }
        }

        return PairingResult(
            pairs: pairs.sorted { $0.entryIndex < $1.entryIndex },
            unmatchedEntryIndices: entries.indices.filter { !matchedEntries.contains($0) },
            unassignedAudioIDs: audio.filter { !matchedAudio.contains($0.id) }.map(\.id)
        )
    }

    /// Dynamic-programming maximum-weight monotonic 1-to-1 alignment with skip penalties.
    static func align(_ scores: [[Double]], config: PairingConfig) -> [(Int, Int)] {
        guard let firstRow = scores.first, !firstRow.isEmpty else { return [] }
        let n = scores.count, m = firstRow.count
        var best = Array(repeating: Array(repeating: 0.0, count: m + 1), count: n + 1)
        var choice = Array(repeating: Array(repeating: UInt8(0), count: m + 1), count: n + 1)

        for i in 1...n {
            for j in 1...m {
                var value = best[i - 1][j] - config.skipPenalty
                var pick: UInt8 = 1
                if best[i][j - 1] - config.skipPenalty > value {
                    value = best[i][j - 1] - config.skipPenalty
                    pick = 2
                }
                let pair = scores[i - 1][j - 1]
                if pair >= config.minPairScore, best[i - 1][j - 1] + pair > value {
                    value = best[i - 1][j - 1] + pair
                    pick = 0
                }
                best[i][j] = value
                choice[i][j] = pick
            }
        }

        var result: [(Int, Int)] = []
        var i = n, j = m
        while i > 0, j > 0 {
            switch choice[i][j] {
            case 0:
                result.append((i - 1, j - 1))
                i -= 1
                j -= 1
            case 1:
                i -= 1
            default:
                j -= 1
            }
        }
        return result.reversed()
    }
}
