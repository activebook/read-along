import Foundation

// MARK: - Enumerations

/// Origin of an article's starting page.
public enum PageSource: String, Codable, Sendable, Hashable, CaseIterable {
    /// Embedded PDF outline (bookmarks).
    case outline
    /// Text layer of the contents page(s).
    case contents
    /// Vision OCR on the contents page(s).
    case contentsOCR = "contents-ocr"
    /// Manually assigned by the user (e.g. via ⌘P).
    case manual
}

/// How an article was paired with an audio track.
public enum PairingMethod: String, Codable, Sendable, Hashable {
    /// Matched by title/descriptor similarity within a section.
    case title
    /// Inferred from sequence order within a section.
    case order
    /// Linked manually by the user.
    case manual
    /// Carried over from imported/legacy data.
    case imported
}

/// Who confirmed the pairing.
public enum ConfirmedBy: String, Codable, Sendable, Hashable {
    case auto
    case user
}

// MARK: - Value Types

/// A point inside an audio file (track ID + offset in seconds).
public struct AudioAnchor: Codable, Hashable, Sendable {
    public var audioId: String
    public var sec: Double

    public init(audioId: String, sec: Double) {
        self.audioId = audioId
        self.sec = sec
    }
}

/// Location of an imported asset. When copied into the library, `file` is relative to the issue directory;
/// when referenced in place, `file` is an absolute path.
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

    public init(
        id: String,
        location: FileLocation,
        sha256: String?,
        track: Int?,
        section: String?,
        title: String?,
        durationSec: Double?
    ) {
        self.id = id
        self.location = location
        self.sha256 = sha256
        self.track = track
        self.section = section
        self.title = title
        self.durationSec = durationSec
    }

    /// Filename including extension (pure Swift, zero Objective-C bridging).
    public var fileName: String {
        let path = location.file
        let trimmed = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        if let slash = trimmed.lastIndex(of: "/") {
            return String(trimmed[trimmed.index(after: slash)...])
        }
        return trimmed
    }

    /// Filename without extension.
    public var fileStem: String {
        let name = fileName
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return name }
        return String(name[..<dot])
    }

    /// Preferred display title: parsed title when available, otherwise filename stem.
    public var displayName: String { title ?? fileStem }
}

/// An addressable article: has at least a starting page or an audio anchor, and optionally both.
public struct Article: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var section: String?
    /// Raw descriptor extracted from the contents page.
    public var descriptor: String?
    /// Starting physical page number (1-based).
    public var pageStart: Int?
    public var pageSource: PageSource?
    public var audioStart: AudioAnchor?
    public var pairingMethod: PairingMethod?
    public var confidence: Double?
    public var confirmedBy: ConfirmedBy?
    /// Marked by the user in pairing review as ignored (not an article).
    public var isIgnored: Bool

    public init(
        id: String,
        title: String,
        section: String? = nil,
        descriptor: String? = nil,
        pageStart: Int? = nil,
        pageSource: PageSource? = nil,
        audioStart: AudioAnchor? = nil,
        pairingMethod: PairingMethod? = nil,
        confidence: Double? = nil,
        confirmedBy: ConfirmedBy? = nil,
        isIgnored: Bool = false
    ) {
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

    /// Pairing has not yet been confirmed by the user.
    public var needsConfirmation: Bool { confirmedBy != .user }
}

// MARK: - Issue Manifest

/// Complete persisted metadata for an issue: PDF, audio tracks, and articles.
/// Only start anchors are stored; end bounds and sorted views are precomputed in `DerivedIndex`
/// so all UI queries run in $O(1)$ / linear scan without re-sorting.
public struct Manifest: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var id: String
    public var title: String
    public var createdAt: Date
    public var modifiedAt: Date
    public var pdf: PDFReference { didSet { rebuildIndex() } }
    /// 1-based physical page numbers of the detected contents pages.
    public var contentsPages: [Int]
    public var audio: [AudioTrack] { didSet { rebuildIndex() } }
    public var articles: [Article] { didSet { rebuildIndex() } }
    /// Audio IDs explicitly unlinked by the user so re-pairing keeps them unassigned.
    public var releasedAudioIDs: [String]

    private var index: DerivedIndex

    public init(
        id: String,
        title: String,
        createdAt: Date = Timestamp.now(),
        modifiedAt: Date = Timestamp.now(),
        pdf: PDFReference,
        contentsPages: [Int] = [],
        audio: [AudioTrack] = [],
        articles: [Article] = [],
        releasedAudioIDs: [String] = []
    ) {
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
        self.index = DerivedIndex(pdf: pdf, audio: audio, articles: articles)
    }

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
        let decodedPDF = try values.decode(PDFReference.self, forKey: .pdf)
        pdf = decodedPDF
        contentsPages = try values.decodeIfPresent([Int].self, forKey: .contentsPages) ?? []
        let decodedAudio = try values.decodeIfPresent([AudioTrack].self, forKey: .audio) ?? []
        audio = decodedAudio
        let decodedArticles = try values.decodeIfPresent([Article].self, forKey: .articles) ?? []
        articles = decodedArticles
        releasedAudioIDs = try values.decodeIfPresent([String].self, forKey: .releasedAudioIDs) ?? []
        index = DerivedIndex(pdf: decodedPDF, audio: decodedAudio, articles: decodedArticles)
    }

    public static func == (lhs: Manifest, rhs: Manifest) -> Bool {
        lhs.schemaVersion == rhs.schemaVersion
            && lhs.id == rhs.id
            && lhs.title == rhs.title
            && lhs.createdAt == rhs.createdAt
            && lhs.modifiedAt == rhs.modifiedAt
            && lhs.pdf == rhs.pdf
            && lhs.contentsPages == rhs.contentsPages
            && lhs.audio == rhs.audio
            && lhs.articles == rhs.articles
            && lhs.releasedAudioIDs == rhs.releasedAudioIDs
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(schemaVersion)
        hasher.combine(id)
        hasher.combine(title)
        hasher.combine(createdAt)
        hasher.combine(modifiedAt)
        hasher.combine(pdf)
        hasher.combine(contentsPages)
        hasher.combine(audio)
        hasher.combine(articles)
        hasher.combine(releasedAudioIDs)
    }

    private mutating func rebuildIndex() {
        index = DerivedIndex(pdf: pdf, audio: audio, articles: articles)
    }

    // MARK: Queries

    public func article(id: String) -> Article? { index.articleByID[id] }

    public func track(id: String) -> AudioTrack? { index.trackByID[id] }

    public func track(named fileName: String) -> AudioTrack? {
        audio.first { $0.location.file == fileName }
    }

    /// Non-ignored articles in reading order: sorted by start page, with page-less items trailing in audio order.
    public var visibleArticles: [Article] { index.visibleArticles }

    public var orderedArticles: [Article] { index.orderedArticles }

    /// Audio playback order: track number first, then title and filename.
    public var orderedAudio: [AudioTrack] { index.orderedAudio }

    // MARK: Derived Ranges

    /// Last physical page of `article`: one before the next visible article's `pageStart`, or `pdf.pageCount`.
    public func pageEnd(of article: Article) -> Int? {
        guard !article.isIgnored else { return nil }
        return index.pageEndByID[article.id]
    }

    /// End anchor of `article`'s audio segment: the next visible article's start within the same track, or track duration.
    public func audioEnd(of article: Article) -> AudioAnchor? {
        guard !article.isIgnored,
              let start = article.audioStart,
              let duration = track(id: start.audioId)?.durationSec,
              let startIndex = index.audioOrderByID[start.audioId]
        else { return nil }

        let nextInOrder = index.visibleArticles.compactMap { candidate -> (anchor: AudioAnchor, trackOrder: Int)? in
            guard let anchor = candidate.audioStart,
                  let trackOrder = index.audioOrderByID[anchor.audioId],
                  trackOrder > startIndex || (trackOrder == startIndex && anchor.sec > start.sec)
            else { return nil }
            return (anchor, trackOrder)
        }.min { lhs, rhs in
            (lhs.trackOrder, lhs.anchor.sec) < (rhs.trackOrder, rhs.anchor.sec)
        }
        if let next = nextInOrder, next.anchor.audioId == start.audioId {
            return next.anchor
        }
        return AudioAnchor(audioId: start.audioId, sec: duration)
    }

    /// Visible article whose derived page range contains `page`.
    public func article(containingPage page: Int) -> Article? {
        index.pagedArticles.first { $0.range.contains(page) }?.article
    }

    /// Visible articles grouped by section, preserving section order of first appearance.
    public var sections: [(title: String?, articles: [Article])] { index.sections }
}

// MARK: - Derived Index

private struct DerivedIndex: Sendable {
    let orderedAudio: [AudioTrack]
    let trackByID: [String: AudioTrack]
    let audioOrderByID: [String: Int]
    let orderedArticles: [Article]
    let visibleArticles: [Article]
    let articleByID: [String: Article]
    let pageEndByID: [String: Int]
    let pagedArticles: [(range: ClosedRange<Int>, article: Article)]
    let sections: [(title: String?, articles: [Article])]

    init(pdf: PDFReference, audio: [AudioTrack], articles: [Article]) {
        let decoratedAudio = audio.map { track in
            (track: track, key: (track.track ?? Int.max, track.title ?? "", track.fileName))
        }.sorted { lhs, rhs in
            lhs.key < rhs.key
        }
        let sortedAudio = decoratedAudio.map(\.track)
        self.orderedAudio = sortedAudio
        self.trackByID = Dictionary(audio.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let orderMap = Dictionary(
            sortedAudio.enumerated().map { ($1.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        self.audioOrderByID = orderMap

        let decoratedArticles = articles.enumerated().map { offset, article in
            let pageKey = article.pageStart ?? Int.max
            let audioKey = article.audioStart.flatMap { orderMap[$0.audioId] } ?? Int.max
            return (article: article, key: (pageKey, audioKey, offset))
        }.sorted { lhs, rhs in
            lhs.key < rhs.key
        }
        let sortedArticles = decoratedArticles.map(\.article)
        self.orderedArticles = sortedArticles
        let visible = sortedArticles.filter { !$0.isIgnored }
        self.visibleArticles = visible
        self.articleByID = Dictionary(articles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Single O(N) reverse pass derives pageEnd for all visible articles simultaneously.
        var pageEnds: [String: Int] = [:]
        pageEnds.reserveCapacity(visible.count)
        var lastSeenStart: Int?
        var nextDistinctStart: Int?
        for article in visible.reversed() {
            guard let start = article.pageStart else { continue }
            if let last = lastSeenStart, start < last {
                nextDistinctStart = last
            }
            lastSeenStart = start
            pageEnds[article.id] = max(start, (nextDistinctStart ?? pdf.pageCount + 1) - 1)
        }
        self.pageEndByID = pageEnds

        var paged: [(range: ClosedRange<Int>, article: Article)] = []
        paged.reserveCapacity(visible.count)
        var sectionOrder: [String?] = []
        var sectionGroups: [String?: [Article]] = [:]

        for article in visible {
            if let start = article.pageStart {
                let end = pageEnds[article.id] ?? start
                if start <= end {
                    paged.append((start...end, article))
                }
            }
            let key = article.section
            if sectionGroups[key] == nil { sectionOrder.append(key) }
            sectionGroups[key, default: []].append(article)
        }
        self.pagedArticles = paged
        self.sections = sectionOrder.map { ($0, sectionGroups[$0] ?? []) }
    }
}
