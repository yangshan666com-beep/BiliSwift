import Foundation

/// Unified video card model shared across Home Feed, Popular, Ranking, Partitions, Search, Space, and Related Videos.
public struct BiliVideoCard: Identifiable, Hashable, Sendable {
    public let id: String
    public let aid: Int64
    public let bvid: String
    public let cid: Int64
    public let title: String
    public let coverURL: URL?
    public let duration: Int
    public let ownerMid: Int64
    public let ownerName: String
    public let ownerFaceURL: URL?
    public let viewCount: Int
    public let danmakuCount: Int
    public let likeCount: Int
    public let pubDate: Int64
    public let rcmdReason: String?
    public let tags: [String]
    public let isCreativePromotion: Bool
    public let tname: String?

    public init(
        aid: Int64,
        bvid: String,
        cid: Int64 = 0,
        title: String,
        coverURL: URL?,
        duration: Int,
        ownerMid: Int64,
        ownerName: String,
        ownerFaceURL: URL? = nil,
        viewCount: Int = 0,
        danmakuCount: Int = 0,
        likeCount: Int = 0,
        pubDate: Int64 = 0,
        rcmdReason: String? = nil,
        tags: [String] = [],
        isCreativePromotion: Bool = false,
        tname: String? = nil
    ) {
        self.id = bvid.isEmpty ? "av\(aid)" : bvid
        self.aid = aid
        self.bvid = bvid
        self.cid = cid
        self.title = BiliURLNormalizer.stripHTMLTags(title)
        self.coverURL = coverURL
        self.duration = duration
        self.ownerMid = ownerMid
        self.ownerName = ownerName
        self.ownerFaceURL = ownerFaceURL
        self.viewCount = viewCount
        self.danmakuCount = danmakuCount
        self.likeCount = likeCount
        self.pubDate = pubDate
        self.rcmdReason = rcmdReason
        self.tags = tags
        self.isCreativePromotion = isCreativePromotion
        self.tname = tname
    }
}

public struct VideoOwner: Decodable, Sendable, Hashable {
    public let mid: Int64
    public let name: String
    public let face: String?

    public var avatarURL: URL? { BiliURLNormalizer.normalize(face) }
}

public struct VideoStat: Decodable, Sendable, Hashable {
    public let aid: Int64?
    public let view: Int?
    public let danmaku: Int?
    public let reply: Int?
    public let favorite: Int?
    public let coin: Int?
    public let share: Int?
    public let like: Int?
    public let his_rank: Int?
}

public struct VideoPage: Decodable, Identifiable, Sendable, Hashable {
    public let cid: Int64
    public let page: Int
    public let part: String
    public let duration: Int
    public let first_frame: String?

    public var id: Int64 { cid }
    public var displayTitle: String {
        part.isEmpty ? "P\(page)" : "P\(page) \(part)"
    }
}

public struct VideoTag: Decodable, Identifiable, Sendable, Hashable {
    public let tag_id: Int64
    public let tag_name: String
    public var id: Int64 { tag_id }
}

public struct UGCSeasonEpisode: Decodable, Identifiable, Sendable, Hashable {
    public let id: Int64
    public let aid: Int64
    public let cid: Int64
    public let bvid: String
    public let title: String
}

public struct UGCSeasonSection: Decodable, Identifiable, Sendable, Hashable {
    public let id: Int64
    public let title: String
    public let episodes: [UGCSeasonEpisode]
}

public struct UGCSeason: Decodable, Identifiable, Sendable, Hashable {
    public let id: Int64
    public let title: String
    public let intro: String?
    public let ep_count: Int?
    public let sections: [UGCSeasonSection]?
}

public struct VideoViewInfo: Decodable, Sendable, Hashable {
    public let bvid: String
    public let aid: Int64
    public let videos: Int?
    public let tid: Int?
    public let tname: String?
    public let copyright: Int?
    public let pic: String?
    public let title: String
    public let pubdate: Int64?
    public let ctime: Int64?
    public let desc: String?
    public let duration: Int
    public let owner: VideoOwner
    public let stat: VideoStat
    public let cid: Int64
    public let pages: [VideoPage]?
    public let ugc_season: UGCSeason?

    public var coverURL: URL? { BiliURLNormalizer.normalize(pic) }
}

public struct VideoOwnerCard: Decodable, Sendable, Hashable {
    public struct CardDetail: Decodable, Sendable, Hashable {
        public let mid: String?
        public let name: String?
        public let face: String?
        public let sign: String?
        public struct LevelInfo: Decodable, Sendable, Hashable { public let current_level: Int? }
        public let level_info: LevelInfo?
        public let is_senior_member: FlexInt?
        public let fans: FlexInt?
    }
    public let card: CardDetail?
    public let following: Bool?
    public let archive_count: Int?
    public let follower: Int?
    public let like_num: Int?
}

public struct BiliVideoDetail: Sendable, Hashable {
    public let view: VideoViewInfo
    public let card: VideoOwnerCard?
    public let tags: [VideoTag]
    public let related: [BiliVideoCard]
}

public struct VideoTripleStatus: Sendable, Equatable {
    public var isLiked: Bool
    public var coinCount: Int
    public var isFavoured: Bool
    public var isFollowingOwner: Bool

    public init(
        isLiked: Bool = false,
        coinCount: Int = 0,
        isFavoured: Bool = false,
        isFollowingOwner: Bool = false
    ) {
        self.isLiked = isLiked
        self.coinCount = coinCount
        self.isFavoured = isFavoured
        self.isFollowingOwner = isFollowingOwner
    }
}

// MARK: - Playback Stream Models

public enum VideoQuality: Int, CaseIterable, Identifiable, Sendable {
    case q360p = 16
    case q480p = 32
    case q720p = 64
    case q1080p = 80
    case q1080pPlus = 112
    case q1080p60 = 116
    case q4K = 120

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .q360p: return "360P 流畅"
        case .q480p: return "480P 清晰"
        case .q720p: return "720P 高清"
        case .q1080p: return "1080P 高清"
        case .q1080pPlus: return "1080P+ 高码率"
        case .q1080p60: return "1080P60 高帧率"
        case .q4K: return "4K 超清"
        }
    }
}

public struct PlayURLResult: Decodable, Sendable {
    public struct SupportFormat: Decodable, Identifiable, Sendable, Hashable {
        public let quality: Int
        public let format: String?
        public let new_description: String?
        public let display_desc: String?
        public let codecs: [String]?

        public var id: Int { quality }
        public var title: String {
            new_description ?? display_desc ?? VideoQuality(rawValue: quality)?.label ?? "\(quality)P"
        }
    }

    public struct DURLSegment: Decodable, Sendable {
        public let order: Int?
        public let length: Int?
        public let size: Int?
        public let url: String
        public let backup_url: [String]?

        /// Stable ordering within each group. Prefer Bilibili's own media hosts,
        /// retaining other signed CDN URLs for failover.
        public var sources: [URL] {
            var seen = Set<URL>()
            let urls = ([url] + (backup_url ?? [])).compactMap(BiliURLNormalizer.normalize)
                .filter { $0.scheme == "https" && $0.host != nil && seen.insert($0).inserted }
            let primary = urls.filter { $0.host?.hasSuffix(".bilivideo.com") == true }
            return primary + urls.filter { !primary.contains($0) }
        }
    }

    public struct DASHStream: Decodable, Identifiable, Sendable {
        public struct SegmentBase: Decodable, Sendable {
            public let initialization: String?
            public let index_range: String?
        }
        public let id: Int
        public let baseUrl: String?
        public let base_url: String?
        public let backupUrl: [String]?
        public let backup_url: [String]?
        public let bandwidth: Int?
        public let mimeType: String?
        public let mime_type: String?
        public let codecs: String?
        public let width: Int?
        public let height: Int?
        public let frameRate: String?
        public let frame_rate: String?
        public let codecid: Int?
        public let segment_base: SegmentBase?

        public var resolvedURL: URL? {
            BiliURLNormalizer.normalize(baseUrl ?? base_url)
        }

        public var backupURLs: [URL] {
            (backupUrl ?? backup_url ?? []).compactMap { BiliURLNormalizer.normalize($0) }
        }
    }

    public struct DASHPayload: Decodable, Sendable {
        public let duration: Int?
        public let minBufferTime: Double?
        public let video: [DASHStream]?
        public let audio: [DASHStream]?
    }

    public let quality: Int
    public let format: String?
    public let timelength: Int?
    public let accept_description: [String]?
    public let accept_quality: [Int]?
    public let support_formats: [SupportFormat]?
    public let durl: [DURLSegment]?
    public let dash: DASHPayload?

    /// The API's advertised list also contains qualities unavailable for
    /// this account. Only list variants for which media was actually supplied.
    public var playableFormats: [SupportFormat] {
        let streams = (dash?.video ?? []).filter { $0.codecid == 7 || $0.codecid == 12 }
        let ids = Set(streams.map(\.id))
        let candidates = ids.isEmpty ? Set(accept_quality ?? [quality]) : ids
        return candidates.sorted(by: >).map { id in
            support_formats?.first(where: { $0.quality == id })
            ?? SupportFormat(quality: id, format: nil, new_description: nil, display_desc: nil, codecs: nil)
        }
    }
}

public struct PlayerV2Info: Decodable, Sendable {
    public struct SubtitleContainer: Decodable, Sendable {
        public struct Track: Decodable, Identifiable, Sendable {
            public let id: Int64
            public let lan: String
            public let lan_doc: String
            public let subtitle_url: String

            public var resolvedURL: URL? { BiliURLNormalizer.normalize(subtitle_url) }
        }
        public let subtitles: [Track]?
    }

    public struct ViewPoint: Decodable, Identifiable, Sendable {
        public let type: Int?
        public let from: Int
        public let to: Int
        public let content: String
        public let imgUrl: String?

        public var id: String { "\(from)-\(to)-\(content)" }
    }

    public let last_play_time: Int?
    public let last_play_cid: Int64?
    public let online_count: Int?
    public let subtitle: SubtitleContainer?
    public let view_points: [ViewPoint]?
}

public struct SubtitleCue: Decodable, Identifiable, Sendable {
    public let from: Double
    public let to: Double
    public let content: String

    public var id: String { "\(from)-\(to)" }
}

public struct AISummaryResult: Sendable, Equatable {
    public struct OutlinePart: Identifiable, Sendable, Equatable {
        public let id: String
        public let timestamp: Int
        public let content: String
    }

    public struct OutlineSection: Identifiable, Sendable, Equatable {
        public let id: String
        public let title: String
        public let timestamp: Int
        public let parts: [OutlinePart]
    }

    public let summary: String
    public let outline: [OutlineSection]
    public let isAvailable: Bool

    public init(summary: String, outline: [OutlineSection], isAvailable: Bool) {
        self.summary = summary
        self.outline = outline
        self.isAvailable = isAvailable
    }
}

// MARK: - Bilibili Web Partitions (分区 & 排行榜)

public struct BiliPartition: Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let icon: String
    public let rankingSupported: Bool

    public static let webPartitions: [BiliPartition] = [
        BiliPartition(id: 0, name: "全站", icon: "flame.fill", rankingSupported: true),
        BiliPartition(id: 1, name: "动画", icon: "sparkles.tv", rankingSupported: true),
        BiliPartition(id: 3, name: "音乐", icon: "music.note", rankingSupported: true),
        BiliPartition(id: 129, name: "舞蹈", icon: "figure.dance", rankingSupported: true),
        BiliPartition(id: 4, name: "游戏", icon: "gamecontroller.fill", rankingSupported: true),
        BiliPartition(id: 36, name: "知识", icon: "book.fill", rankingSupported: true),
        BiliPartition(id: 188, name: "科技", icon: "cpu.fill", rankingSupported: true),
        BiliPartition(id: 234, name: "运动", icon: "figure.run", rankingSupported: true),
        BiliPartition(id: 223, name: "汽车", icon: "car.fill", rankingSupported: true),
        BiliPartition(id: 160, name: "生活", icon: "cup.and.saucer.fill", rankingSupported: true),
        BiliPartition(id: 211, name: "美食", icon: "fork.knife", rankingSupported: true),
        BiliPartition(id: 217, name: "动物圈", icon: "pawprint.fill", rankingSupported: true),
        BiliPartition(id: 119, name: "鬼畜", icon: "waveform.path.ecg", rankingSupported: true),
        BiliPartition(id: 155, name: "时尚", icon: "tshirt.fill", rankingSupported: true),
        BiliPartition(id: 5, name: "娱乐", icon: "star.fill", rankingSupported: true),
        BiliPartition(id: 181, name: "影视", icon: "film.fill", rankingSupported: true),
        BiliPartition(id: 168, name: "国创", icon: "wand.and.stars", rankingSupported: false)
    ]
}

/// Applies only to discovery lists. Creator names, statistics and copy
/// mentioning a promotion are not evidence of a placement.
public struct RecommendationFilter: Sendable, Equatable {
    public let words: [String]
    public let excludePromotion: Bool
    public var enabled: Bool { !words.isEmpty || excludePromotion }
    public init(words: [String], excludePromotion: Bool) {
        self.words = words.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        self.excludePromotion = excludePromotion
    }
    public func allows(_ video: BiliVideoCard) -> Bool {
        if excludePromotion && (video.isCreativePromotion ||
            video.rcmdReason?.trimmingCharacters(in: .whitespacesAndNewlines) == "创作推广") { return false }
        if words.isEmpty { return true }
        let values = [video.title, video.tname ?? ""] + video.tags
        return !words.contains { word in
            values.contains { $0.range(of: word, options: [.caseInsensitive, .widthInsensitive]) != nil }
        }
    }
}
