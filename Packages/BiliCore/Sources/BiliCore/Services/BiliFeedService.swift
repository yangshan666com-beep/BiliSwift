import Foundation

public struct BiliFeedService: Sendable {
    private let client: BiliAPIClient

    public init(client: BiliAPIClient = .shared) {
        self.client = client
    }

    /// Fetches Bilibili Web homepage personalized recommendations (`/x/web-interface/wbi/index/top/feed/rcmd`).
    public func fetchHomeRecommendations(freshIndex: Int = 1, pageSize: Int = 16) async throws -> [BiliVideoCard] {
        struct RcmdResponse: Decodable, Sendable {
            struct Item: Decodable, Sendable {
                struct Owner: Decodable, Sendable {
                    let mid: Int64?
                    let name: String?
                    let face: String?
                }
                struct Stat: Decodable, Sendable {
                    let view: Int?
                    let like: Int?
                    let danmaku: Int?
                }
                struct RcmdReason: Decodable, Sendable {
                    let content: String?
                }
                let id: Int64?
                let bvid: String?
                let cid: Int64?
                let goto: String?
                let pic: String?
                let title: String?
                let duration: Int?
                let pubdate: Int64?
                let owner: Owner?
                let stat: Stat?
                struct Extras: Decodable, Sendable {
                    let labels: [String]
                    let promoted: Bool
                    enum Keys: String, CodingKey { case tag, tags, tag_name, is_ad, is_promotion, ad_info, badge, business_info }
                    struct Name: Decodable { var tag_name: String?; var name: String?; var text: String? }
                    init(from decoder: Decoder) throws {
                        let box = try decoder.container(keyedBy: Keys.self)
                        var result: [String] = []
                        for key in [Keys.tag, .tags, .tag_name] {
                            if let value = try? box.decode(String.self, forKey: key) { result.append(value) }
                            if let list = try? box.decode([String].self, forKey: key) { result += list }
                            if let list = try? box.decode([Name].self, forKey: key) {
                                result += list.compactMap { $0.tag_name ?? $0.name ?? $0.text }
                            }
                        }
                        labels = result
                        let badge = (try? box.decode(String.self, forKey: .badge)) ?? (try? box.decode(Name.self, forKey: .badge).text)
                        let flag = [Keys.is_ad, .is_promotion].contains { key in
                            (try? box.decode(Bool.self, forKey: key)) == true ||
                            (try? box.decode(Int.self, forKey: key)) == 1
                        }
                        let ad = (try? box.decode([String: Ignored].self, forKey: .ad_info))?.isEmpty == false
                        promoted = flag || ad || badge == "创作推广"
                    }
                    struct Ignored: Decodable {}
                }
                let rcmd_reason: RcmdReason?
                let tname: String?
            }
            struct Row: Decodable, Sendable {
                let value: Item?
                let extras: Item.Extras?
                init(from decoder: Decoder) throws {
                    value = try? Item(from: decoder)
                    extras = try? Item.Extras(from: decoder)
                }
            }
            let item: [Row]?
        }

        let payload: RcmdResponse = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/wbi/index/top/feed/rcmd",
            params: [
                "y_num": "4",
                "fresh_type": "4",
                "feed_version": "V8",
                "fresh_idx_1h": String(freshIndex),
                "fetch_row": "1",
                "fresh_idx": String(freshIndex),
                "brush": String(freshIndex),
                "homepage_ver": "1",
                "ps": String(pageSize)
            ],
            useWBI: true
        )

        return (payload.item ?? []).compactMap { row in
            guard let item = row.value, let bvid = item.bvid, !bvid.isEmpty, let title = item.title else {
                return nil
            }
            return BiliVideoCard(
                aid: item.id ?? 0,
                bvid: bvid,
                cid: item.cid ?? 0,
                title: title,
                coverURL: BiliURLNormalizer.normalize(item.pic),
                duration: item.duration ?? 0,
                ownerMid: item.owner?.mid ?? 0,
                ownerName: item.owner?.name ?? "UP主",
                ownerFaceURL: BiliURLNormalizer.normalize(item.owner?.face),
                viewCount: item.stat?.view ?? 0,
                danmakuCount: item.stat?.danmaku ?? 0,
                likeCount: item.stat?.like ?? 0,
                pubDate: item.pubdate ?? 0,
                rcmdReason: item.rcmd_reason?.content,
                tags: row.extras?.labels ?? [],
                isCreativePromotion: row.extras?.promoted == true || item.goto == "ad",
                tname: item.tname
            )
        }
    }

    /// Fetches Popular (综合热门) videos (`/x/web-interface/popular`).
    public func fetchPopular(page: Int = 1, pageSize: Int = 20) async throws -> [BiliVideoCard] {
        struct PopularResponse: Decodable, Sendable {
            let list: [RawArchiveVideo]?
        }
        let payload: PopularResponse = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/popular",
            params: ["pn": String(page), "ps": String(pageSize)]
        )
        return (payload.list ?? []).map { $0.toVideoCard() }
    }

    /// Fetches the list of Weekly Must-Watch (每周必看) issues.
    public func fetchWeeklySeriesList() async throws -> [WeeklySeriesSummary] {
        struct SeriesListResponse: Decodable, Sendable {
            struct Item: Decodable, Sendable {
                let number: Int
                let subject: String
                let name: String
            }
            let list: [Item]?
        }
        let payload: SeriesListResponse = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/popular/series/list"
        )
        return (payload.list ?? []).map {
            WeeklySeriesSummary(number: $0.number, subject: $0.subject, name: $0.name)
        }
    }

    /// Fetches videos for a specific Weekly Must-Watch issue.
    public func fetchWeeklySeriesVideos(number: Int) async throws -> [BiliVideoCard] {
        struct SeriesOneResponse: Decodable, Sendable {
            let list: [RawArchiveVideo]?
        }
        let payload: SeriesOneResponse = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/popular/series/one",
            params: ["number": String(number)],
            useWBI: true,
            referer: "https://www.bilibili.com/v/popular/weekly"
        )
        return (payload.list ?? []).map { $0.toVideoCard() }
    }

    /// Fetches Precious (入站必刷) classic videos.
    public func fetchPreciousVideos() async throws -> [BiliVideoCard] {
        struct PreciousResponse: Decodable, Sendable {
            let list: [RawArchiveVideo]?
        }
        let payload: PreciousResponse = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/popular/precious",
            params: ["page_size": "100", "page": "1"]
        )
        return (payload.list ?? []).map { $0.toVideoCard() }
    }

    /// Fetches Web Ranking (排行榜) by partition `rid` (`0` = 全站).
    public func fetchRanking(rid: Int = 0, type: String = "all") async throws -> [BiliVideoCard] {
        struct RankingResponse: Decodable, Sendable {
            let list: [RawArchiveVideo]?
        }
        let payload: RankingResponse = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/ranking/v2",
            params: ["rid": String(rid), "type": type],
            useWBI: true
        )
        return (payload.list ?? []).map { $0.toVideoCard() }
    }

    /// Fetches partition/region latest submissions (`/x/web-interface/newlist`).
    public func fetchPartitionVideos(rid: Int, page: Int = 1, pageSize: Int = 20) async throws -> [BiliVideoCard] {
        struct NewListResponse: Decodable, Sendable {
            let archives: [RawArchiveVideo]?
        }
        let payload: NewListResponse = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/newlist",
            params: ["rid": String(rid), "pn": String(page), "ps": String(pageSize)]
        )
        return (payload.archives ?? []).map { $0.toVideoCard() }
    }
}

/// Decodes Bilibili's polymorphic `rcmd_reason` field which arrives as `{ "content": "..." }` in `/popular`,
/// as a plain `String` in `/view/detail` (`Related`), or as `null` in `/ranking/v2`.
struct FlexRcmdReason: Decodable, Sendable {
    let text: String?

    private struct ObjectPayload: Decodable {
        let content: String?
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if single.decodeNil() {
                self.text = nil
                return
            }
            if let str = try? single.decode(String.self) {
                self.text = str.isEmpty ? nil : str
                return
            }
            if let obj = try? single.decode(ObjectPayload.self) {
                let trimmed = obj.content?.trimmingCharacters(in: .whitespacesAndNewlines)
                self.text = (trimmed?.isEmpty == false) ? trimmed : nil
                return
            }
        }
        self.text = nil
    }
}

/// Shared internal decoder for standard Bilibili Archive objects (popular, ranking, related, region).
struct RawArchiveVideo: Decodable, Sendable {
    let aid: Int64?
    let bvid: String?
    let cid: Int64?
    let pic: String?
    let title: String?
    let duration: Int?
    let pubdate: Int64?
    let tname: String?
    let owner: VideoOwner?
    let stat: VideoStat?
    let rcmd_reason: FlexRcmdReason?
    let rcmd_reason_v2: String?

    func toVideoCard() -> BiliVideoCard {
        BiliVideoCard(
            aid: aid ?? 0,
            bvid: bvid ?? "",
            cid: cid ?? 0,
            title: title ?? "",
            coverURL: BiliURLNormalizer.normalize(pic),
            duration: duration ?? 0,
            ownerMid: owner?.mid ?? 0,
            ownerName: owner?.name ?? "UP主",
            ownerFaceURL: owner?.avatarURL,
            viewCount: stat?.view ?? 0,
            danmakuCount: stat?.danmaku ?? 0,
            likeCount: stat?.like ?? 0,
            pubDate: pubdate ?? 0,
            rcmdReason: rcmd_reason?.text ?? rcmd_reason_v2,
            tname: tname
        )
    }
}
