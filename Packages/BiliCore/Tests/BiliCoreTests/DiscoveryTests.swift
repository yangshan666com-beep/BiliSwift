import Foundation
import Testing
@testable import BiliCore

struct DiscoveryTests {
    private func sample(_ title: String, tags: [String] = [], marked: Bool = false,
                        reason: String? = nil, category: String? = nil) -> BiliVideoCard {
        BiliVideoCard(aid: 1, bvid: "BV0000000000", title: title, coverURL: nil, duration: 180,
                      ownerMid: 1, ownerName: "短剧", rcmdReason: reason, tags: tags,
                      isCreativePromotion: marked, tname: category)
    }

    @Test func optionalRulesAndKeywords() {
        let off = RecommendationFilter(words: ["  "], excludePromotion: false)
        #expect(!off.enabled)
        #expect(off.allows(sample("短剧", marked: true)))
        let words = RecommendationFilter(words: [" 短剧 ", "Swift"], excludePromotion: false)
        #expect(!words.allows(sample("今日短剧")))
        #expect(!words.allows(sample("这一集", tags: ["其他", "短剧"])))
        #expect(!words.allows(sample("课程", tags: ["ＳＷＩＦＴ"])))
        #expect(!words.allows(sample("新片", category: "短剧")))
        #expect(words.allows(sample("新发布", marked: true)))
    }

    @Test func promotionMustBeMarked() {
        let rules = RecommendationFilter(words: [], excludePromotion: true)
        #expect(rules.allows(sample("谈谈创作推广", reason: "热议创作推广")))
        #expect(rules.allows(sample("标题")))
        #expect(!rules.allows(sample("标题", marked: true)))
        #expect(!rules.allows(sample("标题", reason: " 创作推广 ")))
    }

    @Test func mixedPublicationTimesAndOfficialNotices() throws {
        let raw = #"""
        {"items":[
          {"id_str":"1","modules":{"module_author":{"mid":321173469,"pub_ts":"1720000000"},"module_dynamic":{"desc":{"text":"《示例》点映会"}}}},
          {"id_str":"2","modules":{"module_author":{"mid":321173469,"pub_ts":1720000001},"module_dynamic":{"desc":{"text":"点映活动回顾"}}}},
          {"id_str":"3","modules":{"module_author":{"mid":123},"module_dynamic":{"desc":{"text":"点映会"}}}},
          {"id_str":"4","modules":{"module_author":{"mid":321173469},"module_dynamic":{"desc":{"text":"新表情上线"}}}}
        ]}
        """#
        let page = try JSONDecoder().decode(RawDynamicFeedResponse.self, from: Data(raw.utf8))
        let all = try #require(page.items).compactMap { $0.toModel() }
        #expect(all.count == 4)
        let official = all.compactMap(ScreeningNotice.init)
        #expect(official.map(\.id) == ["1", "2"])
        #expect(official.map(\.isReport) == [false, true])
        #expect(official.compactMap { $0.publishedAt?.timeIntervalSince1970 } == [1720000000, 1720000001])
        #expect(official.first?.title == "《示例》")
    }
}
