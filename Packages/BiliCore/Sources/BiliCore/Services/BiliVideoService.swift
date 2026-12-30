import Foundation

public struct BiliVideoService: Sendable {
    private let client: BiliAPIClient

    public init(client: BiliAPIClient = .shared) {
        self.client = client
    }

    /// Fetches comprehensive video details: view info, UP card, tags, and related videos.
    public func fetchVideoDetail(bvid: String) async throws -> BiliVideoDetail {
        struct DetailPayload: Decodable, Sendable {
            let View: VideoViewInfo
            let Card: VideoOwnerCard?
            let Tags: [VideoTag]?
            let Related: [RawArchiveVideo]?
        }

        let payload: DetailPayload = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/wbi/view/detail",
            params: ["bvid": bvid],
            useWBI: true,
            referer: "https://www.bilibili.com/video/\(bvid)/"
        )

        return BiliVideoDetail(
            view: payload.View,
            card: payload.Card,
            tags: payload.Tags ?? [],
            related: (payload.Related ?? []).map { $0.toVideoCard() }
        )
    }

    /// Fetches playback streams (`/x/player/wbi/playurl`).
    /// Set `preferDASH` to `true` for high-resolution DASH streams (`fnval=4048`), or `false` for direct MP4 (`fnval=1`).
    public func fetchPlayURL(
        bvid: String,
        cid: Int64,
        quality: Int = VideoQuality.q1080p.rawValue,
        preferDASH: Bool = false
    ) async throws -> PlayURLResult {
        var params: [String: String] = [
            "bvid": bvid,
            "cid": String(cid),
            "qn": String(quality),
            "fourk": "1",
            "fnver": "0"
        ]
        if preferDASH {
            params["fnval"] = "4048"
        } else {
            params["fnval"] = "1"
            params["platform"] = "html5"
            params["high_quality"] = "1"
        }

        return try await client.requestData(
            urlString: "https://api.bilibili.com/x/player/wbi/playurl",
            params: params,
            useWBI: true,
            referer: "https://www.bilibili.com/video/\(bvid)/"
        )
    }

    /// Fetches player v2 metadata: subtitles, last played position, chapters (`view_points`).
    public func fetchPlayerV2Info(bvid: String, cid: Int64) async throws -> PlayerV2Info {
        try await client.requestData(
            urlString: "https://api.bilibili.com/x/player/wbi/v2",
            params: ["bvid": bvid, "cid": String(cid)],
            useWBI: true,
            referer: "https://www.bilibili.com/video/\(bvid)/"
        )
    }

    /// Downloads and decodes a Bilibili Web JSON subtitle track.
    public func fetchSubtitles(url: URL) async throws -> [SubtitleCue] {
        struct SubtitleFile: Decodable, Sendable {
            let body: [SubtitleCue]?
        }
        let file: SubtitleFile = try await client.requestRawJSON(urlString: url.absoluteString)
        return file.body ?? []
    }

    /// Fetches Bilibili Web AI Video Conclusion / Summary (`/x/web-interface/view/conclusion/get`).
    public func fetchAISummary(bvid: String, cid: Int64, upMid: Int64) async throws -> AISummaryResult {
        struct ConclusionResponse: Decodable, Sendable {
            struct ModelResult: Decodable, Sendable {
                struct Outline: Decodable, Sendable {
                    struct Part: Decodable, Sendable {
                        let timestamp: Int?
                        let content: String?
                    }
                    let title: String?
                    let timestamp: Int?
                    let part_outline: [Part]?
                }
                let result_type: Int?
                let summary: String?
                let outline: [Outline]?
            }
            let code: Int?
            let model_result: ModelResult?
        }

        let resp: ConclusionResponse = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/view/conclusion/get",
            params: [
                "bvid": bvid,
                "cid": String(cid),
                "up_mid": String(upMid)
            ],
            useWBI: true,
            referer: "https://www.bilibili.com/video/\(bvid)/"
        )

        let summaryText = resp.model_result?.summary ?? ""
        let sections = (resp.model_result?.outline ?? []).enumerated().map { idx, sec in
            AISummaryResult.OutlineSection(
                id: "sec-\(idx)",
                title: sec.title ?? "章节 \(idx + 1)",
                timestamp: sec.timestamp ?? 0,
                parts: (sec.part_outline ?? []).enumerated().map { pIdx, p in
                    AISummaryResult.OutlinePart(
                        id: "part-\(idx)-\(pIdx)",
                        timestamp: p.timestamp ?? 0,
                        content: p.content ?? ""
                    )
                }
            )
        }

        let available = !summaryText.isEmpty || !sections.isEmpty
        return AISummaryResult(summary: summaryText, outline: sections, isAvailable: available)
    }

    /// Queries the current user's like, coin, and favorite status for a video in parallel.
    public func fetchTripleStatus(bvid: String, aid: Int64, isFollowingOwner: Bool, fallback: VideoTripleStatus = .init()) async -> VideoTripleStatus {
        async let likedVal: Int? = try? client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/archive/has/like",
            params: ["bvid": bvid]
        )
        struct CoinPayload: Decodable, Sendable { let multiply: Int }
        async let coinVal: CoinPayload? = try? client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/archive/coins",
            params: ["bvid": bvid]
        )
        struct FavPayload: Decodable, Sendable { let favoured: Bool }
        async let favVal: FavPayload? = try? client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/archive/favoured",
            params: ["aid": String(aid)]
        )

        let (liked, coins, fav) = await (likedVal, coinVal, favVal)
        return VideoTripleStatus(
            isLiked: liked.map { $0 == 1 } ?? fallback.isLiked,
            coinCount: coins?.multiply ?? fallback.coinCount,
            isFavoured: fav?.favoured ?? fallback.isFavoured,
            isFollowingOwner: isFollowingOwner
        )
    }

    // MARK: - User Interactions (CSRF-Protected)

    public func isLiked(bvid: String) async throws -> Bool {
        let result: Int = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/archive/has/like",
            params: ["bvid": bvid])
        return result == 1
    }

    public func toggleLike(bvid: String, like: Bool) async throws {
        let _: BiliEmptyData = try await client.postForm(
            urlString: "https://api.bilibili.com/x/web-interface/archive/like",
            form: [
                "bvid": bvid,
                "like": like ? "1" : "2"
            ],
            referer: "https://www.bilibili.com/video/\(bvid)/"
        )
    }

    public func giveCoins(bvid: String, count: Int = 1, alsoLike: Bool = true) async throws {
        let clamped = min(max(count, 1), 2)
        let _: BiliEmptyData = try await client.postForm(
            urlString: "https://api.bilibili.com/x/web-interface/coin/add",
            form: [
                "bvid": bvid,
                "multiply": String(clamped),
                "select_like": alsoLike ? "1" : "0"
            ],
            referer: "https://www.bilibili.com/video/\(bvid)/"
        )
    }

    /// One-click Triple (一键三连: 点赞 + 投币 + 收藏至默认收藏夹).
    public func tripleAction(bvid: String) async throws -> (like: Bool, coin: Bool, fav: Bool) {
        struct TripleResp: Decodable, Sendable {
            let like: Bool?
            let coin: Bool?
            let fav: Bool?
        }
        let res: TripleResp = try await client.postForm(
            urlString: "https://api.bilibili.com/x/web-interface/archive/like/triple",
            form: ["bvid": bvid],
            referer: "https://www.bilibili.com/video/\(bvid)/"
        )
        return (res.like ?? false, res.coin ?? false, res.fav ?? false)
    }

    public func dealFavorite(aid: Int64, addMediaIDs: [Int64] = [], removeMediaIDs: [Int64] = []) async throws {
        let _: BiliEmptyData = try await client.postForm(
            urlString: "https://api.bilibili.com/x/v3/fav/resource/deal",
            form: [
                "rid": String(aid),
                "type": "2",
                "add_media_ids": addMediaIDs.map(String.init).joined(separator: ","),
                "del_media_ids": removeMediaIDs.map(String.init).joined(separator: ",")
            ]
        )
    }

    public func setFollow(mid: Int64, follow: Bool) async throws {
        let _: BiliEmptyData = try await client.postForm(
            urlString: "https://api.bilibili.com/x/relation/modify",
            form: [
                "fid": String(mid),
                "act": follow ? "1" : "2",
                "re_src": "11"
            ]
        )
    }

    public func addToWatchLater(bvid: String) async throws {
        let _: BiliEmptyData = try await client.postForm(
            urlString: "https://api.bilibili.com/x/v2/history/toview/add",
            form: ["bvid": bvid]
        )
    }

    public func removeFromWatchLater(aid: Int64) async throws {
        let _: BiliEmptyData = try await client.postForm(
            urlString: "https://api.bilibili.com/x/v2/history/toview/del",
            form: ["aid": String(aid)]
        )
    }

    /// Reports watch progress to Bilibili Web history (`heartbeat`).
    public func reportHeartbeat(aid: Int64, cid: Int64, playedSeconds: Int) async {
        let _: BiliEmptyData? = try? await client.postForm(
            urlString: "https://api.bilibili.com/x/click-interface/web/heartbeat",
            form: [
                "aid": String(aid),
                "cid": String(cid),
                "played_time": String(max(0, playedSeconds)),
                "realtime": String(max(0, playedSeconds)),
                "play_type": "0",
                "type": "3"
            ],
            requiresAuth: true,
            injectCSRF: true
        )
    }
}
