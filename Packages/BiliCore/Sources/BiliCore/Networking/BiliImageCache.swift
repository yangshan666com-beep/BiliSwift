import Foundation

/// High-performance image fetcher that injects Bilibili Web Referer headers so `hdslb.com` CDN never returns 403.
public actor BiliImageCache {
    public static let shared = BiliImageCache()

    private let session: URLSession
    private var memoryCache: [URL: Data] = [:]
    private var accessOrder: [URL] = []
    private let maxEntries = 240
    private var inflight: [URL: Task<Data, Error>] = [:]

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = URLCache(
            memoryCapacity: 64 * 1024 * 1024,
            diskCapacity: 256 * 1024 * 1024,
            directory: nil
        )
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 8
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        self.session = URLSession(configuration: config)
    }

    public func imageData(for url: URL) async throws -> Data {
        if let cached = memoryCache[url] {
            return cached
        }
        if let task = inflight[url] {
            return try await task.value
        }

        let task = Task<Data, Error> {
            var request = URLRequest(url: url)
            request.setValue(BiliAPIClient.webReferer, forHTTPHeaderField: "Referer")
            request.setValue(BiliAPIClient.webUserAgent, forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw BiliError.httpStatus(http.statusCode, nil)
            }
            return data
        }

        inflight[url] = task
        defer { inflight[url] = nil }

        let data = try await task.value
        store(data, for: url)
        return data
    }

    private func store(_ data: Data, for url: URL) {
        if memoryCache[url] == nil {
            accessOrder.append(url)
        }
        memoryCache[url] = data
        if accessOrder.count > maxEntries {
            let evicted = accessOrder.removeFirst()
            memoryCache.removeValue(forKey: evicted)
        }
    }

    public func clear() {
        memoryCache.removeAll()
        accessOrder.removeAll()
        session.configuration.urlCache?.removeAllCachedResponses()
    }
}
