import AppKit
import BiliCore
import SwiftUI

/// Read-only, explicit opt-in check in the app's own sandbox. No account
/// values, cookies, screenshots or media URLs enter the test log.
@main @MainActor struct AccountSmoke {
    static var firstResponse: [FavResourceItem] = []
    static var seen = Set<String>()
    static var failed = false
    static func expect(_ value: Bool, _ check: String) {
        print(value ? "PASS" : "FAIL", check)
        if !value { failed = true }
    }
    static func wait(_ keys: Set<String>) async {
        for _ in 0..<130 {
            if keys.isSubset(of: seen) { break }
            try? await Task.sleep(for: .milliseconds(60))
        }
        for key in keys.sorted() { expect(seen.contains(key), key) }
    }
    static func main() async {
        _ = NSApplication.shared
        let ephemeral = BiliCookieStore(persistent: false)
        for (key,value) in await BiliCookieStore.shared.allCookies() {
            await ephemeral.setCookie(name:key, value:value)
        }
        let store = AppStore(apiClient: BiliAPIClient(cookieStore: ephemeral))
        await store.refreshAccountState()
        guard let user = store.currentUser, user.isLogin, let mid = user.mid else {
            print("SKIP login required")
            return
        }
        expect(store.profile?.mid == mid && user.avatarURL != nil && user.uname?.isEmpty == false, "real account identity")
        expect(user.level_info?.current_level != nil && store.navStat != nil, "level and counts")
        store.openLibrary()
        let window = NSWindow(contentRect: NSRect(x:0,y:0,width:1040,height:720), styleMask: [.titled,.resizable], backing:.buffered, defer:false)
        window.isRestorable = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        let host = NSHostingView(rootView:RootTabView().environment(store).tint(BiliTheme.pink))
        window.contentView = host
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        await wait(["library","sidebar","badge"])
        expect(store.pageActions.scope == "", "account overview excludes floating search")
        store.openLibrary(.space(mid:mid,name:user.uname))
        await wait(["space","posts","banner rendered","avatar rendered"])
        expect(store.pageActions.scope == "投稿", "profile searches submissions")
        let loader = BiliDecodedImageStore.shared
        if let banner = store.profile?.topPhotoURL {
            let thumb = await loader.prefetchAsync(url: banner, preset: .banner)
            expect(banner.scheme == "https" && (thumb?.width ?? 0) >= 600, "space cover decoded")
        } else { print("SKIP no banner") }
        let avatar = await loader.prefetchAsync(url: user.avatarURL, preset: .avatar)
        expect(avatar != nil, "account avatar decoded")
        if NSImage(named: "BiliLevel0") != nil {
            expect((0...7).allSatisfy { NSImage(named: "BiliLevel\($0)")?.isValid == true }, "all eight level vectors")
        } else {
            expect((0...7).allSatisfy { NSHostingView(rootView: LevelBadge(level: $0)).fittingSize.width > 0 }, "portable level labels")
        }
        store.openLibrary()
        try? await Task.sleep(for: .milliseconds(520))
        store.openLibrary(.following)
        await wait(["following"])
        store.openLibrary()
        try? await Task.sleep(for: .milliseconds(520))
        store.openLibrary(.messages)
        await wait(["messages"])
        expect(store.unreadMessages != nil, "unread counts")
        store.openMessages(.at)
        await wait(["notifications at"])
        expect(store.pageActions.scope == store.messageSection.rawValue, "scope follows at mentions")
        store.openMessages(.like)
        await wait(["notifications like"])
        store.selectedTab = .home
        try? await Task.sleep(for: .milliseconds(460))
        store.openMessages()
        await wait(["private inbox", "private profiles"])
        expect(store.pageActions.scope == "私信", "inbox searches conversations")
        expect(store.messageSection == .inbox && store.selectedTab == .messages && store.messagePath.isEmpty, "inbox direct from home")
        store.messageSection = .reply
        try? await Task.sleep(for: .milliseconds(380))
        seen.remove("private inbox")
        store.openMessages()
        await wait(["private inbox"])
        store.selectedTab = .series
        await wait(["followed series"])
        expect(store.pageActions.scope == "我的追番", "account series scope")
        do {
            let list = try await store.spaceService.fetchFollowedSeries(mid: mid, page: 1)
            if let first = list.items.first {
                let detail = try await store.pgcService.fetchSeasonDetail(seasonID: first.season_id)
                let dated = detail.episodes.filter { ($0.publishedAt ?? .distantFuture) <= .now }
                expect(!first.title.isEmpty && !detail.title.isEmpty && detail.seasonID == first.id, "followed season matches account")
                if dated.isEmpty && first.new_ep?.publishedAt == nil { print("SKIP season timestamp absent") }
                else { expect(true, "real followed episode timestamp") }
            } else { print("SKIP empty follow list") }
        } catch { print("FAIL checking season update"); failed = true }
        store.openLibrary(.favorites)
        do {
            let folders = try await store.spaceService.fetchFavoriteLibrary(mid:mid)
            let chosen = folders.filter { $0.mediaCount > 0 }
            if !chosen.isEmpty {
                await wait(["folder artwork"])
                expect(store.pageActions.scope == "收藏夹", "folder list search scope")
                // Read-only search. Never write an actual folder name or result to the test log.
                if let first = chosen.first {
                    do {
                        let page = try await store.spaceService.fetchFavFolderPage(
                            mediaID: first.id, keyword: "直到", allFolders: true)
                        expect(page.items.allSatisfy { $0.id > 0 && !$0.title.isEmpty }, "cross-folder query response decoded")
                        print(page.items.isEmpty ? "CHECK cross-folder no match" : "PASS real saved matches received")
                    } catch BiliError.riskControlBlocked { print("SKIP library search HTTP 412") }
                    catch { expect(false, "cross-folder query") }
                }
                var decoded = 0
                for folder in chosen.prefix(12) {
                    if await loader.prefetchAsync(url: folder.coverURL) != nil { decoded += 1 }
                }
                print("CHECK usable covers", decoded, "of", min(12, chosen.count))
                expect(decoded == min(12,chosen.count),"decoded nonempty folder covers")
                if let selected = chosen.first {
                    store.libraryPath.append(BiliRoute.favoriteFolder(selected))
                    for _ in 0..<130 {
                        if seen.contains("folder video") || seen.contains("library restriction") { break }
                        try? await Task.sleep(for: .milliseconds(60))
                    }
                    if seen.contains("library restriction") {
                        print("SKIP favorite detail restricted by Bilibili (412)")
                    } else { expect(seen.contains("folder video"), "folder video") }
                    expect(store.pageActions.scope == "收藏夹中的视频" && store.pageActions.term.isEmpty, "nested folder scope and reset")
                    store.pageActions.term = "fixture"
                    store.libraryPath.removeLast()
                    try? await Task.sleep(for: .milliseconds(630))
                    expect(store.pageActions.scope == "收藏夹" && store.pageActions.term.isEmpty, "folder return scope")
                    if !seen.contains("library restriction") {
                        let sample = firstResponse.first { !$0.bvid.isEmpty && $0.coverURL != nil }
                        let cover = await loader.prefetchAsync(url:sample?.coverURL)
                        expect(cover != nil,"decoded saved video")
                    }
                }
            } else { print("SKIP no nonempty folder") }
            let history = try await store.spaceService.fetchHistory()
            let later = try await store.spaceService.fetchWatchLater()
            if let url = history.items.first?.coverURL {
                let image = await loader.prefetchAsync(url:url)
                expect(image != nil, "history artwork")
            }
            if let url = later.first?.coverURL {
                let image = await loader.prefetchAsync(url:url)
                expect(image != nil, "watch later artwork")
            }
            print("PASS folders, history and watch later")
        } catch {
            switch error as? BiliError {
            case .apiError(let code, _): print("CHECK library API code", code)
            case .httpStatus(let code, _): print("CHECK library HTTP code", code)
            case .network: print("CHECK library networking")
            case .riskControlBlocked: print("CHECK library unavailable")
            case .decoding: print("CHECK library decoding")
            default: print("CHECK library other")
            }
            expect(false, "library reads")
        }
        do {
            var offset: String?
            var example: BiliDynamicItem?
            var count = 0
            for _ in 0..<4 {
                let result = try await store.dynamicService.fetchSpaceDynamics(hostMid: mid, offset: offset)
                let reposts = result.items.filter { $0.original != nil }
                count += reposts.count
                example = reposts.first { post in
                    guard let orig = post.original else { return false }
                    return orig.authorMid > 0 && (!orig.imageURLs.isEmpty || orig.video != nil || !orig.text.isEmpty)
                }
                if example != nil || !result.hasMore || result.nextOffset == offset { break }
                offset = result.nextOffset
            }
            print("CHECK space repost count",count)
            if example == nil {
                let feed = try await store.dynamicService.fetchFeed()
                example = feed.items.first { $0.original != nil }
                if example != nil { print("CHECK using real feed repost") }
            }
            if let example, let orig = example.original {
                expect(orig.authorMid > 0 && !orig.authorName.isEmpty && orig.id != example.id, "distinct original metadata")
                if let url = orig.video?.coverURL ?? orig.imageURLs.first {
                    let image = await loader.prefetchAsync(url: url)
                    expect(image != nil, "original artwork decoded")
                }
                let rendered = NSHostingView(rootView: NavigationStack { ScrollView {
                    DynamicPostBody(item: example, showAuthor: true).padding()
                }}.environment(store))
                window.contentView = rendered
                rendered.layoutSubtreeIfNeeded()
                await wait(["repost rendered"])
            } else { print("SKIP no real repost in sample") }
        } catch {
            print("FAIL real dynamics", String(describing:type(of:error)))
            failed = true
        }
        for dark in [true, false] {
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for width in [650,1010] {
                let card = NSHostingView(rootView: NavigationStack { LibraryMeView() }.environment(store))
                window.contentView = card
                window.setContentSize(NSSize(width:width,height:690))
                card.layoutSubtreeIfNeeded()
                try? await Task.sleep(for:.milliseconds(260))
                expect(card.bounds.width == CGFloat(width), "profile layout \(width) dark=\(dark)")
            }
        }
        do {
            let events = try await store.dynamicService.screenings()
            print("CHECK verified screening announcements", events.count)
            if let event = events.first(where: { $0.poster != nil }) {
                expect(event.link.host == "www.bilibili.com" && !event.title.isEmpty && event.publishedAt != nil, "screening original and timestamp")
                let poster = await loader.prefetchAsync(url: event.poster, preset: .original)
                expect(poster != nil, "real event poster decoded")
                let suite = "ScreeningTest." + UUID().uuidString
                if let defaults = UserDefaults(suiteName: suite) {
                    defer { defaults.removePersistentDomain(forName: suite) }
                    let notices = ScreeningStore(defaults: defaults)
                    notices.accept(events, alerts: true)
                    expect(notices.presented == nil && notices.unread == 0,"historical screenings are silent")
                    let restored = ScreeningStore(defaults: defaults)
                    restored.accept(events, alerts: true)
                    expect(restored.unread == 0 && restored.presented == nil,"no duplicate reminders")
                }
            } else { print("SKIP no screening poster") }
        } catch { print("FAIL screening feed"); failed = true }
        let fixtureCookies = BiliCookieStore(persistent: false)
        for key in ["buvid3","b_nut","SESSDATA","bili_jct"] {
            await fixtureCookies.setCookie(name:key,value:"fixture")
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LaterFixture.self]
        let local = AppStore(apiClient: BiliAPIClient(cookieStore: fixtureCookies, configuration: config))
        local.currentUser = user
        local.applyLater([])
        let card = BiliVideoCard(aid: 456, bvid: "BVTest", title: "本地测试", coverURL: nil, duration: 0, ownerMid: 0, ownerName: "")
        await local.toggleLater(card)
        expect(local.laterIDs.contains("BVTest") && local.laterVideos == [card], "mock watch later add plus list")
        await local.toggleLater(card)
        expect(local.laterIDs.isEmpty && local.laterVideos.isEmpty, "mock watch later remove plus list")
        await local.toggleLater(card)
        await local.toggleLater(BiliVideoCard(aid: 457, bvid: "BVTest", title: "", coverURL: nil, duration: 0, ownerMid: 0, ownerName: ""))
        expect(local.laterIDs.contains("BVTest") && local.savingLater.isEmpty, "rejected removal retains state")
        let tracks = try! JSONDecoder().decode([PlayerV2Info.SubtitleContainer.Track].self, from: Data(#"[{"id":1,"lan":"zh","lan_doc":"中文","subtitle_url":"https://example.invalid/captions"},{"id":2,"lan":"en","lan_doc":"英文","subtitle_url":"https://example.invalid/none"}]"#.utf8))
        let transport = BiliPlayerController()
        await transport.configureSubtitles(tracks, autoplay: false, appStore: local)
        expect(transport.activeSubtitleTrackID == nil && transport.availableSubtitleTracks.count == 2, "mock default subtitles off")
        await transport.selectSubtitleTrack(tracks[0], appStore: local)
        expect(transport.activeSubtitleText(at: 0.5) == "测试", "mock manual caption selection")
        await transport.configureSubtitles([], autoplay: true, appStore: local)
        expect(transport.activeSubtitleTrackID == nil && transport.subtitles.isEmpty, "mock missing captions")
        await transport.configureSubtitles(tracks, autoplay: true, appStore: local)
        expect(transport.activeSubtitleTrackID == 1 && transport.subtitles.count == 1, "mock default subtitles on")
        await transport.selectSubtitleTrack(tracks[1], appStore: local)
        expect(transport.activeSubtitleTrackID == nil && transport.subtitles.isEmpty, "mock failed caption load")
        window.orderOut(nil)
        exit(failed ? 1 : 0)
    }
}

/// No network traffic from mock mutations.
private final class LaterFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private var form: String {
        if let data = request.httpBody { return String(decoding: data, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 2048)
        let count = stream.read(&buffer, maxLength: buffer.count)
        return String(decoding: buffer.prefix(max(0,count)), as: UTF8.self)
    }

    override func startLoading() {
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else { return }
        let body = form
        let payload: String
        if url.host == "example.invalid" && url.path == "/captions" {
            payload = #"{"body":[{"from":0,"to":1,"content":"测试"}]}"#
        } else if url.path.hasSuffix("/toview/add") && body.contains("bvid=BVTest") ||
            url.path.hasSuffix("/toview/del") && body.contains("aid=456") {
            payload = #"{"code":0,"data":null}"#
        } else {
            payload = #"{"code":-403,"message":"rejected"}"#
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

