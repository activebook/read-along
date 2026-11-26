import Foundation

/// 配对算法的可调参数。阈值来自真实样本的验证（见 docs/SAMPLE-ANALYSIS.md）。
public struct PairingConfig: Hashable, Sendable, Codable {
    /// 名称相似度 ≥ 这个值：自动确认
    public var autoConfirmSimilarity: Double = 0.90
    /// 名称相似度 ≥ 这个值：按“名称”配对，否则按“顺序”
    public var titleSimilarity: Double = 0.60
    public var nameWeight: Double = 0.40
    public var positionWeight: Double = 0.60
    /// 一对的综合分低于它就不配，宁可两边都留着让人处理
    public var minPairScore: Double = 0.45
    /// 每跳过一个条目扣的分，只用来在同样多的配对之间偏好少跳过的方案
    public var skipPenalty: Double = 0.05

    public init() {}
}

public struct PairCandidate: Hashable, Sendable, Identifiable {
    /// 在传入的 `entries` 数组里的下标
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

/// 目录条目 ↔ 音频文件 配对。
///
/// 只在同一个板块内配对；板块内做“保持顺序的一对一对齐”（允许跳过），
/// 每一对的分 = 名称相似度 × 权重 + 位置先验 × 权重。
/// 名称常常对不上（目录写的是副标题，文件名写的是栏目名），所以位置是主力、名称用来定谁跳过。
/// 纯函数：不读文件、不联网、不依赖时间。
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
            // 位置先验：两条在各自序列里的相对位置越接近越高。顺序相反的候选会低到配不上。
            let positions: [[Double]] = (0..<n).map { i in
                (0..<m).map { j -> Double in
                    1 - abs((Double(i) + 0.5) / Double(n) - (Double(j) + 0.5) / Double(m))
                }
            }
            let scores: [[Double]] = (0..<n).map { i in
                (0..<m).map { j -> Double in config.nameWeight * names[i][j] + config.positionWeight * positions[i][j] }
            }

            for (i, j) in align(scores, config: config) {
                let similarity = names[i][j]
                let byTitle = similarity >= config.titleSimilarity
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

    /// 最大权和的保序一对一匹配（动态规划）。分低于 `minPairScore` 的一对不允许匹配。
    static func align(_ scores: [[Double]], config: PairingConfig) -> [(Int, Int)] {
        let n = scores.count, m = scores[0].count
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
