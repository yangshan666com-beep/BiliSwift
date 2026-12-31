import Foundation
import Testing
@testable import BiliCore

// Typed fixtures exercise private message decoding without a live conversation,
// a private message body in logs, or any write requests.
private final class LibraryProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, request.httpMethod == "GET",
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func parameter(_ key: String) -> String? { params.first { $0.name == key }?.value }
        let data: String
        switch url.lastPathComponent {
        case "list" where url.path.contains("/fav/resource") && parameter("keyword") == "直到":
            if parameter("type") == "1" {
                data = #"{"has_more":true,"medias":[{"id":55,"bvid":"BVExample","title":"<em>直到</em>明天"}]}"#
            } else if parameter("type") == "0" && parameter("media_id") == "200" {
                data = #"{"has_more":false,"medias":[{"id":22,"bvid":"BVLocal","title":"直到今天"}]}"#
            } else { data = #"{"medias":[]}"# }
        case "list" where parameter("up_mid") == "14":
            data = #"{"list":[]}"#
        case "list" where parameter("pn") == "1":
            data = #"{"has_more":true,"list":[{"id":200,"title":"第一","cover":"bfs/archive/demo.jpg","media_count":4}]}"#
        case "list":
            data = #"{"has_more":false,"list":[{"id":200},{"id":201,"title":"第二","media_count":0}]}"#
        case "list-all":
            data = #"{"list":[{"id":210,"fav_state":1,"media_count":3}]}"#
        case "at":
            data = #"{"cursor":{"id":41,"time":101,"is_end":false},"items":[{"id":41,"user":{"mid":45,"nickname":"测试用户"},"at_time":101,"item":{"source_content":"提及","uri":"https://www.bilibili.com/video/BV1234567890/"}}]}"#
        case "like":
            data = #"{"total":{"items":[{"id":13,"users":[{"mid":19,"nickname":"小明"}],"like_time":118,"item":{"title":"内容"}}],"cursor":{"is_end":true}}}"#
        case "get_sessions":
            data = #"{"session_list":[{"talker_id":21,"session_type":1,"unread_count":2,"last_msg":{"msg_type":1,"content":"{\"content\":\"测试\"}"}},{"talker_id":22,"session_type":2}]}"#
        case "cards":
            data = #"[{"mid":21,"name":"联系人","face":"//i0.hdslb.com/bfs/face/test.jpg"}]"#
        case "fetch_session_msgs":
            data = #"{"messages":[{"msg_seq":3,"sender_uid":21,"msg_type":2,"content":"{\"url\":\"https://example.org/test.jpg\"}"},{"msg_seq":1,"sender_uid":21,"msg_type":1,"content":"{\"content\":\"文本\"}"},{"msg_seq":2,"sender_uid":14,"msg_type":2,"content":"{\"url\":\"//i0.hdslb.com/bfs/preview.jpg\"}"}]}"#
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{\"code\":0,\"data\":\(data)}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct LibraryServiceTests {
    private func service() async -> BiliSpaceService {
        let store = BiliCookieStore(persistent: false)
        for key in ["buvid3","b_nut"] { await store.setCookie(name: key, value: "fixture") }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LibraryProtocol.self]
        return BiliSpaceService(client: BiliAPIClient(cookieStore: store, configuration: configuration))
    }

    @Test func folderPagingAndArtwork() async throws {
        let api = await service()
        let folders = try await api.fetchFavoriteLibrary(mid: 11)
        #expect(folders.map(\.id) == [200,201])
        #expect(folders[0].coverURL?.absoluteString == "https://i0.hdslb.com/bfs/archive/demo.jpg")
        #expect(folders[1].mediaCount == 0)
        let compact = try await api.fetchFavoriteLibrary(mid: 14)
        #expect(compact.first?.id == 210)
        let picker = try await api.fetchCreatedFavFolders(mid: 14, resourceAID: 47)
        #expect(picker.first?.containsResource == true)
    }

    @Test func liveFavoriteScopes() async throws {
        let api = await service()
        let global = try await api.fetchFavFolderPage(mediaID: 200, keyword: " 直到 ", allFolders: true)
        #expect(global.items.map(\.title) == ["直到明天"])
        #expect(global.hasMore)
        let local = try await api.fetchFavFolderPage(mediaID: 200, keyword: "直到")
        #expect(local.items.map(\.id) == [22])
        #expect(!local.hasMore)
    }

    @Test func similarSeasonRankAndDedupe() {
        func season(_ id: Int64, _ name: String) -> SearchBangumiItem {
            SearchBangumiItem(seasonID: id, mediaID: 0, title: name, coverURL: nil,
                              areas: "", styles: "", indexShow: "", score: nil, desc: "")
        }
        let other = season(1, "明日方舟：黎明前奏")
        let match = season(2, "明日方舟：焰烬曙明")
        let dub = season(3, "明日方舟：焰烬曙明 中配版")
        let term = "明日方舟焰曙黎明"
        #expect(BiliSearchService.seriesPrefix(term, results: [other]) == "明日方舟")
        #expect(BiliSearchService.seriesPrefix("明日方舟 焰烬曙明", results: [match]) == nil)
        #expect(BiliSearchService.seriesPrefix("短词", results: []) == nil)
        let ranked = BiliSearchService.rankSeasons(term, direct: [other],
            related: [other, season(9, "无关结果"), match, dub, match])
        #expect(ranked.map(\.seasonID) == [2, 3, 1])
    }

    @Test func inboxAndThread() async throws {
        let api = await service()
        let list = try await api.fetchConversations()
        #expect(list.items.count == 1)
        let first = try #require(list.items.first)
        #expect(first.id == 21 && first.name == "联系人" && first.unread == 2)
        #expect(first.preview == "测试" && first.avatarURL?.scheme == "https")
        #expect(list.next == nil)
        let rows = try await api.fetchConversation(talker: first.id)
        #expect(rows.map(\.id) == [1, 2, 3])
        #expect(rows[0].text == "文本")
        #expect(rows[1].image?.scheme == "https")
        #expect(rows[2].image == nil)
    }
}

extension LibraryServiceTests {
    @Test func notificationsAndTargets() async throws {
        let api = await service()
        let mentions = try await api.fetchNotifications(.at)
        #expect(mentions.items.first?.userMid == 45)
        #expect(mentions.items.first?.targetBVID == "BV1234567890")
        #expect(mentions.next?.id == 41)
        let likes = try await api.fetchNotifications(.like)
        #expect(likes.items.first?.userName == "小明")
        #expect(likes.next == nil)
    }

    @Test func repostsPreserveAuthorshipAndMedia() throws {
        let raw = #"""
        {"items":[
        {"id_str":"1","type":"DYNAMIC_TYPE_FORWARD","modules":{"module_author":{"mid":100,"name":"甲"},"module_dynamic":{"desc":{"text":"评论"}}},
         "orig":{"id_str":"2","type":"DYNAMIC_TYPE_FORWARD","modules":{"module_author":{"mid":201,"name":"乙"},"module_dynamic":{"major":{"opus":{"title":"原题","summary":{"text":"正文"},"pics":[{"url":"//i0.hdslb.com/bfs/archive/a.jpg"}]}}}},
         "orig":{"id_str":"3","modules":{"module_author":{"mid":400,"name":"丙"},"module_dynamic":{"major":{"archive":{"aid":555,"bvid":"BV1234567890","title":"内容"}}}}}}},
        {"id_str":"4","type":"DYNAMIC_TYPE_FORWARD","modules":{"module_author":{"mid":101}},"orig":{"type":"DYNAMIC_TYPE_NONE","modules":{"module_dynamic":{"major":{"none":{"tips":"不可见"}}}}}},
        {"id_str":"5","type":"DYNAMIC_TYPE_FORWARD","modules":{"module_author":{"mid":111}},"orig":{"broken":true}},
        {"id_str":"6","type":"DYNAMIC_TYPE_FORWARD","modules":{"module_author":{"mid":111}}}
        ]}
        """#
        let page = try JSONDecoder().decode(RawDynamicFeedResponse.self, from: Data(raw.utf8))
        let items = try #require(page.items).compactMap { $0.toModel() }
        try #require(items.count == 4)
        let inner = try #require(items.first?.original)
        #expect(items.first?.text == "评论")
        #expect(inner.authorMid == 201 && inner.text == "原题\n正文")
        #expect(inner.imageURLs.first?.scheme == "https")
        #expect(inner.original?.video?.aid == 555)
        #expect(inner.original?.authorMid == 400)
        #expect(items[1].repost == .unavailable("不可见"))
        for item in items.suffix(2) {
            guard case .unavailable = item.repost else { Issue.record("missing repost unavailable state"); continue }
        }
    }
}
