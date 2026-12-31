import Foundation

public struct BiliSpaceService: Sendable {
    let client: BiliAPIClient

    public init(client: BiliAPIClient = .shared) {
        self.client = client
    }

    // MARK: - UP Space

    private static let webDMFingerprintParams: [String: String] = [
        "platform": "web",
        "web_location": "1550101",
        "dm_img_list": "[]",
        "dm_img_str": "V2ViR0wgMS4wIChPcGVuR0wgRVMgMi4wIENocm9taXVtKQ",
        "dm_cover_img_str": "QU5HTEUgKEFwcGxlLCBBTkdMRSBNZXRhbCBSZW5kZXJlcjogQXBwbGUgTTEsIFVuc3BlY2lmaWVkIFZlcnNpb24pR29vZ2xlIEluYy4gKEFwcGxlKQ",
        "dm_img_inter": #"{"ds":[],"wh":[3440,1440,100],"of":[0,0,0]}"#
    ]

    public struct Following: Decodable, Identifiable, Sendable {
        public let mid: Int64
        public let uname: String
        public let face: String?
        public let sign: String?
        public var id: Int64 { mid }
        public var avatarURL: URL? { BiliURLNormalizer.normalize(face) }
    }

    public func fetchFollowing(mid: Int64, page: Int) async throws -> (items: [Following], total: Int) {
        struct Page: Decodable, Sendable {
            let list: [Following]?
            let total: Int
        }
        let data: Page = try await client.requestData(
            urlString: "https://api.bilibili.com/x/relation/followings",
            params: ["vmid": String(mid), "pn": String(page), "ps": "30", "order": "desc"],
            referer: "https://space.bilibili.com/\(mid)/relation/follow")
        return (data.list ?? [], data.total)
    }

    public func fetchUserSpaceInfo(mid: Int64) async throws -> UserSpaceInfo {
        guard mid > 0 else { throw BiliError.apiError(code: -404, message: "无效的用户编号") }
        struct SpaceResp: Decodable, Sendable {
            struct VIP: Decodable, Sendable {
                struct Label: Decodable, Sendable { let text: String? }
                let label: Label?
            }
            struct LiveRoom: Decodable, Sendable {
                let roomid: Int64?
                let title: String?
                let liveStatus: Int?
            }
            let mid: Int64
            let name: String?
            let sex: String?
            let face: String?
            let sign: String?
            let level: Int?
            let is_senior_member: FlexInt?
            let is_followed: Bool?
            let top_photo: String?
            let vip: VIP?
            let live_room: LiveRoom?
        }

        var params = Self.webDMFingerprintParams
        params["mid"] = String(mid)

        if let payload: SpaceResp = try? await client.requestData(
            urlString: "https://api.bilibili.com/x/space/wbi/acc/info",
            params: params,
            useWBI: true,
            referer: "https://space.bilibili.com/\(mid)"
        ), payload.mid == mid, payload.name?.isEmpty == false {
            return UserSpaceInfo(
                mid: payload.mid,
                name: payload.name ?? "UP主",
                sex: payload.sex ?? "",
                avatarURL: BiliURLNormalizer.normalize(payload.face),
                sign: payload.sign ?? "",
                level: payload.level ?? -1, isSenior: payload.is_senior_member?.value == 1,
                isFollowed: payload.is_followed ?? false,
                topPhotoURL: BiliURLNormalizer.normalize(payload.top_photo),
                vipLabel: payload.vip?.label?.text,
                liveRoomID: payload.live_room?.roomid,
                liveTitle: payload.live_room?.title,
                isLive: (payload.live_room?.liveStatus ?? 0) == 1
            )
        }

        // Resilient fallback to `/x/web-interface/card` which does not trigger space -352 risk control
        struct CardResp: Decodable, Sendable {
            struct Card: Decodable, Sendable {
                struct LevelInfo: Decodable, Sendable { let current_level: Int? }
                struct VIP: Decodable, Sendable {
                    struct Label: Decodable, Sendable { let text: String? }
                    let label: Label?
                }
                let name: String?
                let sex: String?
                let face: String?
                let sign: String?
                let level_info: LevelInfo?
                let is_senior_member: FlexInt?
                let vip: VIP?
            }
            struct SpaceBanner: Decodable, Sendable {
                let l_img: String?
            }
            let card: Card?
            let following: Bool?
            let space: SpaceBanner?
        }

        try Task.checkCancellation()
        let cardResp: CardResp = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/card",
            params: ["mid": String(mid), "photo": "true"]
        )
        guard let card = cardResp.card, let name = card.name, !name.isEmpty else {
            throw BiliError.decoding("未取得用户资料")
        }
        return UserSpaceInfo(
            mid: mid,
            name: name,
            sex: cardResp.card?.sex ?? "",
            avatarURL: BiliURLNormalizer.normalize(cardResp.card?.face),
            sign: cardResp.card?.sign ?? "",
            level: cardResp.card?.level_info?.current_level ?? -1, isSenior: card.is_senior_member?.value == 1,
            isFollowed: cardResp.following ?? false,
            topPhotoURL: BiliURLNormalizer.normalize(cardResp.space?.l_img),
            vipLabel: cardResp.card?.vip?.label?.text,
            liveRoomID: nil,
            liveTitle: nil,
            isLive: false
        )
    }

    public func fetchUserRelationStat(mid: Int64) async throws -> UserRelationStat {
        try await client.requestData(
            urlString: "https://api.bilibili.com/x/relation/stat",
            params: ["vmid": String(mid)]
        )
    }

    public func fetchSpaceVideos(mid: Int64, page: Int = 1, order: String = "pubdate") async throws -> [BiliVideoCard] {
        struct ArcResp: Decodable, Sendable {
            struct List: Decodable, Sendable {
                struct VItem: Decodable, Sendable {
                    let aid: Int64?
                    let bvid: String?
                    let title: String?
                    let pic: String?
                    let length: FlexInt?
                    let mid: Int64?
                    let author: String?
                    let play: FlexInt?
                    let video_review: Int?
                    let created: Int64?
                }
                let vlist: [VItem]?
            }
            let list: List?
        }

        var params = Self.webDMFingerprintParams
        params["mid"] = String(mid)
        params["pn"] = String(page)
        params["ps"] = "30"
        params["order"] = order
        params["tid"] = "0"

        if let payload: ArcResp = try? await client.requestData(
            urlString: "https://api.bilibili.com/x/space/wbi/arc/search",
            params: params,
            useWBI: true,
            referer: "https://space.bilibili.com/\(mid)/video"
        ), let vlist = payload.list?.vlist {
            return vlist.compactMap { item in
                guard let bvid = item.bvid, !bvid.isEmpty else { return nil }
                return BiliVideoCard(
                    aid: item.aid ?? 0,
                    bvid: bvid,
                    title: item.title ?? "",
                    coverURL: BiliURLNormalizer.normalize(item.pic),
                    duration: item.length?.value ?? 0,
                    ownerMid: item.mid ?? mid,
                    ownerName: item.author ?? "",
                    viewCount: item.play?.value ?? 0,
                    danmakuCount: item.video_review ?? 0,
                    pubDate: item.created ?? 0
                )
            }
        }

        // Anonymous-friendly fallback when `/x/space/wbi/arc/search` returns 412 without login cookies
        struct RecArcResp: Decodable, Sendable {
            struct Item: Decodable, Sendable {
                struct Stat: Decodable, Sendable { let view: Int? }
                let aid: Int64?
                let bvid: String?
                let title: String?
                let pic: String?
                let duration: Int?
                let pubdate: Int64?
                let stat: Stat?
            }
            let archives: [Item]?
        }

        try Task.checkCancellation()
        let fallback: RecArcResp = try await client.requestData(
            urlString: "https://api.bilibili.com/x/series/recArchivesByKeywords",
            params: [
                "mid": String(mid),
                "keywords": "",
                "ps": "30",
                "pn": String(page),
                "orderby": order == "click" ? "views" : "pubdate"
            ],
            referer: "https://space.bilibili.com/\(mid)/video"
        )

        guard let archives = fallback.archives else { throw BiliError.decoding("投稿列表不可用") }
        return archives.compactMap { item in
            guard let bvid = item.bvid, !bvid.isEmpty else { return nil }
            return BiliVideoCard(
                aid: item.aid ?? 0,
                bvid: bvid,
                title: item.title ?? "",
                coverURL: BiliURLNormalizer.normalize(item.pic),
                duration: item.duration ?? 0,
                ownerMid: mid,
                ownerName: "",
                viewCount: item.stat?.view ?? 0,
                pubDate: item.pubdate ?? 0
            )
        }
    }

    // MARK: - History (历史记录)

    public func fetchHistory(max: Int64 = 0, viewAt: Int64 = 0, business: String = "") async throws -> HistoryCursorPage {
        struct HistoryResp: Decodable, Sendable {
            struct Cursor: Decodable, Sendable {
                let max: Int64?
                let view_at: Int64?
                let business: String?
            }
            struct Item: Decodable, Sendable {
                struct HistoryMeta: Decodable, Sendable {
                    let oid: Int64?
                    let bvid: String?
                    let cid: Int64?
                    let business: String?
                }
                let title: String?
                let cover: String?
                let author_name: String?
                let author_mid: Int64?
                let view_at: Int64?
                let progress: Int?
                let duration: Int?
                let tag_name: String?
                let history: HistoryMeta?
            }
            let cursor: Cursor?
            let list: [Item]?
        }

        var params: [String: String] = ["ps": "24"]
        if max > 0 { params["max"] = String(max) }
        if viewAt > 0 { params["view_at"] = String(viewAt) }
        if !business.isEmpty { params["business"] = business }

        let payload: HistoryResp = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/history/cursor",
            params: params
        )

        let mapped = (payload.list ?? []).compactMap { item -> HistoryItem? in
            let oid = item.history?.oid ?? 0
            let bvid = item.history?.bvid ?? ""
            let biz = item.history?.business ?? "archive"
            return HistoryItem(
                id: "\(biz)-\(oid)-\(item.view_at ?? 0)",
                oid: oid,
                bvid: bvid,
                cid: item.history?.cid ?? 0,
                title: item.title ?? "",
                coverURL: BiliURLNormalizer.normalize(item.cover),
                authorName: item.author_name ?? "",
                authorMid: item.author_mid ?? 0,
                viewAt: item.view_at ?? 0,
                progress: item.progress ?? 0,
                duration: item.duration ?? 0,
                business: biz,
                tagName: item.tag_name
            )
        }

        return HistoryCursorPage(
            items: mapped,
            max: payload.cursor?.max ?? 0,
            viewAt: payload.cursor?.view_at ?? 0,
            business: payload.cursor?.business ?? "",
            hasMore: !mapped.isEmpty && (payload.cursor?.max ?? 0) > 0
        )
    }

    public func deleteHistoryItem(business: String, oid: Int64) async throws {
        let _: BiliEmptyData = try await client.postForm(
            urlString: "https://api.bilibili.com/x/v2/history/delete",
            form: ["kid": "\(business)_\(oid)"]
        )
    }

    public func clearHistory() async throws {
        let _: BiliEmptyData = try await client.postForm(
            urlString: "https://api.bilibili.com/x/v2/history/clear",
            form: [:]
        )
    }

    // MARK: - Watch Later (稍后再看)

    public func fetchWatchLater() async throws -> [BiliVideoCard] {
        struct ToViewResp: Decodable, Sendable {
            let list: [RawArchiveVideo]?
        }
        let payload: ToViewResp = try await client.requestData(
            urlString: "https://api.bilibili.com/x/v2/history/toview/web"
        )
        return (payload.list ?? []).map { $0.toVideoCard() }
    }

    // MARK: - Favorites (收藏夹)

    /// The compact list-all endpoint is for the favorite picker. It usually
    /// omits cover and must keep the rid-specific membership flags there.
    public func fetchFavoriteLibrary(mid: Int64) async throws -> [FavFolder] {
        struct Page: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let id: Int64
                let fid: Int64?
                let title: String?
                let cover: String?
                let media_count: Int?
            }
            let list: [Entry]?
            let has_more: Bool?
            let count: Int?
        }
        var folders: [FavFolder] = []
        var seen = Set<Int64>()
        var page = 1
        do {
            while true {
                try Task.checkCancellation()
                let result: Page = try await client.requestData(
                    urlString: "https://api.bilibili.com/x/v3/fav/folder/created/list",
                    params: ["up_mid": String(mid), "pn": String(page), "ps": "20", "platform": "web"],
                    referer: "https://space.bilibili.com/\(mid)/favlist")
                let batch = result.list ?? []
                let before = folders.count
                for entry in batch where seen.insert(entry.id).inserted {
                    folders.append(FavFolder(
                        id: entry.id, fid: entry.fid ?? entry.id, mid: mid,
                        title: entry.title ?? "收藏夹", mediaCount: entry.media_count ?? 0,
                        coverURL: BiliURLNormalizer.normalize(entry.cover), isDefault: folders.isEmpty,
                        containsResource: false))
                }
                if folders.count == before { break }
                let more = result.has_more ?? result.count.map { folders.count < $0 } ?? (batch.count == 20)
                if !more { break }
                page += 1
            }
            if !folders.isEmpty { return folders }
        } catch {
            try Task.checkCancellation()
        }
        // Keep all folders reachable if the decorated endpoint is unavailable.
        let compact = try await fetchCreatedFavFolders(mid: mid)
        let known = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0) })
        return compact.map { known[$0.id] ?? $0 }
    }

    public func fetchCreatedFavFolders(mid: Int64, resourceAID: Int64? = nil) async throws -> [FavFolder] {
        struct FolderResp: Decodable, Sendable {
            struct Folder: Decodable, Sendable {
                let id: Int64
                let fid: Int64?
                let mid: Int64?
                let title: String?
                let media_count: Int?
                let fav_state: Int?
                let cover: String?
                let attr: Int?
            }
            let list: [Folder]?
        }

        var params = ["up_mid": String(mid)]
        if let aid = resourceAID {
            params["rid"] = String(aid)
            params["type"] = "2"
        }

        let payload: FolderResp = try await client.requestData(
            urlString: "https://api.bilibili.com/x/v3/fav/folder/created/list-all",
            params: params
        )
        return (payload.list ?? []).enumerated().map { idx, f in
            FavFolder(
                id: f.id,
                fid: f.fid ?? f.id,
                mid: f.mid ?? mid,
                title: f.title ?? "默认收藏夹",
                mediaCount: f.media_count ?? 0,
                coverURL: BiliURLNormalizer.normalize(f.cover),
                isDefault: idx == 0,
                containsResource: f.fav_state == 1
            )
        }
    }

    public func fetchFavFolderItems(mediaID: Int64, page: Int = 1) async throws -> [FavResourceItem] {
        try await fetchFavFolderPage(mediaID: mediaID, page: page).items
    }

    public func fetchFavFolderPage(mediaID: Int64, page: Int = 1, keyword: String = "",
                                   allFolders: Bool = false) async throws -> FavResourcePage {
        struct ResResp: Decodable, Sendable {
            let has_more: Bool?
            struct Media: Decodable, Sendable {
                struct Upper: Decodable, Sendable {
                    let mid: Int64?
                    let name: String?
                }
                struct CntInfo: Decodable, Sendable {
                    let play: Int?
                }
                let id: Int64
                let bvid: String?
                let title: String?
                let cover: String?
                let duration: Int?
                let upper: Upper?
                let cnt_info: CntInfo?
                let bv_id: String?
                let attr: Int?
                let fav_time: Int64?
            }
            let medias: [Media]?
        }

        var params = ["media_id": String(mediaID), "pn": String(page), "ps": "20", "platform": "web"]
        let term = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty {
            params["keyword"] = term
            params["type"] = allFolders ? "1" : "0"
            params["order"] = "mtime"
            params["tid"] = "0"
        }
        let payload: ResResp = try await client.requestData(
            urlString: "https://api.bilibili.com/x/v3/fav/resource/list", params: params
        )

        let items = (payload.medias ?? []).map { item in
            let bvid = (item.attr ?? 0) == 9 ? "" : (item.bvid ?? item.bv_id ?? "")
            return FavResourceItem(
                id: item.id,
                bvid: bvid,
                title: term.isEmpty ? (item.title ?? "") : BiliURLNormalizer.stripHTMLTags(item.title ?? ""),
                coverURL: BiliURLNormalizer.normalize(item.cover),
                duration: item.duration ?? 0,
                upperName: item.upper?.name ?? "",
                upperMid: item.upper?.mid ?? 0,
                playCount: item.cnt_info?.play ?? 0,
                favTime: item.fav_time ?? 0
            )
        }
        return FavResourcePage(items: items, hasMore: !items.isEmpty && (payload.has_more ?? (items.count >= 20)))
    }

    // MARK: - Messages (消息中心)

    public func fetchMessageUnread() async throws -> MessageUnread {
        try await client.requestData(
            urlString: "https://api.bilibili.com/x/msgfeed/unread"
        )
    }

    public enum NoticeKind: String, CaseIterable, Sendable {
        case reply, at, like
    }
    public struct NoticeCursor: Decodable, Sendable, Equatable {
        public let id: Int64?
        public let time: Int64?
        public let is_end: Bool?
    }
    public func fetchReplyMessages() async throws -> [MessageNotificationItem] {
        try await fetchNotifications(.reply).items
    }

    public func fetchNotifications(_ kind: NoticeKind, before: NoticeCursor? = nil) async throws
        -> (items: [MessageNotificationItem], next: NoticeCursor?) {
        struct Profile: Decodable {
            let mid: Int64?
            let nickname, avatar, uname, face: String?
        }
        struct Detail: Decodable {
            let title, source_content, target_reply_content, uri, business, desc, content: String?
        }
        struct Notice: Decodable {
            let id: Int64
            let user: Profile?
            let users: [Profile]?
            let item: Detail?
            let reply_time, at_time, like_time: Int64?
        }
        struct Group: Decodable {
            let items: [Notice]?
            let cursor: NoticeCursor?
        }
        struct Response: Decodable, Sendable {
            let items: [Notice]?
            let cursor: NoticeCursor?
            let total: Group?
            let latest: Group?
        }
        var params = ["platform":"web", "build":"0", "mobi_app":"web"]
        if let id = before?.id, let time = before?.time {
            params["id"] = String(id)
            params[kind.rawValue + "_time"] = String(time)
        }
        let payload: Response = try await client.requestData(
            urlString: "https://api.bilibili.com/x/msgfeed/\(kind.rawValue)", params: params,
            referer: "https://message.bilibili.com/")
        let cursor = payload.total?.cursor ?? payload.cursor
        let rows = (before == nil ? payload.latest?.items ?? [] : []) + (payload.total?.items ?? payload.items ?? [])
        var seen: Set<Int64> = []
        let result = rows.compactMap { msg -> MessageNotificationItem? in
            guard seen.insert(msg.id).inserted else { return nil }
            let author = msg.user ?? msg.users?.first
            let content = [msg.item?.source_content, msg.item?.content, msg.item?.desc, msg.item?.target_reply_content]
                .compactMap { $0 }.first { !$0.isEmpty } ?? ""
            return MessageNotificationItem(
                id: msg.id, userName: author?.nickname ?? author?.uname ?? "哔哩哔哩用户",
                userAvatarURL: BiliURLNormalizer.normalize(author?.avatar ?? author?.face),
                userMid: author?.mid ?? 0, content: content,
                sourceTitle: msg.item?.title ?? msg.item?.business ?? "",
                targetBVID: Self.extractBVID(from: msg.item?.uri), targetAID: nil,
                time: msg.reply_time ?? msg.like_time ?? msg.at_time ?? 0,
                targetURL: BiliURLNormalizer.normalize(msg.item?.uri))
        }
        let more = cursor != before && cursor?.id != nil && cursor?.time != nil && cursor?.is_end != true && !result.isEmpty
        return (result, more ? cursor : nil)
    }

    public struct FollowedSeries: Identifiable, Sendable, Decodable {
        public struct Episode: Sendable, Decodable {
            public let index_show: String?
            public let publishedAt: Date?
            private enum CodingKeys: String, CodingKey { case index_show, pub_time, pub_ts }
            public init(from decoder: Decoder) throws {
                let data = try decoder.container(keyedBy: CodingKeys.self)
                index_show = try? data.decode(String.self, forKey: .index_show)
                let seconds = (try? data.decode(Int64.self, forKey: .pub_time)) ??
                    (try? data.decode(Int64.self, forKey: .pub_ts))
                publishedAt = seconds.flatMap { $0 > 0 ? Date(timeIntervalSince1970: Double($0)) : nil }
            }
        }
        public let season_id: Int64
        public let title: String
        public let cover, progress: String?
        public let new_ep: Episode?
        public var id: Int64 { season_id }
        public var coverURL: URL? { BiliURLNormalizer.normalize(cover) }
    }

    public func fetchFollowedSeries(mid: Int64, page: Int) async throws -> (items: [FollowedSeries], total: Int) {
        struct Response: Sendable, Decodable {
            let list: [FollowedSeries]?
            let total: Int
        }
        let result: Response = try await client.requestData(
            urlString: "https://api.bilibili.com/x/space/bangumi/follow/list",
            params: ["vmid":String(mid), "type":"1", "pn":String(page), "ps":"20", "follow_status":"0"],
            referer: "https://space.bilibili.com/\(mid)/bangumi")
        return (result.list ?? [], result.total)
    }

    private static func extractBVID(from uri: String?) -> String? {
        guard let uri else { return nil }
        let pattern = #"BV[0-9A-Za-z]{10}"#
        if let range = uri.range(of: pattern, options: .regularExpression) {
            return String(uri[range])
        }
        return nil
    }
}
