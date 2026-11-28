import Testing
import Foundation
@testable import ReadAlongCore

private func entry(_ id: Int, _ section: String?, _ page: Int, _ descriptor: String) -> ContentsEntry {
    ContentsEntry(id: id, sectionTitle: section, page: page, descriptor: descriptor, sourcePage: 3)
}

private func track(_ id: String, _ number: Int?, _ section: String?, _ title: String?) -> AudioTrack {
    AudioTrack(
        id: id,
        location: FileLocation(file: "\(id).mp3", isReferenced: false),
        sha256: nil,
        track: number,
        section: section,
        title: title,
        durationSec: 600
    )
}

@Suite("Pairing Engine & Manifest Builder")
struct PairingTests {
    @Test("Matches diverging titles within a section by order and marks them for confirmation")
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

    @Test("Leaves un-narrated contents entry unmatched instead of misaligning")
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

    @Test("Pairs strictly within normalized sections and never across sections")
    func pairingStaysInSection() {
        let entries = [
            entry(0, "Leaders", 7, "Wrecking-ball revolution"),
            entry(1, "Britain", 19, "Wrecking-ball revolution"),
        ]
        let result = PairingEngine.pair(entries: entries, audio: [track("a19", 19, "Britain", "Wrecking-ball revolution")])
        #expect(result.pairs.map(\.entryIndex) == [1])
        #expect(result.unmatchedEntryIndices == [0])
    }

    @Test("Monotonic order constraint prevents crossing matches when sequences are reversed")
    func pairingRejectsReversedOrder() {
        let entries = [
            entry(0, "Leaders", 7, "Fireworks"),
            entry(1, "Leaders", 8, "Rules for supermodels"),
        ]
        let audio = [
            track("a8", 8, "Leaders", "Fireworks"),
            track("a7", 7, "Leaders", "Rules for supermodels"),
        ]
        let result = PairingEngine.pair(entries: entries, audio: audio)
        let byEntry = Dictionary(uniqueKeysWithValues: result.pairs.map { ($0.entryIndex, $0.audioID) })
        #expect(byEntry[0] != "a8")
        #expect(byEntry[1] != "a7")
        #expect(result.pairs.allSatisfy { $0.method == .order && $0.confidence < 0.6 })
    }

    @Test("Title similarity overrides positional offset when extra audio exists")
    func pairingTitleBeatsPosition() {
        let entries = [
            entry(0, "Leaders", 7, "Fireworks"),
            entry(1, "Leaders", 8, "Rules for supermodels"),
            entry(2, "Leaders", 9, "Turkey and Israel"),
        ]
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

    @Test("Unparsed sectionless audio tracks remain unassigned rather than pairing by order")
    func pairingUnsectionedNeverFallsBackToOrder() {
        let entries = [
            entry(0, nil, 1, "Preface"),
            entry(1, nil, 5, "Chapter One: Dawn"),
        ]
        let audio = [
            track("a68", 68, nil, nil),
            track("a2", 2, nil, "Chapter One: Dawn"),
        ]
        let result = PairingEngine.pair(entries: entries, audio: audio)
        #expect(result.pairs.map(\.entryIndex) == [1])
        #expect(result.pairs.map(\.audioID) == ["a2"])
        #expect(result.pairs.allSatisfy { $0.method == .title })
        #expect(result.unmatchedEntryIndices == [0])
        #expect(result.unassignedAudioIDs == ["a68"])
    }

    @Test("PairingEngine.align safely handles empty score matrices")
    func pairingAlignHandlesEmptyMatrix() {
        #expect(PairingEngine.align([], config: .init()).isEmpty)
        #expect(PairingEngine.align([[]], config: .init()).isEmpty)
    }

    @Test("When one contents entry maps to two audio tracks, pairs one and leaves the other unassigned")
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

    // MARK: - ManifestBuilder

    @Test("Combines paired titles, unassigned audio articles, and auto-confirmed high-confidence matches")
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

    @Test("Preserves user-confirmed edits across rebuilds and keeps released audio unassigned")
    func builderKeepsPinned() {
        let entries = [entry(0, "Culture", 83, "Route 66"), entry(1, "Culture", 84, "The magic of butterflies")]
        let audio = [
            track("a83", 83, "Culture", "Route 66"),
            track("a84", 84, "Culture", "Butterflies"),
        ]
        let pinned = Article(
            id: "c1",
            title: "Custom Title",
            pageStart: 84,
            pageSource: .manual,
            audioStart: AudioAnchor(audioId: "a83", sec: 0),
            pairingMethod: .manual,
            confirmedBy: .user
        )
        let result = ManifestBuilder.build(
            entries: entries,
            pageSource: .contents,
            audio: audio,
            existing: [pinned],
            releasedAudioIDs: ["a84"]
        )
        let byPage = Dictionary(uniqueKeysWithValues: result.articles.map { ($0.pageStart ?? -1, $0) })
        #expect(byPage[84]?.title == "Custom Title")
        #expect(byPage[84]?.audioStart?.audioId == "a83")
        #expect(byPage[83]?.audioStart == nil)
        #expect(byPage[83]?.title == "Route 66")
        #expect(result.pairing.unassignedAudioIDs == ["a84"])
        #expect(result.articles.contains { $0.id == "a-a84" && $0.pageStart == nil })
    }

    @Test("Builds audio-only fallback articles while keeping user-pinned edits")
    func builderAudioOnly() {
        let audio = [track("a1", 1, "Leaders", "Fireworks")]
        let pinned = Article(
            id: "x",
            title: "Renamed Title",
            pageStart: 9,
            pageSource: .manual,
            audioStart: AudioAnchor(audioId: "a1", sec: 0),
            confirmedBy: .user
        )
        #expect(ManifestBuilder.audioOnly(audio: audio).map(\.title) == ["Fireworks"])
        let kept = ManifestBuilder.audioOnly(audio: audio, existing: [pinned])
        #expect(kept.map(\.title) == ["Renamed Title"] && kept[0].pageStart == 9)
    }

    @Test("Unlinking restores descriptor title; linking detaches prior owner and removes empty audio-only stubs")
    func builderLinkUnlink() {
        var articles = [
            Article(
                id: "c0",
                title: "Fireworks",
                descriptor: "Wrecking-ball",
                pageStart: 7,
                audioStart: AudioAnchor(audioId: "a7", sec: 0),
                confirmedBy: .auto
            ),
            Article(id: "c1", title: "Rules", pageStart: 8),
            Article(id: "a-a9", title: "Track 9", audioStart: AudioAnchor(audioId: "a9", sec: 0)),
        ]

        var target = articles[1]
        let detached = ManifestBuilder.link(&target, to: track("a7", 7, "Leaders", "Fireworks"), in: &articles)
        #expect(detached == ["a7"])
        let former = articles.first { $0.id == "c0" }!
        #expect(former.audioStart == nil && former.title == "Wrecking-ball" && former.confirmedBy == .user)
        let linked = articles.filter { $0.id == "c1" }
        #expect(linked.count == 1)
        #expect(linked[0].audioStart?.audioId == "a7" && linked[0].pairingMethod == .manual && linked[0].title == "Rules")

        // Assigning an unassigned audio-only stub track onto c0 removes the orphan a-a9 wrapper.
        var target0 = former
        _ = ManifestBuilder.link(&target0, to: track("a9", 9, "Leaders", "Track 9"), in: &articles)
        #expect(!articles.contains { $0.id == "a-a9" })

        var released = articles.first { $0.id == "c1" }!
        #expect(ManifestBuilder.link(&released, to: nil, in: &articles) == ["a7"])
        #expect(articles.filter { $0.id == "c1" }.count == 1)
    }

    @Test("Moved start pages are preserved across rebuilds without duplicating entries")
    func builderKeepsMovedArticle() {
        let entries = [entry(0, "Leaders", 7, "America at 250"), entry(1, "Leaders", 8, "The government and AI")]
        let audio = [track("a7", 7, "Leaders", "America at 250"), track("a8", 8, "Leaders", "The government and AI")]
        let first = ManifestBuilder.build(entries: entries, pageSource: .contents, audio: audio)

        var moved = first.articles
        moved[0].pageStart = 2
        moved[0].pageSource = .manual
        moved[0].confirmedBy = .user
        let rebuilt = ManifestBuilder.build(entries: entries, pageSource: .contents, audio: audio, existing: moved)
        #expect(rebuilt.articles.count == 2)
        #expect(rebuilt.articles[0].id == moved[0].id && rebuilt.articles[0].pageStart == 2)
        #expect(rebuilt.articles[0].audioStart?.audioId == "a7")
        #expect(rebuilt.articles[1].audioStart?.audioId == "a8")
        #expect(!rebuilt.articles.contains { $0.pageStart == 7 })
    }

    @Test("Re-extracted renumbered contents preserve user articles 1-to-1 with unique IDs")
    func builderSurvivesRenumberedEntries() {
        let pinned = Article(
            id: "c5",
            title: "Custom Name",
            descriptor: "The magic of butterflies",
            pageStart: 84,
            pageSource: .manual,
            confirmedBy: .user
        )
        let renumbered = [entry(4, "Culture", 83, "Route 66"), entry(5, "Culture", 84, "Butterfly farming")]
        let result = ManifestBuilder.build(entries: renumbered, pageSource: .contents, audio: [], existing: [pinned])
        #expect(result.articles.count == 3)
        let kept = result.articles.first { $0.title == "Custom Name" }
        #expect(kept?.id == "c5" && kept?.pageStart == 84)
        #expect(result.articles.contains { $0.descriptor == "Butterfly farming" && $0.id != "c5" })
        #expect(Set(result.articles.map(\.id)).count == result.articles.count)

        // Duplicate identical descriptors never cause one pinned item to claim multiple entries.
        let dupEntries = [entry(0, "Letters", 12, "Letters"), entry(1, "Letters", 80, "Letters")]
        let dupPinned = Article(
            id: "c0",
            title: "Pinned Letter",
            descriptor: "Letters",
            pageStart: 12,
            pageSource: .contents,
            confirmedBy: .user
        )
        let dupBuilt = ManifestBuilder.build(entries: dupEntries, pageSource: .contents, audio: [], existing: [dupPinned])
        #expect(dupBuilt.articles.count == 2)
        #expect(Set(dupBuilt.articles.map(\.id)).count == 2)
    }

    @Test("User-confirmed articles missing from newly extracted contents are retained")
    func builderKeepsOrphanedArticle() {
        let pinned = Article(id: "c9", title: "Manual Entry", pageStart: 90, pageSource: .manual, confirmedBy: .user)
        let result = ManifestBuilder.build(
            entries: [entry(0, "Culture", 84, "Route 66")],
            pageSource: .contents,
            audio: [],
            existing: [pinned]
        )
        #expect(result.articles.contains { $0.id == "c9" && $0.pageStart == 90 })
    }
}
