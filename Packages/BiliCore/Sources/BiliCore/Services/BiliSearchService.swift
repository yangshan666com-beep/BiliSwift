import Foundation

public struct BiliSearchService: Sendable {
    private let client: BiliAPIClient

    public init(client: BiliAPIClient = .shared) {
        self.client = client
    }

    public func fetchHotSearch() async throws -> [HotSearchItem] {
        struct SquarePayload: Decodable, Sendable {
            struct Trending: Decodable, Sendable {
                struct Item: Decodable, Sendable {
                    let keyword: String?
                    let show_name: String?
                    let icon: String?
                    let position: Int?
                }
                let list: [Item]?
            }
            let trending: Trending?
        }

        let payload: SquarePayload = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/wbi/search/square",
            params: ["limit": "20"],
            useWBI: true
        )
        return (payload.trending?.list ?? []).enumerated().compactMap { idx, item in
            guard let kw = item.keyword, !kw.isEmpty else { return nil }
            return HotSearchItem(
                id: "\(idx)-\(kw)",
                keyword: kw,
                showName: item.show_name ?? kw,
                iconURL: BiliURLNormalizer.normalize(item.icon),
                position: item.position ?? (idx + 1)
            )
        }
    }

    public func fetchSuggestions(term: String) async throws -> [String] {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        struct SuggestRoot: Decodable, Sendable {
            struct ResultContainer: Decodable, Sendable {
                struct Tag: Decodable, Sendable {
                    let value: String?
                }
                let tag: [Tag]?
            }
            let result: ResultContainer?
        }

        let root: SuggestRoot = try await client.requestRawJSON(
            urlString: "https://s.search.bilibili.com/main/suggest",
            params: ["term": trimmed, "main_ver": "v1", "func": "suggest"]
        )
        return (root.result?.tag ?? []).compactMap(\.value)
    }

    public func searchVideos(
        keyword: String,
        page: Int = 1,
        order: BiliSearchOrder = .totalrank,
        duration: BiliSearchDuration = .all
    ) async throws -> [BiliVideoCard] {
        struct SearchResp: Decodable, Sendable {
            struct Item: Decodable, Sendable {
                let aid: Int64?
                let bvid: String?
                let title: String?
                let pic: String?
                let duration: FlexInt?
                let mid: Int64?
                let author: String?
                let upic: String?
                let play: FlexInt?
                let video_review: FlexInt?
                let like: Int?
                let pubdate: Int64?
                let typename: String?
            }
            let result: [Item]?
        }

        let payload: SearchResp = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/wbi/search/type",
            params: [
                "search_type": BiliSearchType.video.rawValue,
                "keyword": keyword,
                "page": String(page),
                "order": order.rawValue,
                "duration": String(duration.rawValue)
            ],
            useWBI: true,
            referer: "https://search.bilibili.com/"
        )

        return (payload.result ?? []).compactMap { item in
            guard let bvid = item.bvid, !bvid.isEmpty else { return nil }
            return BiliVideoCard(
                aid: item.aid ?? 0,
                bvid: bvid,
                title: item.title ?? "",
                coverURL: BiliURLNormalizer.normalize(item.pic),
                duration: item.duration?.value ?? 0,
                ownerMid: item.mid ?? 0,
                ownerName: item.author ?? "UP主",
                ownerFaceURL: BiliURLNormalizer.normalize(item.upic),
                viewCount: item.play?.value ?? 0,
                danmakuCount: item.video_review?.value ?? 0,
                likeCount: item.like ?? 0,
                pubDate: item.pubdate ?? 0,
                tname: item.typename
            )
        }
    }

    public func searchUsers(keyword: String, page: Int = 1) async throws -> [SearchUserItem] {
        struct Resp: Decodable, Sendable {
            struct Item: Decodable, Sendable {
                let mid: Int64
                let uname: String?
                let usign: String?
                let upic: String?
                let fans: Int?
                let videos: Int?
                let level: Int?
                let is_senior_member: FlexInt?
            }
            let result: [Item]?
        }

        let payload: Resp = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/wbi/search/type",
            params: [
                "search_type": BiliSearchType.user.rawValue,
                "keyword": keyword,
                "page": String(page)
            ],
            useWBI: true,
            referer: "https://search.bilibili.com/"
        )

        return (payload.result ?? []).map {
            SearchUserItem(
                mid: $0.mid,
                uname: BiliURLNormalizer.stripHTMLTags($0.uname ?? ""),
                sign: $0.usign ?? "",
                avatarURL: BiliURLNormalizer.normalize($0.upic),
                fans: $0.fans ?? 0,
                videos: $0.videos ?? 0,
                level: $0.level ?? -1, isSenior: $0.is_senior_member?.value == 1
            )
        }
    }

    public func searchBangumi(keyword: String, type: BiliSearchType = .bangumi, page: Int = 1) async throws -> [SearchBangumiItem] {
        let term = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        let direct = try await mediaPage(term, type: type, page: page)
        try Task.checkCancellation()
        guard page == 1, type == .bangumi,
              let prefix = Self.seriesPrefix(term, results: direct) else { return direct }
        // An imprecise subtitle can return another season, not an empty page.
        // Ask for the series once. Only closely matching real titles can join.
        do {
            let other = try await mediaPage(prefix, type: type, page: 1)
            try Task.checkCancellation()
            return Self.rankSeasons(term, direct: direct, related: other)
        } catch {
            try Task.checkCancellation()
            if direct.isEmpty { throw error }
            return direct
        }
    }

    private static func normalizedTitle(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    static func seriesPrefix(_ term: String, results: [SearchBangumiItem]) -> String? {
        let key = normalizedTitle(term)
        guard (6...48).contains(key.count), key.prefix(4).allSatisfy({ $0.unicodeScalars.first?.properties.isIdeographic == true }),
              !results.contains(where: { normalizedTitle($0.title).contains(key) }) else { return nil }
        return String(key.prefix(4))
    }

    static func rankSeasons(_ term: String, direct: [SearchBangumiItem],
                            related: [SearchBangumiItem]) -> [SearchBangumiItem] {
        let key = Array(normalizedTitle(term))
        let prefix = String(key.prefix(4))
        // Minimum edit distance to a title prefix. Audio/version labels after
        // a matching subtitle are free. Preserve server order for equal scores.
        func distance(_ title: String) -> Int {
            var prior = Array(0...key.count)
            var best = key.count
            for ch in normalizedTitle(title).prefix(key.count * 2) {
                var next = [prior[0] + 1]
                for (i, wanted) in key.enumerated() {
                    next.append(min(prior[i + 1] + 1, next[i] + 1, prior[i] + (wanted == ch ? 0 : 1)))
                }
                best = min(best, next[key.count])
                prior = next
            }
            return best
        }
        var seen: Set<Int64> = []
        let matches = (direct + related).enumerated().compactMap { index, item -> (Int, Int, SearchBangumiItem)? in
            guard seen.insert(item.seasonID).inserted else { return nil }
            let score = distance(item.title)
            guard index < direct.count || (normalizedTitle(item.title).hasPrefix(prefix)
                && score <= min(3, max(1, key.count / 3))) else { return nil }
            let shared = zip(key, normalizedTitle(item.title)).prefix { $0 == $1 }.count
            return (score * (key.count + 1) - shared, index, item)
        }
        return matches.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map { $0.2 }
    }

    private func mediaPage(_ keyword: String, type: BiliSearchType, page: Int) async throws -> [SearchBangumiItem] {
        struct Resp: Decodable, Sendable {
            struct MediaScore: Decodable, Sendable {
                let score: Double?
            }
            struct Item: Decodable, Sendable {
                let season_id: Int64?
                let media_id: Int64?
                let title: String?
                let cover: String?
                let areas: String?
                let styles: String?
                let index_show: String?
                let desc: String?
                let media_score: MediaScore?
            }
            let result: [Item]?
        }

        struct Combined: Decodable, Sendable {
            struct Group: Decodable, Sendable {
                let result_type: String?
                let data: [Resp.Item]?
                enum CodingKeys: String, CodingKey { case result_type, data }
                init(from decoder: Decoder) throws {
                    let keys = try decoder.container(keyedBy: CodingKeys.self)
                    result_type = try keys.decodeIfPresent(String.self, forKey: .result_type)
                    if result_type == BiliSearchType.bangumi.rawValue || result_type == BiliSearchType.movie.rawValue {
                        data = try? keys.decode([Resp.Item].self, forKey: .data)
                    } else { data = nil }
                }
            }
            let result: [Group]?
        }
        let payload: Resp = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/wbi/search/type",
            params: [
                "search_type": type.rawValue,
                "keyword": keyword,
                "page": String(page)
            ],
            useWBI: true,
            referer: "https://search.bilibili.com/"
        )

        var rows = payload.result ?? []
        if page == 1 && !rows.contains(where: { ($0.season_id ?? 0) > 0 }) {
            try Task.checkCancellation()
            let all: Combined = try await client.requestData(
                urlString: "https://api.bilibili.com/x/web-interface/wbi/search/all/v2",
                params: ["keyword": keyword, "page": "1"], useWBI: true,
                referer: "https://search.bilibili.com/")
            rows = all.result?.first { $0.result_type == type.rawValue }?.data ?? []
        }
        var seen = Set<Int64>()
        return rows.compactMap { item in
            guard let sid = item.season_id, sid > 0, seen.insert(sid).inserted else { return nil }
            return SearchBangumiItem(
                seasonID: sid,
                mediaID: item.media_id ?? 0,
                title: BiliURLNormalizer.stripHTMLTags(item.title ?? ""),
                coverURL: BiliURLNormalizer.normalize(item.cover),
                areas: item.areas ?? "",
                styles: item.styles ?? "",
                indexShow: item.index_show ?? "",
                score: item.media_score?.score,
                desc: item.desc ?? ""
            )
        }
    }

    public func searchLiveRooms(keyword: String, page: Int = 1) async throws -> [BiliLiveRoom] {
        struct Resp: Decodable, Sendable {
            struct Item: Decodable, Sendable {
                let roomid: Int64?
                let uid: Int64?
                let title: String?
                let uname: String?
                let user_cover: String?
                let uface: String?
                let cate_name: String?
                let online: Int?
                let live_status: Int?
            }
            let result: [Item]?
        }

        let payload: Resp = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/wbi/search/type",
            params: [
                "search_type": BiliSearchType.live.rawValue,
                "keyword": keyword,
                "page": String(page)
            ],
            useWBI: true,
            referer: "https://search.bilibili.com/"
        )

        return (payload.result ?? []).compactMap { item in
            guard let roomID = item.roomid else { return nil }
            let online = item.online ?? 0
            return BiliLiveRoom(
                roomID: roomID,
                uid: item.uid ?? 0,
                title: BiliURLNormalizer.stripHTMLTags(item.title ?? ""),
                uname: item.uname ?? "主播",
                coverURL: BiliURLNormalizer.normalize(item.user_cover),
                avatarURL: BiliURLNormalizer.normalize(item.uface),
                areaName: item.cate_name ?? "直播",
                onlineText: BiliFormatters.compactCount(online),
                onlineCount: online,
                isLive: (item.live_status ?? 1) == 1
            )
        }
    }

    public func searchArticles(keyword: String, page: Int = 1) async throws -> [SearchArticleItem] {
        struct Resp: Decodable, Sendable {
            struct Item: Decodable, Sendable {
                let id: Int64
                let title: String?
                let desc: String?
                let image_urls: [String]?
                let category_name: String?
                let view: Int?
                let like: Int?
            }
            let result: [Item]?
        }

        let payload: Resp = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/wbi/search/type",
            params: [
                "search_type": BiliSearchType.article.rawValue,
                "keyword": keyword,
                "page": String(page)
            ],
            useWBI: true,
            referer: "https://search.bilibili.com/"
        )

        return (payload.result ?? []).map {
            SearchArticleItem(
                id: $0.id,
                title: BiliURLNormalizer.stripHTMLTags($0.title ?? ""),
                desc: BiliURLNormalizer.stripHTMLTags($0.desc ?? ""),
                coverURL: BiliURLNormalizer.normalize($0.image_urls?.first),
                categoryName: $0.category_name ?? "专栏",
                viewCount: $0.view ?? 0,
                likeCount: $0.like ?? 0
            )
        }
    }
}
