import Foundation
import Testing
@testable import BiliCore

@Suite("BiliCore Web API & Utilities Tests")
struct BiliCoreTests {

    @Test("WBI mixinKey derivation matches official Bilibili Web algorithm")
    func testWBIMixinKeyAndSignature() {
        let imgKey = "7cd084941338484aae1ad9425b84077c"
        let subKey = "4932caff0ff746eab6f01bf08b70ac45"

        let mixinKey = WBISigner.deriveMixinKey(imgKey: imgKey, subKey: subKey)
        #expect(mixinKey == "ea1db124af3c7062474693fa704f4ff8")

        let query = WBISigner.signedQueryString(
            params: ["foo": "114", "bar": "514", "baz": "1919810"],
            imgKey: imgKey,
            subKey: subKey,
            timestamp: 1702204169
        )
        #expect(query.contains("bar=514&baz=1919810&foo=114&wts=1702204169"))
        #expect(query.hasSuffix("&w_rid=6149fdadf571698ca7e6a567265cd0ee"))
    }

    @Test("WBI strips forbidden characters from parameter values")
    func testWBIForbiddenCharacterFiltering() {
        let items = WBISigner.sign(
            params: ["keyword": "test!'()*hello"],
            imgKey: "7cd084941338484aae1ad9425b84077c",
            subKey: "4932caff0ff746eab6f01bf08b70ac45",
            timestamp: 1700000000
        )
        let kw = items.first(where: { $0.name == "keyword" })?.value
        #expect(kw == "testhello")
        #expect(items.contains(where: { $0.name == "w_rid" }))
    }

    @Test("Danmaku XML parser parses attributes and content accurately")
    func testDanmakuXMLParsing() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <i>
            <d p="12.50000,1,25,16777215,1700000000,0,abc,10001">前方高能！</d>
            <d p="25.00000,5,25,16711680,1700000005,0,def,10002">顶部红字弹幕</d>
        </i>
        """
        let items = DanmakuXMLParser.parse(data: Data(xml.utf8))
        #expect(items.count == 2)
        #expect(items[0].content == "前方高能！")
        #expect(items[0].mode == .scrolling)
        #expect(items[0].timeSeconds == 12.5)
        #expect(items[1].mode == .top)
        #expect(items[1].colorRGB == 0xFF0000)
    }

    @Test("Danmaku Protobuf wire decoder decodes DmSegMobileReply")
    func testDanmakuProtobufDecoding() {
        // Hand-encoded DanmakuElem: field 1 (id=99), field 2 (progress=5000ms), field 3 (mode=1), field 5 (color=0xFB7299), field 7 (content="233")
        func encodeVarint(_ value: UInt64) -> [UInt8] {
            var v = value
            var bytes: [UInt8] = []
            repeat {
                var byte = UInt8(v & 0x7F)
                v >>= 7
                if v != 0 { byte |= 0x80 }
                bytes.append(byte)
            } while v != 0
            return bytes
        }

        var elem: [UInt8] = []
        elem += [0x08] + encodeVarint(99)              // field 1: id
        elem += [0x10] + encodeVarint(5000)            // field 2: progress (5.0s)
        elem += [0x18] + encodeVarint(1)               // field 3: mode (scrolling)
        elem += [0x20] + encodeVarint(25)              // field 4: fontsize
        elem += [0x28] + encodeVarint(0xFB7299)        // field 5: color
        let textBytes = Array("23333".utf8)
        elem += [0x3A] + encodeVarint(UInt64(textBytes.count)) + textBytes // field 7: content

        let reply: [UInt8] = [0x0A] + encodeVarint(UInt64(elem.count)) + elem
        let parsed = DanmakuProtobufDecoder.decodeSegReply(Data(reply))

        #expect(parsed.count == 1)
        #expect(parsed[0].id == "99")
        #expect(parsed[0].timeSeconds == 5.0)
        #expect(parsed[0].colorRGB == 0xFB7299)
        #expect(parsed[0].content == "23333")
    }

    @Test("Formatters and URL normalizer handle Bilibili formats")
    func testFormattersAndNormalizer() {
        #expect(BiliFormatters.compactCount(980) == "980")
        #expect(BiliFormatters.compactCount(12_500) == "1.2万" || BiliFormatters.compactCount(12_500) == "1.3万")
        #expect(BiliFormatters.compactCount(150_000_000) == "1.5亿")
        #expect(BiliFormatters.duration(75) == "01:15")
        #expect(BiliFormatters.duration(3661) == "1:01:01")
        for key in ["bfs/space/a.jpg", " /bfs/space/a.jpg "] {
            #expect(BiliURLNormalizer.normalize(key)?.absoluteString == "https://i0.hdslb.com/bfs/space/a.jpg")
        }
        #expect(BiliURLNormalizer.normalize("//i0.hdslb.com/bfs/test.jpg")?.absoluteString == "https://i0.hdslb.com/bfs/test.jpg")
        #expect(BiliURLNormalizer.stripHTMLTags("Hello <em class=\"keyword\">B站</em>") == "Hello B站")
    }

    @Test("Cookie store imports raw Cookie header and extracts CSRF")
    func testCookieStoreParsing() async {
        let store = BiliCookieStore(persistent: false)
        await store.clearAll()
        await store.importCookieString("SESSDATA=abc123; bili_jct=csrf_token_999; DedeUserID=424242")
        #expect(await store.isLoggedIn == true)
        #expect(await store.csrfToken == "csrf_token_999")
        #expect(await store.currentUserID == 424242)
        await store.clearAuthCookies()
        #expect(await store.isLoggedIn == false)
    }

    @Test("DASH fragment offsets and truncated sidx are handled safely")
    func dashIndex() throws {
        let values: [UInt32] = [56, 0x73696478, 0, 1, 1000, 0, 4, 2, 200, 2500, 0, 300, 2000, 0]
        let data = Data(values.flatMap { withUnsafeBytes(of: $0.bigEndian, Array.init) })
        let parts = try DASHIndex.parse(data, offset: 900)
        #expect(parts == [.init(offset: 960, length: 200, duration: 2.5),
                          .init(offset: 1160, length: 300, duration: 2)])
        for end in 0..<data.count {
            #expect(throws: BiliError.self) { _ = try DASHIndex.parse(data.prefix(end), offset: 900) }
        }
    }

    @Test("Media sources are normalized, deduplicated and kept separate from login cookies")
    func mediaSources() async throws {
        let json = """
        {"url":"https://cdn.example/v","backup_url":["http://a.bilivideo.com/v","https://a.bilivideo.com/v","file:///tmp/test"]}
        """
        let segment = try JSONDecoder().decode(PlayURLResult.DURLSegment.self, from: Data(json.utf8))
        #expect(segment.sources.map(\.absoluteString) == ["https://a.bilivideo.com/v", "https://cdn.example/v"])
        let cookies = BiliCookieStore(persistent: false)
        await cookies.setCookie(name: "SESSDATA", value: "test-only")
        let headers = await BiliAPIClient(cookieStore: cookies).mediaHTTPHeaders()
        #expect(headers["Cookie"] == nil)
    }

    @Test("Live end-to-end Bilibili Web API & AVPlayer audit")
    func testLiveAudit() async {
        guard ProcessInfo.processInfo.environment["BILI_LIVE_AUDIT"] == "1" else { return }
        #expect(await LiveAudit.run() == 0)
    }
}
