import Testing
import Foundation
@testable import ReadAlongCore

private func entry(_ id: Int, _ section: String?, _ page: Int, _ descriptor: String) -> ContentsEntry {
    ContentsEntry(id: id, sectionTitle: section, page: page, descriptor: descriptor, sourcePage: 3)
}

private func track(_ id: String, _ number: Int?, _ section: String?, _ title: String?) -> AudioTrack {
    AudioTrack(id: id, location: FileLocation(file: "\(id).mp3", isReferenced: false), sha256: nil,
               track: number, section: section, title: title, durationSec: 600)
}

@Test("条目数与音频数相同、名称对不上：按顺序一一配对，标记为待确认")
func pairingByOrder() {
    let entries = [
        entry(0, "Leaders", 7, "America at 250"),
        entry(1, "Leaders", 8, "The government and AI"),
        entry(2, "Leaders", 9, "Shaken Venezuela"),
    ]
    let audio = [
        track("a7", 7, "Leaders", "Fireworks"),
        track("a8", 8, "Leaders", "Rules for supermodels"),
        track("a9", 9, "Leaders", "Turkey and Israel"),
    ]
    let result = PairingEngine.pair(entries: entries, audio: audio)
    #expect(result.pairs.map(\.entryIndex) == [0, 1, 2])
    #expect(result.pairs.map(\.audioID) == ["a7", "a8", "a9"])
    #expect(result.pairs.allSatisfy { $0.method == .order && $0.confidence < 0.6 })
    #expect(result.unmatchedEntryIndices.isEmpty)
    #expect(result.unassignedAudioIDs.isEmpty)
}

@Test("多出来的一条无关目录（没有对应音频）被留下，而不是错配")
func pairingSkipsUnrelatedEntry() {
    let entries = [
        entry(0, "Culture", 83, "Route 66"),
        entry(1, "Culture", 84, "The magic of butterflies"),
        entry(2, "Culture", 86, "The Herculaneum scrolls"),
        entry(3, "Culture", 89, "Statistics on 42 economies"),
    ]
    let audio = [
        track("a83", 83, "Culture", "Route 66"),
        track("a84", 84, "Culture", "Butterflies"),
        track("a86", 86, "Culture", "Herculaneum scrolls"),
    ]
    let result = PairingEngine.pair(entries: entries, audio: audio)
    #expect(result.pairs.map(\.entryIndex) == [0, 1, 2])
    #expect(result.unmatchedEntryIndices == [3])
    #expect(result.unassignedAudioIDs.isEmpty)
    let route = result.pairs[0]
    #expect(route.method == .title && route.confidence == 1)
}

@Test("只在同一板块内配对：同名标题不跨板块")
func pairingStaysInSection() {
    let entries = [
        entry(0, "Leaders", 7, "Wrecking-ball revolution"),
        entry(1, "Britain", 19, "Wrecking-ball revolution"),
    ]
    let result = PairingEngine.pair(entries: entries, audio: [track("a19", 19, "Britain", "Wrecking-ball revolution")])
    #expect(result.pairs.map(\.entryIndex) == [1])
    #expect(result.unmatchedEntryIndices == [0])
}

@Test("顺序相反时，同名的两条不会被交叉配成一对")
func pairingRejectsReversedOrder() {
    let entries = [
        entry(0, "Leaders", 7, "Fireworks"),
        entry(1, "Leaders", 8, "Rules for supermodels"),
    ]
    // 按编号排序后音频是 Rules、Fireworks，与目录顺序相反
    let audio = [
        track("a8", 8, "Leaders", "Fireworks"),
        track("a7", 7, "Leaders", "Rules for supermodels"),
    ]
    let result = PairingEngine.pair(entries: entries, audio: audio)
    let byEntry = Dictionary(uniqueKeysWithValues: result.pairs.map { ($0.entryIndex, $0.audioID) })
    // 同名的两条（条目 0 ↔ a8、条目 1 ↔ a7）没有交叉配对
    #expect(byEntry[0] != "a8")
    #expect(byEntry[1] != "a7")
    // 按位置对上的只能算“顺序”，必须经用户确认
    #expect(result.pairs.allSatisfy { $0.method == .order && $0.confidence < 0.6 })
}

@Test("音频比目录多一条时，名称决定谁被跳过（名称压过位置）")
func pairingTitleBeatsPosition() {
    let entries = [
        entry(0, "Leaders", 7, "Fireworks"),
        entry(1, "Leaders", 8, "Rules for supermodels"),
        entry(2, "Leaders", 9, "Turkey and Israel"),
    ]
    // 第 7 号音频在目录里没有条目。只看位置的话会把三条目录对到前三个音频上
    let audio = [
        track("a7", 7, "Leaders", "Leaders: intro"),
        track("a8", 8, "Leaders", "Fireworks"),
        track("a9", 9, "Leaders", "Rules for supermodels"),
        track("a10", 10, "Leaders", "Turkey and Israel"),
    ]
    let result = PairingEngine.pair(entries: entries, audio: audio)
    let byEntry = Dictionary(uniqueKeysWithValues: result.pairs.map { ($0.entryIndex, $0.audioID) })
    #expect(byEntry == [0: "a8", 1: "a9", 2: "a10"])
    #expect(result.pairs.allSatisfy { $0.method == .title && $0.confidence == 1 })
    #expect(result.unassignedAudioIDs == ["a7"])
}

@Test("板块对不上的音频（没写板块）不参与配对")
func pairingUnknownSection() {
    let entries = [entry(0, "Leaders", 7, "Fireworks")]
    let audio = [
        track("a7", 7, "Leaders", "Fireworks"),
        track("a68", 68, nil, nil),
    ]
    let result = PairingEngine.pair(entries: entries, audio: audio)
    #expect(result.pairs.map(\.audioID) == ["a7"])
    #expect(result.unassignedAudioIDs == ["a68"])
}

@Test("一个目录条目对应两个音频时只配一个，另一个留给用户")
func pairingOneEntryTwoAudio() {
    let entries = [entry(0, "The world this week", 5, "A summary of political and business news")]
    let audio = [
        track("a5", 5, "The world this week", "Politics this week"),
        track("a6", 6, "The world this week", "Business this week"),
    ]
    let result = PairingEngine.pair(entries: entries, audio: audio)
    #expect(result.pairs.count == 1)
    #expect(result.unassignedAudioIDs.count == 1)
}

// MARK: - 生成篇目

@Test("配上的篇目标题取自音频；没配上的音频单独成篇；高置信自动确认")
func builderCombines() {
    let entries = [entry(0, "Culture", 83, "Route 66"), entry(1, "Culture", 84, "The magic of butterflies")]
    let audio = [
        track("a83", 83, "Culture", "Route 66"),
        track("a84", 84, "Culture", "Butterflies"),
        track("a68", 68, nil, nil),
    ]
    let result = ManifestBuilder.build(entries: entries, pageSource: .contents, audio: audio)
    let articles = result.articles
    #expect(articles.map(\.title) == ["Route 66", "Butterflies", "a68"])
    #expect(articles[0].confirmedBy == .auto && articles[0].pairingMethod == .title)
    #expect(articles[1].confirmedBy == nil)
    #expect(articles[2].pageStart == nil && articles[2].audioStart?.audioId == "a68")
}

@Test("用户修正过的篇目在重建时原样保留；用户摘下的音频不会被配给别的篇目")
func builderKeepsPinned() {
    let entries = [entry(0, "Culture", 83, "Route 66"), entry(1, "Culture", 84, "The magic of butterflies")]
    let audio = [
        track("a83", 83, "Culture", "Route 66"),
        track("a84", 84, "Culture", "Butterflies"),
    ]
    // 用户把第 84 页那篇改挂到了 a83（原本属于 Route 66），a84 被摘了下来
    let pinned = Article(id: "c1", title: "我的标题", pageStart: 84, pageSource: .manual,
                         audioStart: AudioAnchor(audioId: "a83", sec: 0), pairingMethod: .manual, confirmedBy: .user)
    let result = ManifestBuilder.build(entries: entries, pageSource: .contents, audio: audio,
                                       existing: [pinned], releasedAudioIDs: ["a84"])
    let byPage = Dictionary(uniqueKeysWithValues: result.articles.map { ($0.pageStart ?? -1, $0) })
    #expect(byPage[84]?.title == "我的标题")
    #expect(byPage[84]?.audioStart?.audioId == "a83")
    #expect(byPage[83]?.audioStart == nil)
    #expect(byPage[83]?.title == "Route 66")
    #expect(result.pairing.unassignedAudioIDs == ["a84"])
    #expect(result.articles.contains { $0.id == "a-a84" && $0.pageStart == nil })
}

@Test("没有目录时一个音频就是一篇，用户定过的保留")
func builderAudioOnly() {
    let audio = [track("a1", 1, "Leaders", "Fireworks")]
    let pinned = Article(id: "x", title: "改过的名字", pageStart: 9, pageSource: .manual,
                         audioStart: AudioAnchor(audioId: "a1", sec: 0), confirmedBy: .user)
    #expect(ManifestBuilder.audioOnly(audio: audio).map(\.title) == ["Fireworks"])
    let kept = ManifestBuilder.audioOnly(audio: audio, existing: [pinned])
    #expect(kept.map(\.title) == ["改过的名字"] && kept[0].pageStart == 9)
}

@Test("取消关联后标题退回目录描述；手工关联会从别处摘走同一条音频并报告")
func builderLinkUnlink() {
    var articles = [
        Article(id: "c0", title: "Fireworks", descriptor: "Wrecking-ball", pageStart: 7,
                audioStart: AudioAnchor(audioId: "a7", sec: 0), confirmedBy: .auto),
        Article(id: "c1", title: "Rules", pageStart: 8),
    ]

    // 把 a7 手工挂到 c1 上：c0 失去它，标题退回目录描述
    var target = articles[1]
    let detached = ManifestBuilder.link(&target, to: track("a7", 7, "Leaders", "Fireworks"), in: &articles)
    #expect(detached == ["a7"])
    let former = articles.first { $0.id == "c0" }!
    #expect(former.audioStart == nil && former.title == "Wrecking-ball" && former.confirmedBy == .user)
    let linked = articles.filter { $0.id == "c1" }
    #expect(linked.count == 1)
    #expect(linked[0].audioStart?.audioId == "a7" && linked[0].pairingMethod == .manual && linked[0].title == "Rules")

    // 再解除：篇目本身保留，只摘音频
    var released = linked[0]
    #expect(ManifestBuilder.link(&released, to: nil, in: &articles) == ["a7"])
    #expect(articles.filter { $0.id == "c1" }.count == 1)
}

@Test("用户改过起始页的篇目：重建后保留，原目录条目不会凭空多出一篇")
func builderKeepsMovedArticle() {
    let entries = [entry(0, "Leaders", 7, "America at 250"), entry(1, "Leaders", 8, "The government and AI")]
    let audio = [track("a7", 7, "Leaders", "America at 250"), track("a8", 8, "Leaders", "The government and AI")]
    let first = ManifestBuilder.build(entries: entries, pageSource: .contents, audio: audio)

    // 目录写的是第 7 页，实际从封面后第 2 页就开始了
    var moved = first.articles
    moved[0].pageStart = 2
    moved[0].pageSource = .manual
    moved[0].confirmedBy = .user
    let rebuilt = ManifestBuilder.build(entries: entries, pageSource: .contents, audio: audio, existing: moved)
    #expect(rebuilt.articles.count == 2)
    #expect(rebuilt.articles[0].id == moved[0].id && rebuilt.articles[0].pageStart == 2)
    #expect(rebuilt.articles[0].audioStart?.audioId == "a7")
    #expect(rebuilt.articles[1].audioStart?.audioId == "a8")
    // 没有音频被重复分配，也没有篇目落在被改走的那一页上
    #expect(!rebuilt.articles.contains { $0.pageStart == 7 })
}

@Test("目录重新提取、条目顺序和页码都变了：用户篇目靠描述对回去，id 不冲突")
func builderSurvivesRenumberedEntries() {
    // 旧提取里这一篇是第 5 条、在第 84 页；新提取里它排到了后面，页码也认错成了第 85 页，
    // 而第 84 页现在是另一篇。新提取里那一篇的编号恰好会生成和用户篇目相同的 id。
    let pinned = Article(id: "c5", title: "改过的名字", descriptor: "The magic of butterflies", pageStart: 84,
                         pageSource: .manual, confirmedBy: .user)
    let renumbered = [entry(4, "Culture", 83, "Route 66"), entry(5, "Culture", 84, "Butterfly farming")]
    let result = ManifestBuilder.build(entries: renumbered, pageSource: .contents, audio: [], existing: [pinned])
    #expect(result.articles.count == 3)
    let kept = result.articles.first { $0.title == "改过的名字" }
    #expect(kept?.id == "c5" && kept?.pageStart == 84)
    #expect(result.articles.contains { $0.descriptor == "Butterfly farming" && $0.id != "c5" })
    #expect(result.articles.contains { $0.pageStart == 83 })
    #expect(Set(result.articles.map(\.id)).count == result.articles.count)
}

@Test("目录里找不到对应条目的用户篇目：原样保留")
func builderKeepsOrphanedArticle() {
    let pinned = Article(id: "c9", title: "手动加的", pageStart: 90, pageSource: .manual, confirmedBy: .user)
    let result = ManifestBuilder.build(entries: [entry(0, "Culture", 84, "Route 66")], pageSource: .contents,
                                       audio: [], existing: [pinned])
    #expect(result.articles.contains { $0.id == "c9" && $0.pageStart == 90 })
}
