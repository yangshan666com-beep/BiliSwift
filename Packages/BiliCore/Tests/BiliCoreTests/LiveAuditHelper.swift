import AVFoundation
import BiliCore
import Foundation

@MainActor
struct LiveAudit {
    static func run() async -> Int {
        let client = BiliAPIClient(cookieStore: BiliCookieStore(persistent: false))
        let auth = BiliAuthService(client: client)
        let feed = BiliFeedService(client: client)
        let video = BiliVideoService(client: client)
        let dm = BiliDanmakuService(client: client)
        let comment = BiliCommentService(client: client)
        let search = BiliSearchService(client: client)
        let live = BiliLiveService(client: client)
        let pgc = BiliPGCService(client: client)
        let space = BiliSpaceService(client: client)
        let factory = BiliMediaAssetFactory()

        var failures: [String] = []
        func record(_ name: String, _ ok: Bool, _ detail: String) {
            print("\(ok ? "PASS" : "FAIL") | \(name) | \(detail)")
            if !ok { failures.append("\(name): \(detail)") }
        }

        // 1. Auth: nav + QR
        do {
            let nav = try await auth.fetchNavUserInfo()
            record("auth.nav", nav.wbi_img != nil, "isLogin=\(nav.isLogin), hasWBI=\(nav.wbi_img != nil)")
        } catch { record("auth.nav", false, error.localizedDescription) }

        do {
            let qr = try await auth.generateQRCode()
            record("auth.qr", !qr.url.isEmpty && !qr.qrcode_key.isEmpty, "QR response")
        } catch { record("auth.qr", false, error.localizedDescription) }

        // 2. Feeds
        var sampleVideos: [BiliVideoCard] = []
        do {
            let rcmd = try await feed.fetchHomeRecommendations(freshIndex: 1, pageSize: 16)
            sampleVideos.append(contentsOf: rcmd)
            record("feed.homeRcmd", !rcmd.isEmpty, "count=\(rcmd.count), first=\(rcmd.first?.bvid ?? "-")")
        } catch { record("feed.homeRcmd", false, error.localizedDescription) }

        do {
            let pop = try await feed.fetchPopular(page: 1)
            sampleVideos.append(contentsOf: pop)
            record("feed.popular", !pop.isEmpty, "count=\(pop.count)")
        } catch { record("feed.popular", false, error.localizedDescription) }

        do {
            let series = try await feed.fetchWeeklySeriesList()
            record("feed.weeklyList", !series.isEmpty, "count=\(series.count)")
            if let first = series.first {
                let wk = try await feed.fetchWeeklySeriesVideos(number: first.number)
                record("feed.weeklyOne", !wk.isEmpty, "issue=\(first.number), count=\(wk.count)")
            }
        } catch { record("feed.weekly", false, error.localizedDescription) }

        do {
            let precious = try await feed.fetchPreciousVideos()
            record("feed.precious", !precious.isEmpty, "count=\(precious.count)")
        } catch { record("feed.precious", false, error.localizedDescription) }

        do {
            let rank = try await feed.fetchRanking(rid: 0)
            record("feed.ranking.all", !rank.isEmpty, "count=\(rank.count)")
        } catch { record("feed.ranking.all", false, error.localizedDescription) }

        do {
            let part = try await feed.fetchPartitionVideos(rid: 1, page: 1)
            record("feed.partition.anime", !part.isEmpty, "count=\(part.count)")
        } catch { record("feed.partition.anime", false, error.localizedDescription) }

        // 3. Video Details across 5 different videos + PlayURL + AVAsset + Danmaku + Comments + PlayerV2 + AI Summary
        let testVideos = Array(sampleVideos.prefix(5))
        var firstDetail: BiliVideoDetail?
        for (idx, v) in testVideos.enumerated() {
            do {
                let d = try await video.fetchVideoDetail(bvid: v.bvid)
                if firstDetail == nil { firstDetail = d }
                record("video.detail[\(idx)]", !d.view.title.isEmpty, "\(v.bvid) pages=\(d.view.pages?.count ?? 0) related=\(d.related.count)")
            } catch {
                record("video.detail[\(idx)] (\(v.bvid))", false, error.localizedDescription)
            }
        }

        if let d = firstDetail {
            let bvid = d.view.bvid
            let cid = d.view.cid
            let aid = d.view.aid
            let upMid = d.view.owner.mid

            // Image loading
            if let cover = d.view.coverURL {
                do {
                    let bytes = try await BiliImageCache.shared.imageData(for: cover)
                    record("image.cover", bytes.count > 1000, "bytes=\(bytes.count)")
                } catch { record("image.cover", false, error.localizedDescription) }
            }

            // PlayURL MP4 + actual AVAsset playability check!
            do {
                let mp4 = try await video.fetchPlayURL(bvid: bvid, cid: cid, quality: 80, preferDASH: false)
                let headers = await client.mediaHTTPHeaders(referer: "https://www.bilibili.com/video/\(bvid)/")
                let built = try await factory.makePlayerItem(from: mp4, preferredQuality: 80, preferDASH: false, headers: headers)
                let isPlayable = try await built.item.asset.load(.isPlayable)
                let dur = try await built.item.asset.load(.duration).seconds
                let tracks = try await built.item.asset.load(.tracks)
                record("video.playMP4.AVAsset", isPlayable && dur > 0 && !tracks.isEmpty, "playable=\(isPlayable) dur=\(Int(dur.isFinite ? dur : 0))s tracks=\(tracks.count) qn=\(built.resolvedQuality)")
            } catch { record("video.playMP4.AVAsset", false, error.localizedDescription) }

            // PlayURL DASH + actual AVAsset playability check!
            do {
                let dash = try await video.fetchPlayURL(bvid: bvid, cid: cid, quality: 80, preferDASH: true)
                let headers = await client.mediaHTTPHeaders(referer: "https://www.bilibili.com/video/\(bvid)/")
                let built = try await factory.makePlayerItem(from: dash, preferredQuality: 80, preferDASH: true, headers: headers)
                let loaderKeepAlive = built.loader
                let isPlayable = try await built.item.asset.load(.isPlayable)
                let dur = try await built.item.asset.load(.duration).seconds
                let tracks = try await built.item.asset.load(.tracks)
                withExtendedLifetime(loaderKeepAlive) {}
                record("video.playDASH.AVAsset", loaderKeepAlive != nil && isPlayable && dur.isFinite && dur > 0, "playable=\(isPlayable) dur=\(Int(dur.isFinite ? dur : 0))s tracks=\(tracks.count) qn=\(built.resolvedQuality)")
            } catch { record("video.playDASH.AVAsset", false, error.localizedDescription) }

            // PlayerV2
            do {
                let v2 = try await video.fetchPlayerV2Info(bvid: bvid, cid: cid)
                record("video.playerV2", true, "subtitles=\(v2.subtitle?.subtitles?.count ?? 0) viewPoints=\(v2.view_points?.count ?? 0)")
            } catch { record("video.playerV2", false, error.localizedDescription) }

            // AI Summary (requires login on Bilibili Web)
            do {
                let ai = try await video.fetchAISummary(bvid: bvid, cid: cid, upMid: upMid)
                record("video.aiSummary", true, "available=\(ai.isAvailable) len=\(ai.summary.count)")
            } catch BiliError.apiError(code: -101, _) {
                record("video.aiSummary", true, "properly reported login-required (-101)")
            } catch { record("video.aiSummary", false, error.localizedDescription) }

            // Danmaku
            do {
                let dms = try await dm.fetchDanmaku(cid: cid)
                record("danmaku.fetch", !dms.isEmpty, "count=\(dms.count), first=\(dms.first?.content ?? "-")")
            } catch { record("danmaku.fetch", false, error.localizedDescription) }

            // Comments
            do {
                let page = try await comment.fetchComments(oid: aid, sortMode: .hot)
                record("comments.main", !page.replies.isEmpty, "total=\(page.totalCount), pageCount=\(page.replies.count)")
                if let r = page.replies.first(where: { $0.subReplyCount > 0 }) {
                    let subs = try await comment.fetchSubReplies(oid: aid, rootRPID: r.rpid)
                    record("comments.sub", !subs.isEmpty, "subCount=\(subs.count)")
                }
            } catch { record("comments.main", false, error.localizedDescription) }

            // User Space
            do {
                let info = try await space.fetchUserSpaceInfo(mid: upMid)
                let stat = try await space.fetchUserRelationStat(mid: upMid)
                let vids = try await space.fetchSpaceVideos(mid: upMid, page: 1)
                record("space.all", !info.name.isEmpty, "name=\(info.name) fans=\(stat.follower) videos=\(vids.count)")
            } catch { record("space.all", false, error.localizedDescription) }
        }

        // 4. Search (all 6 types + hot + suggest)
        do {
            let hot = try await search.fetchHotSearch()
            record("search.hot", !hot.isEmpty, "count=\(hot.count)")
        } catch { record("search.hot", false, error.localizedDescription) }

        do {
            let sug = try await search.fetchSuggestions(term: "swift")
            record("search.suggest", !sug.isEmpty, "count=\(sug.count)")
        } catch { record("search.suggest", false, error.localizedDescription) }

        do {
            let v = try await search.searchVideos(keyword: "SwiftUI")
            record("search.video", !v.isEmpty, "count=\(v.count)")
        } catch { record("search.video", false, error.localizedDescription) }

        do {
            let u = try await search.searchUsers(keyword: "影视飓风")
            record("search.user", !u.isEmpty, "count=\(u.count)")
        } catch { record("search.user", false, error.localizedDescription) }

        do {
            let b = try await search.searchBangumi(keyword: "名侦探柯南")
            record("search.bangumi", !b.isEmpty, "count=\(b.count)")
        } catch { record("search.bangumi", false, error.localizedDescription) }

        do {
            let b = try await search.searchBangumi(keyword: "明日方舟焰曙黎明")
            record("search.season", b.first?.title.contains("焰烬曙明") == true,
                   "count=\(b.count) first=\(b.first?.seasonID ?? 0)")
        } catch { record("search.season", false, error.localizedDescription) }

        do {
            let l = try await search.searchLiveRooms(keyword: "游戏")
            record("search.live", !l.isEmpty, "count=\(l.count)")
        } catch { record("search.live", false, error.localizedDescription) }

        do {
            let a = try await search.searchArticles(keyword: "Swift")
            record("search.article", !a.isEmpty, "count=\(a.count)")
        } catch { record("search.article", false, error.localizedDescription) }

        // 5. Bangumi / PGC
        do {
            let tl = try await pgc.fetchTimeline(types: 1)
            record("pgc.timeline", !tl.isEmpty, "days=\(tl.count)")
            let idx = try await pgc.fetchSeasonIndex(seasonType: 1)
            record("pgc.index", !idx.isEmpty, "count=\(idx.count)")
            if let first = idx.first {
                let det = try await pgc.fetchSeasonDetail(seasonID: first.seasonID)
                record("pgc.detail", !det.episodes.isEmpty, "\(det.title) eps=\(det.episodes.count)")
            }
        } catch { record("pgc.all", false, error.localizedDescription) }

        // 6. Live
        do {
            let rooms = try await live.fetchLiveRooms(parentAreaID: 0)
            record("live.list", !rooms.isEmpty, "count=\(rooms.count)")
            if let r = rooms.first {
                let info = try await live.fetchRoomPlayInfo(roomID: r.roomID)
                record("live.playInfo", info.hlsURL != nil, "room=\(r.roomID) live=\(info.isLive) url=\(info.hlsURL?.host() ?? "nil")")
                if let url = info.hlsURL {
                    let headers = await client.mediaHTTPHeaders(referer: "https://live.bilibili.com/\(r.roomID)")
                    let asset = factory.makeAsset(url: url, headers: headers)
                    let playable = try await asset.load(.isPlayable)
                    record("live.AVAsset", playable, "playable=\(playable)")
                }
            }
        } catch { record("live.all", false, error.localizedDescription) }

        print("\n=== AUDIT SUMMARY: \(failures.count) failures ===")
        for f in failures { print("  - \(f)") }
        return failures.count
    }
}
