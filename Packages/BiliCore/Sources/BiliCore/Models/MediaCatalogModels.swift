import Foundation

// MARK: - Search

public enum BiliSearchType: String, CaseIterable, Identifiable, Sendable {
    case video = "video"
    case bangumi = "media_bangumi"
    case movie = "media_ft"
    case live = "live_room"
    case user = "bili_user"
    case article = "article"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .video: return "视频"
        case .bangumi: return "番剧"
        case .movie: return "影视"
        case .live: return "直播"
        case .user: return "UP主"
        case .article: return "专栏"
        }
    }
}

public enum BiliSearchOrder: String, CaseIterable, Identifiable, Sendable {
    case totalrank = "totalrank"
    case click = "click"
    case pubdate = "pubdate"
    case dm = "dm"
    case stow = "stow"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .totalrank: return "综合排序"
        case .click: return "最多播放"
        case .pubdate: return "最新发布"
        case .dm: return "最多弹幕"
        case .stow: return "最多收藏"
        }
    }
}

public enum BiliSearchDuration: Int, CaseIterable, Identifiable, Sendable {
    case all = 0
    case under10m = 1
    case between10and30m = 2
    case between30and60m = 3
    case over60m = 4

    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .all: return "全部时长"
        case .under10m: return "10分钟以下"
        case .between10and30m: return "10-30分钟"
        case .between30and60m: return "30-60分钟"
        case .over60m: return "60分钟以上"
        }
    }
}

public struct HotSearchItem: Identifiable, Sendable, Hashable {
    public let id: String
    public let keyword: String
    public let showName: String
    public let iconURL: URL?
    public let position: Int
}

public struct SearchUserItem: Identifiable, Sendable, Hashable {
    public let mid: Int64
    public let uname: String
    public let sign: String
    public let avatarURL: URL?
    public let fans: Int
    public let videos: Int
    public let level: Int
    public let isSenior: Bool
    public var id: Int64 { mid }
}

public struct SearchBangumiItem: Identifiable, Sendable, Hashable {
    public let seasonID: Int64
    public let mediaID: Int64
    public let title: String
    public let coverURL: URL?
    public let areas: String
    public let styles: String
    public let indexShow: String
    public let score: Double?
    public let desc: String
    public var id: Int64 { seasonID }
}

public struct SearchArticleItem: Identifiable, Sendable, Hashable {
    public let id: Int64
    public let title: String
    public let desc: String
    public let coverURL: URL?
    public let categoryName: String
    public let viewCount: Int
    public let likeCount: Int
}

// MARK: - Live

public struct BiliLiveRoom: Identifiable, Sendable, Hashable {
    public let roomID: Int64
    public let uid: Int64
    public let title: String
    public let uname: String
    public let coverURL: URL?
    public let avatarURL: URL?
    public let areaName: String
    public let onlineText: String
    public let onlineCount: Int
    public let isLive: Bool
    public var id: Int64 { roomID }
}

public struct LivePlayInfo: Sendable {
    public let roomID: Int64
    public let isLive: Bool
    public let hlsURL: URL?
    public let qualityDescription: String
}

// MARK: - Bangumi / PGC

public struct BangumiTimelineItem: Identifiable, Sendable, Hashable {
    public let seasonID: Int64
    public let episodeID: Int64
    public let title: String
    public let coverURL: URL?
    public let pubIndex: String
    public let pubTime: String
    public let isPublished: Bool
    public var id: String { "\(seasonID)-\(episodeID)" }
}

public struct BangumiTimelineDay: Identifiable, Sendable, Hashable {
    public let date: String
    public let dayOfWeek: Int
    public let isToday: Bool
    public let episodes: [BangumiTimelineItem]
    public var id: String { date }

    public var weekdayTitle: String {
        if isToday { return "今天" }
        let names = ["", "周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        return (1...7).contains(dayOfWeek) ? names[dayOfWeek] : date
    }
}

public struct BangumiEpisode: Identifiable, Sendable, Hashable {
    public let epID: Int64
    public let aid: Int64
    public let bvid: String
    public let cid: Int64
    public let title: String
    public let longTitle: String
    public let coverURL: URL?
    public let badge: String?
    public let publishedAt: Date?
    public var id: Int64 { epID }

    public var displayTitle: String {
        longTitle.isEmpty ? "第 \(title) 话" : "\(title) · \(longTitle)"
    }
}

public struct BangumiSeasonDetail: Identifiable, Sendable, Hashable {
    public let seasonID: Int64
    public let title: String
    public let evaluate: String
    public let coverURL: URL?
    public let score: Double?
    public let scoreCount: Int?
    public let views: Int
    public let favorites: Int
    public let newEpDesc: String
    public let episodes: [BangumiEpisode]
    public var id: Int64 { seasonID }
}

// MARK: - Personal Library (History / Watch Later / Favorites / Space / Messages)

public struct HistoryItem: Identifiable, Sendable, Hashable {
    public let id: String
    public let oid: Int64
    public let bvid: String
    public let cid: Int64
    public let title: String
    public let coverURL: URL?
    public let authorName: String
    public let authorMid: Int64
    public let viewAt: Int64
    public let progress: Int
    public let duration: Int
    public let business: String
    public let tagName: String?

    public var progressRatio: Double {
        guard duration > 0 else { return 0 }
        if progress == -1 { return 1.0 }
        return min(max(Double(progress) / Double(duration), 0), 1)
    }
}

public struct HistoryCursorPage: Sendable {
    public let items: [HistoryItem]
    public let max: Int64
    public let viewAt: Int64
    public let business: String
    public let hasMore: Bool
}

public struct FavFolder: Identifiable, Sendable, Hashable {
    public let id: Int64
    public let fid: Int64
    public let mid: Int64
    public let title: String
    public let mediaCount: Int
    public let coverURL: URL?
    public let isDefault: Bool
    public let containsResource: Bool
}

public struct FavResourcePage: Sendable {
    public let items: [FavResourceItem]
    public let hasMore: Bool
}

public struct FavResourceItem: Identifiable, Sendable, Hashable {
    public let id: Int64
    public let bvid: String
    public let title: String
    public let coverURL: URL?
    public let duration: Int
    public let upperName: String
    public let upperMid: Int64
    public let playCount: Int
    public let favTime: Int64
}

public struct UserSpaceInfo: Sendable, Hashable {
    public let mid: Int64
    public let name: String
    public let sex: String
    public let avatarURL: URL?
    public let sign: String
    public let level: Int
    public let isSenior: Bool
    public let isFollowed: Bool
    public let topPhotoURL: URL?
    public let vipLabel: String?
    public let liveRoomID: Int64?
    public let liveTitle: String?
    public let isLive: Bool
}

public struct UserRelationStat: Decodable, Sendable, Hashable {
    public let mid: Int64
    public let following: Int
    public let follower: Int
}

public struct MessageUnread: Decodable, Sendable, Equatable {
    public let at: Int
    public let like: Int
    public let reply: Int
    public let sys_msg: Int?

    public var total: Int { at + like + reply + (sys_msg ?? 0) }
}

public struct MessageNotificationItem: Identifiable, Sendable, Hashable {
    public let id: Int64
    public let userName: String
    public let userAvatarURL: URL?
    public let userMid: Int64
    public let content: String
    public let sourceTitle: String
    public let targetBVID: String?
    public let targetAID: Int64?
    public let time: Int64
    public let targetURL: URL?
}

public struct WeeklySeriesSummary: Identifiable, Sendable, Hashable {
    public let number: Int
    public let subject: String
    public let name: String
    public var id: Int { number }
}
