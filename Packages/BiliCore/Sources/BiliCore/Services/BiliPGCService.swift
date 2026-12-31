import Foundation

public struct BiliPGCService: Sendable {
    private let client: BiliAPIClient

    public init(client: BiliAPIClient = .shared) {
        self.client = client
    }

    /// Fetches the 7-day Bangumi/Guochuang release timeline (`types`: 1 = 番剧, 4 = 国创).
    public func fetchTimeline(types: Int = 1) async throws -> [BangumiTimelineDay] {
        struct RawDay: Decodable, Sendable {
            struct RawEp: Decodable, Sendable {
                let season_id: Int64
                let episode_id: Int64?
                let title: String?
                let square_cover: String?
                let cover: String?
                let pub_index: String?
                let pub_time: String?
                let published: Int?
            }
            let date: String
            let day_of_week: Int
            let is_today: Int?
            let episodes: [RawEp]?
        }

        let days: [RawDay] = try await client.requestData(
            urlString: "https://api.bilibili.com/pgc/web/timeline",
            params: [
                "types": String(types),
                "before": "3",
                "after": "3"
            ]
        )

        return days.map { day in
            BangumiTimelineDay(
                date: day.date,
                dayOfWeek: day.day_of_week,
                isToday: (day.is_today ?? 0) == 1,
                episodes: (day.episodes ?? []).map { ep in
                    BangumiTimelineItem(
                        seasonID: ep.season_id,
                        episodeID: ep.episode_id ?? 0,
                        title: ep.title ?? "",
                        coverURL: BiliURLNormalizer.normalize(ep.square_cover ?? ep.cover),
                        pubIndex: ep.pub_index ?? "",
                        pubTime: ep.pub_time ?? "",
                        isPublished: (ep.published ?? 0) == 1
                    )
                }
            )
        }
    }

    /// Fetches popular Bangumi/PGC index catalog (`season_type`: 1=番剧, 2=电影, 3=纪录片, 4=国创, 5=电视剧).
    public func fetchSeasonIndex(seasonType: Int = 1, page: Int = 1, pageSize: Int = 20) async throws -> [SearchBangumiItem] {
        struct IndexResp: Decodable, Sendable {
            struct Item: Decodable, Sendable {
                let season_id: Int64
                let media_id: Int64?
                let title: String?
                let cover: String?
                let index_show: String?
                let score: String?
                let order: String?
            }
            let list: [Item]?
        }

        let payload: IndexResp = try await client.requestData(
            urlString: "https://api.bilibili.com/pgc/season/index/result",
            params: [
                "season_type": String(seasonType),
                "type": "1",
                "st": String(seasonType),
                "order": "2",
                "sort": "0",
                "page": String(page),
                "pagesize": String(pageSize)
            ]
        )

        return (payload.list ?? []).map {
            SearchBangumiItem(
                seasonID: $0.season_id,
                mediaID: $0.media_id ?? 0,
                title: $0.title ?? "",
                coverURL: BiliURLNormalizer.normalize($0.cover),
                areas: "",
                styles: $0.order ?? "",
                indexShow: $0.index_show ?? "",
                score: Double($0.score ?? ""),
                desc: ""
            )
        }
    }

    /// Fetches full details and episode list for a Bangumi/Movie season (`/pgc/view/web/season`).
    public func fetchSeasonDetail(seasonID: Int64) async throws -> BangumiSeasonDetail {
        struct SeasonPayload: Decodable, Sendable {
            struct Rating: Decodable, Sendable {
                let score: Double?
                let count: Int?
            }
            struct Stat: Decodable, Sendable {
                let views: Int?
                let favorites: Int?
            }
            struct NewEp: Decodable, Sendable {
                let desc: String?
            }
            struct Episode: Decodable, Sendable {
                let id: Int64
                let aid: Int64?
                let bvid: String?
                let cid: Int64?
                let title: String?
                let long_title: String?
                let cover: String?
                let badge: String?
                let pub_time: Int64?
            }
            let season_id: Int64
            let title: String?
            let evaluate: String?
            let cover: String?
            let rating: Rating?
            let stat: Stat?
            let new_ep: NewEp?
            let episodes: [Episode]?
        }

        let payload: SeasonPayload = try await client.requestData(
            urlString: "https://api.bilibili.com/pgc/view/web/season",
            params: ["season_id": String(seasonID)]
        )

        return BangumiSeasonDetail(
            seasonID: payload.season_id,
            title: payload.title ?? "",
            evaluate: payload.evaluate ?? "",
            coverURL: BiliURLNormalizer.normalize(payload.cover),
            score: payload.rating?.score,
            scoreCount: payload.rating?.count,
            views: payload.stat?.views ?? 0,
            favorites: payload.stat?.favorites ?? 0,
            newEpDesc: payload.new_ep?.desc ?? "",
            episodes: (payload.episodes ?? []).map {
                BangumiEpisode(
                    epID: $0.id,
                    aid: $0.aid ?? 0,
                    bvid: $0.bvid ?? "",
                    cid: $0.cid ?? 0,
                    title: $0.title ?? "",
                    longTitle: $0.long_title ?? "",
                    coverURL: BiliURLNormalizer.normalize($0.cover),
                    badge: $0.badge,
                    publishedAt: $0.pub_time.flatMap { $0 > 0 ? Date(timeIntervalSince1970: Double($0)) : nil }
                )
            }
        )
    }

    /// Fetches playback URL for a PGC episode (`/pgc/player/web/playurl`).
    public func fetchPGCPlayURL(epID: Int64, cid: Int64, quality: Int = VideoQuality.q1080p.rawValue, preferDASH: Bool = false) async throws -> PlayURLResult {
        try await client.requestData(
            urlString: "https://api.bilibili.com/pgc/player/web/playurl",
            params: [
                "ep_id": String(epID),
                "cid": String(cid),
                "qn": String(quality),
                "fnval": preferDASH ? "4048" : "1",
                "fourk": "1"
            ],
            referer: "https://www.bilibili.com/bangumi/play/ep\(epID)"
        )
    }
}
