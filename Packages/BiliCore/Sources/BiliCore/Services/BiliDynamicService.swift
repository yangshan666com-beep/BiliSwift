import Foundation

public struct BiliDynamicService: Sendable {
    private let client: BiliAPIClient

    public init(client: BiliAPIClient = .shared) {
        self.client = client
    }

    /// Fetches the top portal bar of followed UP hosts who posted recent updates.
    public func fetchPortalUPs() async throws -> [DynamicPortalUP] {
        struct PortalResp: Decodable, Sendable {
            struct UPItem: Decodable, Sendable {
                let mid: Int64
                let uname: String
                let face: String?
                let has_update: Bool?
            }
            let up_list: [UPItem]?
        }

        let payload: PortalResp = try await client.requestData(
            urlString: "https://api.bilibili.com/x/polymer/web-dynamic/v1/portal",
            referer: "https://t.bilibili.com/"
        )
        return (payload.up_list ?? []).map {
            DynamicPortalUP(
                mid: $0.mid,
                name: $0.uname,
                avatarURL: BiliURLNormalizer.normalize($0.face),
                hasUpdate: $0.has_update ?? false
            )
        }
    }

    /// Fetches the Polymer Web Dynamic feed (`/x/polymer/web-dynamic/v1/feed/all`), optionally filtered by type or host mid.
    public func fetchFeed(
        filter: DynamicFeedFilter = .all,
        hostMid: Int64? = nil,
        offset: String? = nil
    ) async throws -> DynamicFeedPage {
        var params: [String: String] = [
            "type": filter.rawValue,
            "features": "itemOpusStyle"
        ]
        if let hostMid {
            params["host_mid"] = String(hostMid)
        }
        if let offset, !offset.isEmpty {
            params["offset"] = offset
        }

        let payload: RawDynamicFeedResponse = try await client.requestData(
            urlString: "https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/all",
            params: params,
            referer: "https://t.bilibili.com/"
        )

        return DynamicFeedPage(
            items: (payload.items ?? []).compactMap { $0.toModel() },
            nextOffset: payload.offset,
            hasMore: payload.has_more ?? false
        )
    }

    /// Fetches a specific user's dynamic posts (`/x/polymer/web-dynamic/v1/feed/space`).
    public func fetchSpaceDynamics(hostMid: Int64, offset: String? = nil) async throws -> DynamicFeedPage {
        var params: [String: String] = [
            "host_mid": String(hostMid),
            "features": "itemOpusStyle"
        ]
        if let offset, !offset.isEmpty {
            params["offset"] = offset
        }

        let payload: RawDynamicFeedResponse = try await client.requestData(
            urlString: "https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/space",
            params: params,
            useWBI: true,
            referer: "https://space.bilibili.com/\(hostMid)/dynamic"
        )

        return DynamicFeedPage(
            items: (payload.items ?? []).compactMap { $0.toModel() },
            nextOffset: payload.offset,
            hasMore: payload.has_more ?? false
        )
    }

    /// Public event posts by 哔哩哔哩大会员. Never treat user replies,
    /// unverified reposts, recaps or ordinary film recommendations as invitations.
    public func screenings() async throws -> [ScreeningNotice] {
        struct Page: Decodable, Sendable {
            struct Cards: Decodable, Sendable {
                struct Card: Decodable, Sendable {
                    let dynamic_card_item: RawDynamicItem?
                    enum Keys: CodingKey { case dynamic_card_item }
                    init(from decoder: Decoder) throws {
                        let box = try decoder.container(keyedBy: Keys.self)
                        dynamic_card_item = try? box.decode(RawDynamicItem.self, forKey: .dynamic_card_item)
                    }
                }
                let items: [Card]
            }
            let topic_card_list: Cards
        }
        let official: Int64 = 321173469
        func topic() async throws -> [BiliDynamicItem] {
            let response: Page = try await client.requestData(
                urlString: "https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/topic",
                params: ["topic_id":"1048845", "sort_by":"2"],
                referer: "https://www.bilibili.com/v/topic/detail/?topic_id=1048845")
            return response.topic_card_list.items.compactMap { $0.dynamic_card_item?.toModel() }
        }
        async let page = try? topic()
        async let feed = try? fetchSpaceDynamics(hostMid: official)
        let (topicPosts, account) = await (page, feed)
        guard topicPosts != nil || account != nil else { throw URLError(.badServerResponse) }
        var seen = Set<String>()
        return ((topicPosts ?? []) + (account?.items ?? [])).compactMap { item -> ScreeningNotice? in
            guard let event = ScreeningNotice(item), seen.insert(event.id).inserted else { return nil }
            return event
        }.sorted { $0.id.count == $1.id.count ? $0.id > $1.id : $0.id.count > $1.id.count }
    }

    /// Likes or unlikes a dynamic post.
    public func toggleLike(dynamicID: String, like: Bool) async throws {
        struct LikeBody: Encodable, Sendable {
            let dyn_id_str: String
            let up: Int
        }
        let _: BiliEmptyData = try await client.postJSON(
            urlString: "https://api.bilibili.com/x/dynamic/feed/operate/like",
            body: LikeBody(dyn_id_str: dynamicID, up: like ? 1 : 2),
            referer: "https://t.bilibili.com/"
        )
    }
}

// MARK: - Polymer Dynamic JSON Decoder

struct RawDynamicFeedResponse: Decodable, Sendable {
    let has_more: Bool?
    let offset: String?
    let items: [RawDynamicItem]?
}

struct RawDynamicItem: Decodable, Sendable {
    struct FlexibleID: Decodable, Sendable {
        let value: Int64
        init(from decoder: Decoder) throws {
            let single = try decoder.singleValueContainer()
            if let number = try? single.decode(Int64.self) { value = number }
            else { value = Int64((try? single.decode(String.self)) ?? "") ?? 0 }
        }
    }
    struct Basic: Decodable, Sendable {
        let comment_id_str: String?
        let comment_type: Int?
    }

    struct Modules: Decodable, Sendable {
        struct Author: Decodable, Sendable {
            let mid: Int64?
            let name: String?
            let face: String?
            let pub_time: String?
            let pub_ts: FlexibleID?
            let pub_action: String?
        }

        struct TextNode: Decodable, Sendable {
            let text: String?
        }

        struct Major: Decodable, Sendable {
            struct Archive: Decodable, Sendable {
                struct Stat: Decodable, Sendable {
                    let play: String?
                    let danmaku: String?
                }
                struct Badge: Decodable, Sendable {
                    let text: String?
                }
                let aid: FlexibleID?
                let bvid: String?
                let title: String?
                let cover: String?
                let duration_text: String?
                let stat: Stat?
                let badge: Badge?
            }

            struct Draw: Decodable, Sendable {
                struct Pic: Decodable, Sendable {
                    let src: String?
                }
                let items: [Pic]?
            }

            struct Opus: Decodable, Sendable {
                struct Summary: Decodable, Sendable {
                    let text: String?
                }
                struct Pic: Decodable, Sendable {
                    let url: String?
                }
                let title: String?
                let summary: Summary?
                let pics: [Pic]?
            }

            struct LiveRcmd: Decodable, Sendable {
                let content: String?
            }

            struct Note: Decodable, Sendable { let tips: String? }
            struct Article: Decodable, Sendable {
                let title: String?
                let desc: String?
                let covers: [String]?
            }
            let none: Note?
            let article: Article?
            let type: String?
            let archive: Archive?
            let draw: Draw?
            let opus: Opus?
            let live_rcmd: LiveRcmd?
        }

        struct DynamicBody: Decodable, Sendable {
            let desc: TextNode?
            let major: Major?
        }

        struct Stat: Decodable, Sendable {
            struct Counter: Decodable, Sendable {
                let count: Int?
                let status: Bool?
            }
            let like: Counter?
            let comment: Counter?
            let forward: Counter?
        }

        let module_author: Author?
        let module_dynamic: DynamicBody?
        let module_stat: Stat?
    }

    let id_str: String?
    let type: String?
    let basic: Basic?
    let modules: Modules?
    let orig: BoxedOrig?

    final class BoxedOrig: Decodable, @unchecked Sendable {
        let item: RawDynamicItem?
        init(from decoder: Decoder) throws {
            self.item = decoder.codingPath.count < 12 ? try? RawDynamicItem(from: decoder) : nil
        }
    }

    func toModel() -> BiliDynamicItem? {
        guard let id = id_str, !id.isEmpty, let author = modules?.module_author,
              type != "DYNAMIC_TYPE_NONE", modules?.module_dynamic?.major?.type != "MAJOR_TYPE_NONE" else { return nil }

        let body = modules?.module_dynamic
        let major = body?.major

        var textPieces: [String] = []
        if let descText = body?.desc?.text, !descText.isEmpty {
            textPieces.append(descText)
        }
        if let opusTitle = major?.opus?.title, !opusTitle.isEmpty {
            textPieces.append(opusTitle)
        }
        if let opusText = major?.opus?.summary?.text, !opusText.isEmpty, !textPieces.contains(opusText) {
            textPieces.append(opusText)
        }

        for line in [major?.article?.title, major?.article?.desc].compactMap({ $0 }) where !line.isEmpty && !textPieces.contains(line) {
            textPieces.append(line)
        }
        var images: [URL] = (major?.article?.covers ?? []).compactMap { BiliURLNormalizer.normalize($0) }
        if let drawItems = major?.draw?.items {
            images.append(contentsOf: drawItems.compactMap { BiliURLNormalizer.normalize($0.src) })
        }
        if let opusPics = major?.opus?.pics {
            images.append(contentsOf: opusPics.compactMap { BiliURLNormalizer.normalize($0.url) })
        }

        let videoAttachment: BiliDynamicItem.ArchiveAttachment? = major?.archive.flatMap { arch in
            guard let bvid = arch.bvid, !bvid.isEmpty else { return nil }
            return BiliDynamicItem.ArchiveAttachment(
                aid: arch.aid?.value ?? 0,
                bvid: bvid,
                title: arch.title ?? "",
                coverURL: BiliURLNormalizer.normalize(arch.cover),
                durationText: arch.duration_text ?? "",
                playText: arch.stat?.play ?? "0",
                danmakuText: arch.stat?.danmaku ?? "0",
                badge: arch.badge?.text
            )
        }

        let liveAttachment = Self.parseLiveRcmd(major?.live_rcmd?.content)

        let repost: BiliDynamicItem.Repost?
        if let original = orig?.item?.toModel() {
            repost = .post(original)
        } else if type == "DYNAMIC_TYPE_FORWARD" || orig != nil {
            repost = .unavailable(orig?.item?.modules?.module_dynamic?.major?.none?.tips ?? "原动态已删除、不可见或暂时无法加载")
        } else { repost = nil }

        return BiliDynamicItem(
            id: id,
            type: type ?? "DYNAMIC_TYPE_WORD",
            authorMid: author.mid ?? 0,
            authorName: author.name ?? "UP主",
            authorAvatarURL: BiliURLNormalizer.normalize(author.face),
            pubTimeText: author.pub_time ?? "",
            publicationTime: author.pub_ts?.value,
            pubActionText: author.pub_action ?? "",
            text: textPieces.joined(separator: "\n"),
            imageURLs: images,
            video: videoAttachment,
            live: liveAttachment,
            repost: repost,
            commentIDStr: basic?.comment_id_str,
            commentType: basic?.comment_type,
            likeCount: modules?.module_stat?.like?.count ?? 0,
            isLiked: modules?.module_stat?.like?.status ?? false,
            commentCount: modules?.module_stat?.comment?.count ?? 0,
            forwardCount: modules?.module_stat?.forward?.count ?? 0
        )
    }

    private static func parseLiveRcmd(_ jsonString: String?) -> BiliDynamicItem.LiveAttachment? {
        guard let jsonString, let data = jsonString.data(using: .utf8) else { return nil }
        struct LivePayload: Decodable {
            struct LivePlayInfo: Decodable {
                let room_id: Int64?
                let title: String?
                let cover: String?
                let area_name: String?
                let live_status: Int?
            }
            let live_play_info: LivePlayInfo?
        }
        guard let decoded = try? JSONDecoder().decode(LivePayload.self, from: data),
              let info = decoded.live_play_info,
              let roomID = info.room_id else {
            return nil
        }
        return BiliDynamicItem.LiveAttachment(
            roomID: roomID,
            title: info.title ?? "正在直播",
            coverURL: BiliURLNormalizer.normalize(info.cover),
            areaName: info.area_name,
            isLive: (info.live_status ?? 0) == 1
        )
    }
}

public struct ScreeningNotice: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let text: String
    public let poster: URL?
    public let publication: String
    public let publishedAt: Date?
    public let link: URL
    public let isReport: Bool

    init?(_ item: BiliDynamicItem) {
        guard item.authorMid == 321173469, item.id.allSatisfy(\.isNumber), item.repost == nil,
              let url = URL(string: "https://www.bilibili.com/opus/\(item.id)") else { return nil }
        let body = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ["点映","观影礼","观影会","观影团","提前免费看","观影活动","超前观影"].contains(where: { body.contains($0) }) else { return nil }
        id = item.id
        link = url
        text = body
        if let left = body.firstIndex(of: "《"), let right = body[left...].firstIndex(of: "》") {
            title = String(body[left...right])
        } else { title = String((body.split(separator: "\n").first ?? "").prefix(40)) }
        poster = item.imageURLs.first ?? item.video?.coverURL
        publication = item.pubTimeText
        publishedAt = item.publicationTime.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        isReport = ["圆满结束","活动回顾","圆满落幕","现场回顾","报名已截止","报名结束"].contains { body.contains($0) }
    }
}
