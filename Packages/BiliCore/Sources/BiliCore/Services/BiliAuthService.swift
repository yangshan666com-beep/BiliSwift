import Foundation

public struct BiliAuthService: Sendable {
    private let client: BiliAPIClient
    private let cookieStore: BiliCookieStore

    public init(client: BiliAPIClient = .shared, cookieStore: BiliCookieStore = .shared) {
        self.client = client
        self.cookieStore = cookieStore
    }

    /// Generates a new Web QR Code login challenge (`passport.bilibili.com`).
    public func generateQRCode() async throws -> QRCodeGenerateResult {
        try await client.requestData(
            urlString: "https://passport.bilibili.com/x/passport-login/web/qrcode/generate",
            referer: "https://passport.bilibili.com/"
        )
    }

    /// Polls QR code scan/confirmation status; automatically persists Set-Cookie on success.
    public func pollQRCode(qrcodeKey: String) async throws -> QRCodePollResult {
        try await client.requestData(
            urlString: "https://passport.bilibili.com/x/passport-login/web/qrcode/poll",
            params: ["qrcode_key": qrcodeKey],
            referer: "https://passport.bilibili.com/"
        )
    }

    /// Fetches `/x/web-interface/nav` and caches the returned WBI keys.
    public func fetchNavUserInfo() async throws -> NavUserInfo {
        let info: NavUserInfo = try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/nav",
            allowNonZeroCodeWithData: true
        )
        if let wbi = info.wbi_img {
            await client.updateWBIKeys(imgURL: wbi.img_url, subURL: wbi.sub_url)
        }
        return info
    }

    /// Fetches following, follower, and dynamic counts for the logged-in user.
    public func fetchNavStat() async throws -> NavStat {
        try await client.requestData(
            urlString: "https://api.bilibili.com/x/web-interface/nav/stat"
        )
    }

    /// Imports cookies manually pasted from a browser session and verifies login state.
    public func importCookies(_ rawCookieHeader: String) async throws -> NavUserInfo {
        await cookieStore.importCookieString(rawCookieHeader)
        return try await fetchNavUserInfo()
    }

    /// Logs out on the server if possible and clears local auth cookies.
    public func logout() async {
        if let csrf = await cookieStore.csrfToken, !csrf.isEmpty {
            let _: BiliEmptyData? = try? await client.postForm(
                urlString: "https://passport.bilibili.com/login/exit/v2",
                form: ["biliCSRF": csrf],
                requiresAuth: false,
                injectCSRF: false,
                referer: "https://www.bilibili.com/"
            )
        }
        await cookieStore.clearAuthCookies()
    }
}
