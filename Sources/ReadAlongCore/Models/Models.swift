import Foundation

// MARK: - 枚举

/// 篇目起始页的来源
public enum PageSource: String, Codable, Sendable, Hashable, CaseIterable {
    /// PDF 自带书签（大纲）
    case outline
    /// 目录页文字层
    case contents
    /// 目录页 OCR
    case contentsOCR = "contents-ocr"
    /// 用户手工指定（⌘P）
    case manual
}

/// 篇目与音频的配对方式
public enum PairingMethod: String, Codable, Sendable, Hashable {
    /// 名称相似度达标
    case title
    /// 仅凭板块内顺序
    case order
    /// 用户手工关联
    case manual
    /// 从旧版本数据带入
    case imported
}

/// 这条配对由谁确认
public enum ConfirmedBy: String, Codable, Sendable, Hashable {
    case auto
    case user
}

// MARK: - 值对象

/// 音频内的一个时间点（某个音频文件的第几秒）
public struct AudioAnchor: Codable, Hashable, Sendable {
    public var audioId: String
    public var sec: Double

    public init(audioId: String, sec: Double) {
        self.audioId = audioId
        self.sec = sec
    }
}

/// 文件在库里的位置。复制进库时 `file` 是相对读物目录的路径；引用时是绝对路径。
public struct FileLocation: Codable, Hashable, Sendable {
    public var file: String
    public var isReferenced: Bool

    public init(file: String, isReferenced: Bool) {
        self.file = file
        self.isReferenced = isReferenced
    }
}

public struct PDFReference: Codable, Hashable, Sendable {
    public var location: FileLocation
    public var sha256: String?
    public var pageCount: Int
    public var hasTextLayer: Bool

    public init(location: FileLocation, sha256: String?, pageCount: Int, hasTextLayer: Bool) {
        self.location = location
        self.sha256 = sha256
        self.pageCount = pageCount
        self.hasTextLayer = hasTextLayer
    }
}

public struct AudioTrack: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var location: FileLocation
    public var sha256: String?
    public var track: Int?
    public var section: String?
    public var title: String?
    public var durationSec: Double?

    public init(id: String, location: FileLocation, sha256: String?, track: Int?, section: String?, title: String?, durationSec: Double?) {
        self.id = id
        self.location = location
        self.sha256 = sha256
        self.track = track
        self.section = section
        self.title = title
        self.durationSec = durationSec
    }

    /// 文件名（含扩展名）
    public var fileName: String { (location.file as NSString).lastPathComponent }

    /// 文件名去掉扩展名
    public var fileStem: String { (fileName as NSString).deletingPathExtension }

    /// 列表里显示的名字：优先用文件名里解析出的标题
    public var displayName: String { title ?? fileStem }
}

/// 一篇可定位的内容：页起点和音频起点二者至少有其一，也可以都有。
public struct Article: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var section: String?
    /// 目录页上这一条的描述
    public var descriptor: String?
    /// 起始页（物理页码，从 1 开始）
    public var pageStart: Int?
    public var pageSource: PageSource?
    public var audioStart: AudioAnchor?
    public var pairingMethod: PairingMethod?
    public var confidence: Double?
    public var confirmedBy: ConfirmedBy?
    /// 用户在确认页标记“这不是一篇”
    public var isIgnored: Bool

    public init(id: String, title: String, section: String? = nil, descriptor: String? = nil,
                pageStart: Int? = nil, pageSource: PageSource? = nil, audioStart: AudioAnchor? = nil,
                pairingMethod: PairingMethod? = nil, confidence: Double? = nil,
                confirmedBy: ConfirmedBy? = nil, isIgnored: Bool = false) {
        self.id = id
        self.title = title
        self.section = section
        self.descriptor = descriptor
        self.pageStart = pageStart
        self.pageSource = pageSource
        self.audioStart = audioStart
        self.pairingMethod = pairingMethod
        self.confidence = confidence
        self.confirmedBy = confirmedBy
        self.isIgnored = isIgnored
    }

    public var hasAudio: Bool { audioStart != nil }

    /// 未经用户确认的配对
    public var needsConfirmation: Bool { confirmedBy != .user }
}

// MARK: - 读物清单

/// 一个读物的全部持久化数据：PDF、音频、篇目。只存每篇的起点，终点由相邻篇目推导。
public struct Manifest: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var id: String
    public var title: String
    public var createdAt: Date
    public var modifiedAt: Date
    public var pdf: PDFReference
    /// 目录页的物理页码（用于“跳到目录”与排查）
    public var contentsPages: [Int]
    public var audio: [AudioTrack]
    public var articles: [Article]
    /// 用户主动从篇目上摘下来的音频。重建配对时不再自动配回去，留在“未分配”里等人处理。
    public var releasedAudioIDs: [String]

    public init(id: String, title: String, createdAt: Date = Timestamp.now(), modifiedAt: Date = Timestamp.now(),
                pdf: PDFReference, contentsPages: [Int] = [], audio: [AudioTrack] = [], articles: [Article] = [],
                releasedAudioIDs: [String] = []) {
        self.schemaVersion = Self.currentSchemaVersion
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.pdf = pdf
        self.contentsPages = contentsPages
        self.audio = audio
        self.articles = articles
        self.releasedAudioIDs = releasedAudioIDs
    }

    // 后加的字段在旧数据里缺失时取默认值
    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, title, createdAt, modifiedAt, pdf, contentsPages, audio, articles, releasedAudioIDs
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        modifiedAt = try values.decode(Date.self, forKey: .modifiedAt)
        pdf = try values.decode(PDFReference.self, forKey: .pdf)
        contentsPages = try values.decodeIfPresent([Int].self, forKey: .contentsPages) ?? []
        audio = try values.decodeIfPresent([AudioTrack].self, forKey: .audio) ?? []
        articles = try values.decodeIfPresent([Article].self, forKey: .articles) ?? []
        releasedAudioIDs = try values.decodeIfPresent([String].self, forKey: .releasedAudioIDs) ?? []
    }

    // MARK: 查询

    public func article(id: String) -> Article? { articles.first { $0.id == id } }

    public func track(id: String) -> AudioTrack? { audio.first { $0.id == id } }

    public func track(named fileName: String) -> AudioTrack? {
        audio.first { $0.location.file == fileName }
    }

    /// 不被忽略的篇目，按阅读顺序：先按起始页，没有页的排在后面并按音频顺序
    public var visibleArticles: [Article] { orderedArticles.filter { !$0.isIgnored } }

    public var orderedArticles: [Article] {
        articles.enumerated()
            .sorted { lhs, rhs in
                let a = sortKey(lhs.element), b = sortKey(rhs.element)
                return a != b ? a < b : lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    /// (起始页, 音频序号, 下标)；缺省值足够大，保证“没有页/没有音频”的排在后面
    private func sortKey(_ article: Article) -> (page: Int, audio: Int) {
        (article.pageStart ?? Int.max, article.audioStart.flatMap { audioIndex[$0.audioId] } ?? Int.max)
    }

    /// 音频播放顺序：先按编号，再按标题
    public var orderedAudio: [AudioTrack] {
        audio.sorted { lhs, rhs in
            let a = (lhs.track ?? Int.max, lhs.title ?? "", lhs.fileName)
            let b = (rhs.track ?? Int.max, rhs.title ?? "", rhs.fileName)
            return a < b
        }
    }

    private var audioIndex: [String: Int] {
        Dictionary(uniqueKeysWithValues: orderedAudio.enumerated().map { ($1.id, $0) })
    }

    // MARK: 推导范围

    /// 这一篇的最后一页 = 下一篇有页码的篇目的起始页减 1；没有下一篇就是 PDF 最后一页
    public func pageEnd(of article: Article) -> Int? {
        guard let start = article.pageStart else { return nil }
        let next = orderedArticles.compactMap(\.pageStart).first { $0 > start }
        return (next ?? pdf.pageCount + 1) - 1
    }

    /// 这一篇音频的终点 = 同一音频里下一篇的起点；否则是本文件的时长
    public func audioEnd(of article: Article) -> AudioAnchor? {
        guard let start = article.audioStart, let duration = track(id: start.audioId)?.durationSec else { return nil }
        let order = orderedAudio.map(\.id)
        guard let index = order.firstIndex(of: start.audioId) else { return nil }
        let later = orderedArticles.filter { a in
            guard let anchor = a.audioStart else { return false }
            guard let i = order.firstIndex(of: anchor.audioId) else { return false }
            return i > index || (i == index && anchor.sec > start.sec)
        }
        if let nextFile = later.min(by: { lhs, rhs in
            (order.firstIndex(of: lhs.audioStart!.audioId)!, lhs.audioStart!.sec)
                < (order.firstIndex(of: rhs.audioStart!.audioId)!, rhs.audioStart!.sec)
        }), let anchor = nextFile.audioStart, anchor.audioId == start.audioId {
            return anchor
        }
        return AudioAnchor(audioId: start.audioId, sec: duration)
    }

    /// 起始页包含这一页的篇目
    public func article(containingPage page: Int) -> Article? {
        orderedArticles.first { article in
            guard let start = article.pageStart else { return false }
            return (start...(pageEnd(of: article) ?? start)).contains(page)
        }
    }

    /// 按“板块”分组，顺序沿用阅读顺序里的首次出现
    public var sections: [(title: String?, articles: [Article])] {
        var order: [String?] = []
        var groups: [String?: [Article]] = [:]
        for article in visibleArticles {
            let key = article.section
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(article)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }
}
