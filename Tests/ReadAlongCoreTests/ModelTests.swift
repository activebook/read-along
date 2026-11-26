import Testing
import Foundation
@testable import ReadAlongCore

private let tracks = [
    AudioTrack(id: "a7", location: FileLocation(file: "audio/007.mp3", isReferenced: false), sha256: nil,
               track: 7, section: "Leaders", title: "Fireworks", durationSec: 100),
    AudioTrack(id: "a9", location: FileLocation(file: "audio/009.mp3", isReferenced: false), sha256: nil,
               track: 9, section: "Leaders", title: "Turkey and Israel", durationSec: 200),
]

private func makeManifest() -> Manifest {
    // 日期取整到毫秒：落盘格式（ISO-8601 带小数秒）的精度就是毫秒
    Manifest(
        id: "issue-test", title: "测试读物",
        createdAt: Date(timeIntervalSince1970: 1_700_000_000.25),
        modifiedAt: Date(timeIntervalSince1970: 1_700_000_001.5),
        pdf: PDFReference(location: FileLocation(file: "x.pdf", isReferenced: false), sha256: "abc",
                          pageCount: 92, hasTextLayer: true),
        contentsPages: [3, 4],
        audio: tracks.reversed(),
        articles: [
            // 故意乱序、带一个被忽略的
            Article(id: "c1", title: "Turkey and Israel", section: "Leaders", pageStart: 9,
                    pageSource: .contents, audioStart: AudioAnchor(audioId: "a9", sec: 0), confirmedBy: .auto),
            Article(id: "c0", title: "Fireworks", section: "Leaders", pageStart: 7,
                    pageSource: .contents, audioStart: AudioAnchor(audioId: "a7", sec: 0), confirmedBy: .auto),
            Article(id: "c2", title: "广告", pageStart: 6, isIgnored: true),
            Article(id: "a68", title: "068", audioStart: AudioAnchor(audioId: "a68", sec: 0)),
        ])
}

@Test("阅读顺序：先按页，没有页的按音频顺序排在后面；忽略的不显示")
func manifestOrdering() {
    let manifest = makeManifest()
    #expect(manifest.orderedArticles.map(\.id) == ["c2", "c0", "c1", "a68"])
    #expect(manifest.visibleArticles.map(\.id) == ["c0", "c1", "a68"])
    #expect(manifest.orderedAudio.map(\.id) == ["a7", "a9"])
}

@Test("页范围与音频终点由相邻篇目推导")
func manifestRanges() {
    let manifest = makeManifest()
    let fireworks = manifest.article(id: "c0")!
    let turkey = manifest.article(id: "c1")!
    #expect(manifest.pageEnd(of: fireworks) == 8)
    #expect(manifest.pageEnd(of: turkey) == 92)
    #expect(manifest.audioEnd(of: fireworks) == AudioAnchor(audioId: "a7", sec: 100))
    #expect(manifest.audioEnd(of: turkey) == AudioAnchor(audioId: "a9", sec: 200))
    #expect(manifest.pageEnd(of: manifest.article(id: "a68")!) == nil)
    #expect(manifest.article(containingPage: 8)?.id == "c0")
    #expect(manifest.article(containingPage: 60)?.id == "c1")
    #expect(manifest.article(containingPage: 5) == nil)
}

@Test("同一音频里的两篇：前一篇的终点是后一篇的起点")
func manifestAudioRangeSharedFile() {
    var manifest = makeManifest()
    manifest.articles.append(Article(id: "c3", title: "第二篇", pageStart: 20,
                                     audioStart: AudioAnchor(audioId: "a9", sec: 120)))
    #expect(manifest.audioEnd(of: manifest.article(id: "c1")!) == AudioAnchor(audioId: "a9", sec: 120))
    #expect(manifest.audioEnd(of: manifest.article(id: "c3")!) == AudioAnchor(audioId: "a9", sec: 200))
}

@Test("按板块分组")
func manifestSections() {
    let groups = makeManifest().sections
    #expect(groups.map(\.title) == ["Leaders", nil])
    #expect(groups[0].articles.map(\.id) == ["c0", "c1"])
}

@Test("manifest 可完整序列化并读回，schema 版本为 1")
func manifestCodableRoundTrip() throws {
    let manifest = makeManifest()
    let data = try FileStore.makeEncoder().encode(manifest)
    let decoded = try FileStore.makeDecoder().decode(Manifest.self, from: data)
    #expect(decoded == manifest)
    #expect(decoded.schemaVersion == 1)
    #expect(decoded.visibleArticles.count == 3)
}

@Test("应用状态落盘再读回；文件不存在时给默认值")
func appStateStore() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ra-state-\(UUID().uuidString)")
    let paths = AppPaths(libraryDirectory: root.appendingPathComponent("lib"), applicationSupportDirectory: root.appendingPathComponent("state"))
    let store = AppStateStore(paths: paths)
    #expect(store.load() == AppState())

    var state = AppState(recentIssueID: "issue-1", settings: Settings())
    state.settings.playbackRate = 1.5
    state.progress["issue-1"] = ReadingProgress(issueID: "issue-1", page: 12, audioID: "a7", audioSec: 33,
                                                updatedAt: Date(timeIntervalSince1970: 1_700_000_000.25))
    try store.save(state)
    #expect(store.load() == state)
}

@Test("库目录：只有带 manifest 的文件夹算读物，引用模式下按绝对路径解析")
func libraryStore() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ra-lib-\(UUID().uuidString)")
    let paths = AppPaths(libraryDirectory: root, applicationSupportDirectory: root.appendingPathComponent("state"))
    let library = LibraryStore(paths: paths)
    try FileManager.default.createDirectory(at: paths.issueDirectory("not-an-issue"), withIntermediateDirectories: true)
    #expect(library.issueIDs().isEmpty)

    var manifest = makeManifest()
    manifest.pdf.location = FileLocation(file: "/tmp/somewhere/x.pdf", isReferenced: true)
    try library.saveManifest(manifest)
    #expect(library.issueIDs() == ["issue-test"])
    #expect(library.summaries().first?.articleCount == 3)
    #expect(library.pdfURL(manifest).path == "/tmp/somewhere/x.pdf")
    #expect(library.audioURL(tracks[0], in: manifest.id).path.hasSuffix("/issue-test/audio/007.mp3"))
    let loaded = try library.loadManifest(id: "issue-test")
    #expect(loaded == manifest)
}

@Test("时间显示")
func timeFormat() {
    #expect(TimeFormat.clock(0) == "0:00")
    #expect(TimeFormat.clock(59.9) == "0:59")
    #expect(TimeFormat.clock(1412) == "23:32")
    #expect(TimeFormat.clock(3661) == "1:01:01")
    #expect(TimeFormat.clock(.nan) == "0:00")
}

@Test("时间戳只精确到毫秒：带微秒的时间落盘读回后仍然相等")
func timestampIsMillisecondPrecision() throws {
    // Date() 带到微秒，而落盘格式只留毫秒。上面的往返测试用的是“恰好”落在毫秒上的时间，
    // 把这个差异掩盖了——真实导入出来的读物读回后并不相等。
    let precise = Date(timeIntervalSince1970: 1_700_000_000.123456)
    #expect(Timestamp.now(precise).timeIntervalSince1970 == 1_700_000_000.123)

    var manifest = makeManifest()
    manifest.createdAt = Timestamp.now(precise)
    manifest.modifiedAt = Timestamp.now()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ra-ts-\(UUID().uuidString)")
    let library = LibraryStore(paths: AppPaths(libraryDirectory: root, applicationSupportDirectory: root.appendingPathComponent("state")))
    try library.saveManifest(manifest)
    #expect(try library.loadManifest(id: manifest.id) == manifest)
}
