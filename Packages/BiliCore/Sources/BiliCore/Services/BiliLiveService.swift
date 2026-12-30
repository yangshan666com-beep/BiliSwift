import Foundation

public struct BiliLiveService: Sendable {
    private let client: BiliAPIClient

    public init(client: BiliAPIClient = .shared) {
        self.client = client
    }

    /// Fetches live rooms (`0` = 热门直播 via `webMain/getList`, or filtered by parent area with automatic fallback).
    public func fetchLiveRooms(parentAreaID: Int = 0, page: Int = 1, pageSize: Int = 24) async throws -> [BiliLiveRoom] {
        struct LiveRoomRaw: Decodable, Sendable {
            struct WatchedShow: Decodable, Sendable {
                let text_small: String?
                let num: Int?
            }
            let roomid: Int64
            let uid: Int64?
            let title: String?
            let uname: String?
            let cover: String?
            let keyframe: String?
            let face: String?
            let area_name: String?
            let area_v2_name: String?
            let area_v2_parent_name: String?
            let area_v2_parent_id: Int?
            let online: Int?
            let watched_show: WatchedShow?

            func toModel() -> BiliLiveRoom {
                let count = watched_show?.num ?? online ?? 0
                return BiliLiveRoom(
                    roomID: roomid,
                    uid: uid ?? 0,
                    title: title ?? "",
                    uname: uname ?? "主播",
                    coverURL: BiliURLNormalizer.normalize(cover ?? keyframe),
                    avatarURL: BiliURLNormalizer.normalize(face),
                    areaName: area_name ?? area_v2_name ?? area_v2_parent_name ?? "直播",
                    onlineText: watched_show?.text_small ?? BiliFormatters.compactCount(count),
                    onlineCount: count,
                    isLive: true
                )
            }
        }

        if parentAreaID != 0 {
            struct AreaListResp: Decodable, Sendable {
                let list: [LiveRoomRaw]?
            }
            if let areaPayload: AreaListResp = try? await client.requestData(
                urlString: "https://api.live.bilibili.com/xlive/web-interface/v1/second/getListByArea",
                params: [
                    "platform": "web",
                    "parent_area_id": String(parentAreaID),
                    "area_id": "0",
                    "sort_type": "online",
                    "page": String(page),
                    "page_size": String(pageSize)
                ],
                useWBI: true,
                referer: "https://live.bilibili.com/"
            ), let list = areaPayload.list, !list.isEmpty {
                return list.map { $0.toModel() }
            }
        }

        // Primary reliable Web Live recommendation feed (`webMain/getMoreRecList` & `webMain/getList`)
        struct WebMainResp: Decodable, Sendable {
            let recommend_room_list: [LiveRoomRaw]?
        }
        let endpoint = page > 1
            ? "https://api.live.bilibili.com/xlive/web-interface/v1/webMain/getMoreRecList"
            : "https://api.live.bilibili.com/xlive/web-interface/v1/webMain/getList"

        let payload: WebMainResp = try await client.requestData(
            urlString: endpoint,
            params: ["platform": "web"],
            referer: "https://live.bilibili.com/"
        )

        var rawRooms = payload.recommend_room_list ?? []
        if parentAreaID != 0 {
            let filtered = rawRooms.filter { $0.area_v2_parent_id == parentAreaID }
            if !filtered.isEmpty {
                rawRooms = filtered
            }
        }
        return rawRooms.map { $0.toModel() }
    }

    /// Fetches a live room's HLS playback URL (`getRoomPlayInfo`, protocol `1` = HTTP-HLS).
    public func fetchRoomPlayInfo(roomID: Int64, qn: Int = 10000) async throws -> LivePlayInfo {
        struct PlayInfoResp: Decodable, Sendable {
            struct PlayURLInfo: Decodable, Sendable {
                struct PlayURL: Decodable, Sendable {
                    struct Stream: Decodable, Sendable {
                        struct Format: Decodable, Sendable {
                            struct Codec: Decodable, Sendable {
                                struct URLInfo: Decodable, Sendable {
                                    let host: String
                                    let extra: String
                                }
                                let base_url: String
                                let current_qn: Int?
                                let url_info: [URLInfo]?
                            }
                            let format_name: String
                            let codec: [Codec]?
                        }
                        let protocol_name: String
                        let format: [Format]?
                    }
                    struct QNDesc: Decodable, Sendable {
                        let qn: Int
                        let desc: String
                    }
                    let g_qn_desc: [QNDesc]?
                    let stream: [Stream]?
                }
                let playurl: PlayURL?
            }
            let room_id: Int64?
            let live_status: Int?
            let playurl_info: PlayURLInfo?
        }

        let payload: PlayInfoResp = try await client.requestData(
            urlString: "https://api.live.bilibili.com/xlive/web-room/v2/index/getRoomPlayInfo",
            params: [
                "room_id": String(roomID),
                "protocol": "0,1",
                "format": "0,1,2",
                "codec": "0,1",
                "qn": String(qn),
                "platform": "web",
                "ptype": "8",
                "dolby": "5"
            ],
            referer: "https://live.bilibili.com/\(roomID)"
        )

        let isLive = (payload.live_status ?? 0) == 1
        let playURL = payload.playurl_info?.playurl
        let streams = playURL?.stream ?? []

        // Prefer http_hls (native AVPlayer HLS) with fmp4 or ts
        let hlsStream = streams.first(where: { $0.protocol_name == "http_hls" }) ?? streams.first
        let preferredFormat = hlsStream?.format?.first(where: { $0.format_name == "fmp4" })
            ?? hlsStream?.format?.first(where: { $0.format_name == "ts" })
            ?? hlsStream?.format?.first

        var resolvedURL: URL?
        var resolvedQN = qn
        if let codec = preferredFormat?.codec?.first,
           let hostInfo = codec.url_info?.first {
            resolvedQN = codec.current_qn ?? qn
            resolvedURL = URL(string: hostInfo.host + codec.base_url + hostInfo.extra)
        }

        let qnLabel = playURL?.g_qn_desc?.first(where: { $0.qn == resolvedQN })?.desc ?? "原画"
        return LivePlayInfo(
            roomID: payload.room_id ?? roomID,
            isLive: isLive,
            hlsURL: resolvedURL,
            qualityDescription: qnLabel
        )
    }
}
