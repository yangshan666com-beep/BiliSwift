import Foundation
import Testing
@testable import BiliCore

/// All URLs, including fallback requests, terminate inside this protocol.
private final class InteractionFixture: URLProtocol, @unchecked Sendable {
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
        if url.path.hasSuffix("/archive/has/like"), request.httpMethod == "GET" {
            payload = #"{"code":0,"data":1}"#
        } else if request.httpMethod != "POST" || !body.contains("csrf=fixture") || !body.contains("csrf_token=fixture") {
            payload = #"{"code":-111,"message":"csrf"}"#
        } else if url.path.hasSuffix("/archive/like/triple"), body.contains("bvid=BVTriple") {
            payload = #"{"code":0,"data":{"like":true,"coin":false,"fav":true}}"#
        } else if url.path.hasSuffix("/archive/like"), body.contains("bvid=BVAdd"), body.contains("like=1") {
            payload = #"{"code":0,"data":null}"#
        } else if url.path.hasSuffix("/archive/like"), body.contains("bvid=BVRemove"), body.contains("like=2") {
            payload = #"{"code":0}"#
        } else {
            payload = #"{"code":-403,"message":"rejected"}"#
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct ReactionServiceTests {
    private func fixture(authenticated: Bool = true) async -> BiliVideoService {
        let cookies = BiliCookieStore(persistent: false)
        for key in ["buvid3","b_nut"] + (authenticated ? ["SESSDATA","bili_jct"] : []) {
            await cookies.setCookie(name: key, value: "fixture")
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [InteractionFixture.self]
        return BiliVideoService(client: BiliAPIClient(cookieStore: cookies, configuration: config))
    }

    @Test func likeAndUnlike() async throws {
        let service = await fixture()
        try await service.toggleLike(bvid: "BVAdd", like: true)
        #expect(try await service.isLiked(bvid: "BVAdd"))
        try await service.toggleLike(bvid: "BVRemove", like: false)
    }

    @Test func partialTriple() async throws {
        let service = await fixture()
        let result = try await service.tripleAction(bvid: "BVTriple")
        #expect(result.like && result.fav && !result.coin)
    }

    @Test func noFalseSuccess() async {
        let service = await fixture()
        await #expect(throws: BiliError.apiError(code: -403, message: "rejected")) {
            try await service.toggleLike(bvid: "BVRejected", like: true)
        }
        let guest = await fixture(authenticated: false)
        await #expect(throws: BiliError.notLoggedIn) {
            try await guest.toggleLike(bvid: "BVAdd", like: true)
        }
    }
}
