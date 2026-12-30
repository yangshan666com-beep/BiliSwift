import Foundation

// MARK: - Danmaku

public enum DanmakuMode: Int, Sendable, Hashable {
    case scrolling = 1
    case bottom = 4
    case top = 5
    case reverse = 6
    case advanced = 7

    public init(rawMode: Int) {
        switch rawMode {
        case 1, 2, 3: self = .scrolling
        case 4: self = .bottom
        case 5: self = .top
        case 6: self = .reverse
        default: self = .advanced
        }
    }
}

public struct DanmakuItem: Identifiable, Sendable, Hashable {
    public let id: String
    public let timeSeconds: Double
    public let mode: DanmakuMode
    public let fontSize: Double
    public let colorRGB: UInt32
    public let sentTimestamp: Int64
    public let content: String
    public let isSelfSent: Bool

    public init(
        id: String,
        timeSeconds: Double,
        mode: DanmakuMode,
        fontSize: Double = 25,
        colorRGB: UInt32 = 0xFFFFFF,
        sentTimestamp: Int64 = 0,
        content: String,
        isSelfSent: Bool = false
    ) {
        self.id = id
        self.timeSeconds = timeSeconds
        self.mode = mode
        self.fontSize = fontSize
        self.colorRGB = colorRGB
        self.sentTimestamp = sentTimestamp
        self.content = content
        self.isSelfSent = isSelfSent
    }

    public var red: Double { Double((colorRGB >> 16) & 0xFF) / 255.0 }
    public var green: Double { Double((colorRGB >> 8) & 0xFF) / 255.0 }
    public var blue: Double { Double(colorRGB & 0xFF) / 255.0 }
}

// MARK: - Comments

public enum CommentSortMode: Int, CaseIterable, Identifiable, Sendable {
    case hot = 3
    case latest = 2

    public var id: Int { rawValue }
    public var label: String {
        switch self {
        case .hot: return "最热"
        case .latest: return "最新"
        }
    }
}

public struct BiliComment: Identifiable, Sendable, Hashable {
    public let rpid: Int64
    public let oid: Int64
    public let mid: Int64
    public let authorName: String
    public let authorAvatarURL: URL?
    public let authorLevel: Int
    public let isSenior: Bool
    public let isVIP: Bool
    public let isUPAuthor: Bool
    public let isPinned: Bool
    public let message: String
    public let ctime: Int64
    public let likeCount: Int
    public let isLiked: Bool
    public let subReplyCount: Int
    public let location: String?
    public let previewReplies: [BiliComment]

    public var id: Int64 { rpid }
}

public struct CommentsPage: Sendable {
    public let totalCount: Int
    public let nextCursor: Int
    public let isEnd: Bool
    public let pinnedReplies: [BiliComment]
    public let replies: [BiliComment]
}

// MARK: - Dynamics (动态)

public enum DynamicFeedFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "all"
    case video = "video"
    case pgc = "pgc"
    case article = "article"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .all: return "全部"
        case .video: return "视频投稿"
        case .pgc: return "追番追剧"
        case .article: return "专栏"
        }
    }
}

public struct DynamicPortalUP: Identifiable, Sendable, Hashable {
    public let mid: Int64
    public let name: String
    public let avatarURL: URL?
    public let hasUpdate: Bool
    public var id: Int64 { mid }
}

public struct BiliDynamicItem: Identifiable, Sendable, Hashable {
    public struct ArchiveAttachment: Sendable, Hashable {
        public let aid: Int64
        public let bvid: String
        public let title: String
        public let coverURL: URL?
        public let durationText: String
        public let playText: String
        public let danmakuText: String
        public let badge: String?
    }

    public struct LiveAttachment: Sendable, Hashable {
        public let roomID: Int64
        public let title: String
        public let coverURL: URL?
        public let areaName: String?
        public let isLive: Bool
    }

    public let id: String
    public let type: String
    public let authorMid: Int64
    public let authorName: String
    public let authorAvatarURL: URL?
    public let pubTimeText: String
    public let publicationTime: Int64?
    public let pubActionText: String
    public let text: String
    public let imageURLs: [URL]
    public let video: ArchiveAttachment?
    public let live: LiveAttachment?
    public indirect enum Repost: Sendable, Hashable {
        case post(BiliDynamicItem)
        case unavailable(String)
    }

    public let repost: Repost?
    public var original: BiliDynamicItem? {
        if case .post(let post) = repost { return post }
        return nil
    }
    public var forwardedAuthor: String? { original?.authorName }
    public var forwardedText: String? { original?.text }
    public var forwardedVideo: ArchiveAttachment? { original?.video }
    public let commentIDStr: String?
    public let commentType: Int?
    public let likeCount: Int
    public let isLiked: Bool
    public let commentCount: Int
    public let forwardCount: Int
}

public struct DynamicFeedPage: Sendable {
    public let items: [BiliDynamicItem]
    public let nextOffset: String?
    public let hasMore: Bool
}
