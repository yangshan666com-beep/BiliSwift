import Foundation

/// Core Swift 6 actor encapsulating Bilibili Web API requests, WBI signing, cookie injection, and response decoding.
public actor BiliAPIClient {
    public static let shared = BiliAPIClient()

    public static let webUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    public static let webReferer = "https://www.bilibili.com/"
    public static let webOrigin = "https://www.bilibili.com"

    private let session: URLSession
    private let cookieStore: BiliCookieStore
    private let decoder: JSONDecoder

    private var wbiKeys: WBISigner.Keys?
    private var hasBootstrappedBuvid = false

    public init(
        cookieStore: BiliCookieStore = .shared,
        configuration: URLSessionConfiguration? = nil
    ) {
        let config = configuration ?? URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 45
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        self.session = URLSession(configuration: config)
        self.cookieStore = cookieStore

        let jsonDecoder = JSONDecoder()
        jsonDecoder.keyDecodingStrategy = .useDefaultKeys
        self.decoder = jsonDecoder
    }

    /// Ensures anonymous anti-bot cookies (`buvid3`, `buvid4`, `b_nut`) exist before hitting WBI / Web APIs.
    public func ensureBuvidBootstrapped() async {
        guard !hasBootstrappedBuvid else { return }
        let hasBuvid3 = await cookieStore.value(for: "buvid3") != nil
        let hasBNut = await cookieStore.value(for: "b_nut") != nil
        if hasBuvid3 && hasBNut {
            hasBootstrappedBuvid = true
            return
        }
        hasBootstrappedBuvid = true

        // 1. Touch bilibili.com homepage first so Set-Cookie grants genuine `buvid3` + `b_nut`
        if let homeURL = URL(string: "https://www.bilibili.com/") {
            var req = URLRequest(url: homeURL)
            req.httpMethod = "GET"
            req.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
            if let (_, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse {
                await cookieStore.absorb(httpResponse: http, url: homeURL)
            }
        }

        // 2. Supplement buvid3 & buvid4 from official Web SPI endpoint
        struct SPIPayload: Decodable, Sendable {
            let b_3: String?
            let b_4: String?
        }
        if let spi: SPIPayload = try? await requestData(
            urlString: "https://api.bilibili.com/x/frontend/finger/spi",
            useWBI: false,
            skipBootstrap: true
        ) {
            if await cookieStore.value(for: "buvid3") == nil, let b3 = spi.b_3, !b3.isEmpty {
                await cookieStore.setCookie(name: "buvid3", value: b3)
            }
            if let b4 = spi.b_4, !b4.isEmpty {
                await cookieStore.setCookie(name: "buvid4", value: b4)
            }
        }
    }

    /// Fetches or returns cached WBI signing keys from `/x/web-interface/nav`.
    public func ensureWBIKeys(forceRefresh: Bool = false) async throws -> WBISigner.Keys {
        if !forceRefresh, let cached = wbiKeys, !cached.isExpired {
            return cached
        }
        struct NavWBIWrapper: Decodable, Sendable {
            struct WBIImg: Decodable, Sendable {
                let img_url: String
                let sub_url: String
            }
            let wbi_img: WBIImg?
        }

        let nav: NavWBIWrapper = try await requestData(
            urlString: "https://api.bilibili.com/x/web-interface/nav",
            useWBI: false,
            allowNonZeroCodeWithData: true
        )
        guard let img = nav.wbi_img else {
            throw BiliError.missingWBIKeys
        }
        let keys = WBISigner.Keys(
            imgKey: WBISigner.extractKey(from: img.img_url),
            subKey: WBISigner.extractKey(from: img.sub_url)
        )
        guard !keys.imgKey.isEmpty, !keys.subKey.isEmpty else {
            throw BiliError.missingWBIKeys
        }
        self.wbiKeys = keys
        return keys
    }

    /// Updates cached WBI keys when `/nav` is already decoded elsewhere.
    public func updateWBIKeys(imgURL: String, subURL: String) {
        let imgKey = WBISigner.extractKey(from: imgURL)
        let subKey = WBISigner.extractKey(from: subURL)
        if !imgKey.isEmpty, !subKey.isEmpty {
            wbiKeys = WBISigner.Keys(imgKey: imgKey, subKey: subKey)
        }
    }

    /// Performs a GET request and decodes the `data` (or `result` for PGC endpoints) field of `BiliEnvelope`.
    public func requestData<T: Decodable & Sendable>(
        urlString: String,
        params: [String: String] = [:],
        useWBI: Bool = false,
        referer: String = BiliAPIClient.webReferer,
        allowNonZeroCodeWithData: Bool = false,
        skipBootstrap: Bool = false
    ) async throws -> T {
        if !skipBootstrap {
            await ensureBuvidBootstrapped()
        }

        let url = try await buildGETURL(urlString: urlString, params: params, useWBI: useWBI)
        let (data, _) = try await executeRequest(url: url, method: "GET", body: nil, contentType: nil, referer: referer)
        return try decodeEnvelope(T.self, from: data, allowNonZeroCodeWithData: allowNonZeroCodeWithData)
    }

    /// Performs a GET request returning the full decoded JSON root (for endpoints that do not use `BiliEnvelope`).
    public func requestRawJSON<T: Decodable & Sendable>(
        urlString: String,
        params: [String: String] = [:],
        useWBI: Bool = false,
        referer: String = BiliAPIClient.webReferer
    ) async throws -> T {
        await ensureBuvidBootstrapped()
        let url = try await buildGETURL(urlString: urlString, params: params, useWBI: useWBI)
        let (data, _) = try await executeRequest(url: url, method: "GET", body: nil, contentType: nil, referer: referer)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw BiliError.decoding(error.localizedDescription)
        }
    }

    /// Performs a GET request returning raw bytes (e.g., Danmaku XML / Protobuf `seg.so`).
    public func requestRawBytes(
        urlString: String,
        params: [String: String] = [:],
        useWBI: Bool = false,
        referer: String = BiliAPIClient.webReferer
    ) async throws -> Data {
        await ensureBuvidBootstrapped()
        let url = try await buildGETURL(urlString: urlString, params: params, useWBI: useWBI)
        let (data, _) = try await executeRequest(url: url, method: "GET", body: nil, contentType: nil, referer: referer)
        return data
    }

    /// Performs a form-urlencoded POST request, automatically injecting `csrf` (`bili_jct`) when required.
    public func postForm<T: Decodable & Sendable>(
        urlString: String,
        form: [String: String],
        queryParams: [String: String] = [:],
        requiresAuth: Bool = true,
        injectCSRF: Bool = true,
        referer: String = BiliAPIClient.webReferer
    ) async throws -> T {
        await ensureBuvidBootstrapped()
        var mutableForm = form
        if requiresAuth {
            guard await cookieStore.isLoggedIn else {
                throw BiliError.notLoggedIn
            }
        }
        if injectCSRF {
            guard let csrf = await cookieStore.csrfToken, !csrf.isEmpty else {
                throw BiliError.missingCSRF
            }
            mutableForm["csrf"] = csrf
            mutableForm["csrf_token"] = csrf
        }

        let url = try await buildGETURL(urlString: urlString, params: queryParams, useWBI: false)
        let encodedForm = mutableForm
            .sorted { $0.key < $1.key }
            .map { "\(WBISigner.percentEncodeRFC3986($0.key))=\(WBISigner.percentEncodeRFC3986($0.value))" }
            .joined(separator: "&")

        let (data, _) = try await executeRequest(
            url: url,
            method: "POST",
            body: Data(encodedForm.utf8),
            contentType: "application/x-www-form-urlencoded; charset=utf-8",
            referer: referer
        )
        return try decodeEnvelope(T.self, from: data, allowNonZeroCodeWithData: false)
    }

    /// Performs a JSON POST request (used by newer Polymer endpoints like dynamic likes).
    public func postJSON<Body: Encodable & Sendable, T: Decodable & Sendable>(
        urlString: String,
        queryParams: [String: String] = [:],
        body: Body,
        requiresAuth: Bool = true,
        injectCSRFInQuery: Bool = true,
        referer: String = BiliAPIClient.webReferer
    ) async throws -> T {
        await ensureBuvidBootstrapped()
        if requiresAuth {
            guard await cookieStore.isLoggedIn else { throw BiliError.notLoggedIn }
        }
        var mutableQuery = queryParams
        if injectCSRFInQuery {
            guard let csrf = await cookieStore.csrfToken, !csrf.isEmpty else {
                throw BiliError.missingCSRF
            }
            mutableQuery["csrf"] = csrf
        }
        let url = try await buildGETURL(urlString: urlString, params: mutableQuery, useWBI: false)
        let bodyData = try JSONEncoder().encode(body)
        let (data, _) = try await executeRequest(
            url: url,
            method: "POST",
            body: bodyData,
            contentType: "application/json; charset=utf-8",
            referer: referer
        )
        return try decodeEnvelope(T.self, from: data, allowNonZeroCodeWithData: false)
    }

    /// Media URLs carry their own authorization. Do not forward account cookies to CDNs.
    public func mediaHTTPHeaders(referer: String = BiliAPIClient.webReferer) async -> [String: String] {
        let headers: [String: String] = [
            "User-Agent": Self.webUserAgent,
            "Referer": referer,
            "Origin": Self.webOrigin
        ]
        return headers
    }

    // MARK: - Internal Helpers

    private func buildGETURL(urlString: String, params: [String: String], useWBI: Bool) async throws -> URL {
        guard var components = URLComponents(string: urlString) else {
            throw BiliError.invalidURL(urlString)
        }
        if useWBI {
            let keys = try await ensureWBIKeys()
            var merged = params
            for existing in components.queryItems ?? [] {
                if let val = existing.value {
                    merged[existing.name] = val
                }
            }
            components.percentEncodedQuery = WBISigner.signedQueryString(
                params: merged,
                imgKey: keys.imgKey,
                subKey: keys.subKey
            )
        } else if !params.isEmpty {
            var items = components.queryItems ?? []
            for (k, v) in params.sorted(by: { $0.key < $1.key }) {
                items.append(URLQueryItem(name: k, value: v))
            }
            components.queryItems = items
        }

        guard let finalURL = components.url else {
            throw BiliError.invalidURL(urlString)
        }
        return finalURL
    }

    private func executeRequest(
        url: URL,
        method: String,
        body: Data?,
        contentType: String?,
        referer: String
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue(Self.webOrigin, forHTTPHeaderField: "Origin")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        let accountHost = url.host == "bilibili.com" || url.host?.hasSuffix(".bilibili.com") == true
        if accountHost, let cookieHeader = await cookieStore.cookieHeader() {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw BiliError.network(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw BiliError.network("非法的 HTTP 响应")
        }

        if accountHost { await cookieStore.absorb(httpResponse: httpResponse, url: url) }

        guard (200..<300).contains(httpResponse.statusCode) else {
            if httpResponse.statusCode == 412 {
                throw BiliError.riskControlBlocked
            }
            let snippet = String(data: data.prefix(200), encoding: .utf8)
            throw BiliError.httpStatus(httpResponse.statusCode, snippet)
        }

        return (data, httpResponse)
    }

    private func decodeEnvelope<T: Decodable & Sendable>(
        _ type: T.Type,
        from data: Data,
        allowNonZeroCodeWithData: Bool
    ) throws -> T {
        do {
            let envelope = try decoder.decode(BiliEnvelope<T>.self, from: data)
            if envelope.code == 0 {
                if let payload = envelope.data ?? envelope.result {
                    return payload
                }
                if T.self == BiliEmptyData.self, let empty = BiliEmptyData() as? T {
                    return empty
                }
                throw BiliError.decoding("响应体缺少 data 字段")
            }
            if allowNonZeroCodeWithData, let payload = envelope.data ?? envelope.result {
                return payload
            }
            if envelope.code == -412 {
                throw BiliError.riskControlBlocked
            }
            throw BiliError.apiError(code: envelope.code, message: envelope.resolvedMessage)
        } catch let biliError as BiliError {
            throw biliError
        } catch {
            // If payload itself matches T directly when envelope check fails because of non-zero code, surface API code first.
            if let codeOnly = try? decoder.decode(BiliCodeOnlyEnvelope.self, from: data), codeOnly.code != 0 {
                throw BiliError.apiError(code: codeOnly.code, message: codeOnly.message ?? codeOnly.msg ?? "")
            }
            throw BiliError.decoding(Self.describeDecodingError(error))
        }
    }

    private static func describeDecodingError(_ error: Error) -> String {
        guard let decodingError = error as? DecodingError else {
            return error.localizedDescription
        }
        switch decodingError {
        case .typeMismatch(let type, let ctx):
            let path = ctx.codingPath.map(\.stringValue).joined(separator: ".")
            return "字段 \(path) 类型不匹配（期望 \(type)）"
        case .keyNotFound(let key, let ctx):
            let path = (ctx.codingPath + [key]).map(\.stringValue).joined(separator: ".")
            return "缺少必需字段 \(path)"
        case .valueNotFound(let type, let ctx):
            let path = ctx.codingPath.map(\.stringValue).joined(separator: ".")
            return "字段 \(path) 为空（期望 \(type)）"
        case .dataCorrupted(let ctx):
            let path = ctx.codingPath.map(\.stringValue).joined(separator: ".")
            return "数据格式损坏 \(path): \(ctx.debugDescription)"
        @unknown default:
            return error.localizedDescription
        }
    }
}

private struct BiliCodeOnlyEnvelope: Decodable {
    let code: Int
    let message: String?
    let msg: String?
}
