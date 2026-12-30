import Foundation

/// Thread-safe persistent storage for Bilibili Web cookies (`SESSDATA`, `bili_jct`, `DedeUserID`, `buvid3`, `b_nut`, etc.).
/// Persists inside the app's sandboxed Application Support directory (0600 permissions) so ad-hoc macOS builds
/// NEVER trigger macOS Keychain authorization dialogs on launch or rebuild.
public actor BiliCookieStore {
    public static let shared = BiliCookieStore()

    private let defaultsKey = "com.biliswift.cookies.store.v2"
    private let fileURL: URL?

    private var cookies: [String: String] = [:]
    private var loaded = false

    private let persistent: Bool

    public init(persistent: Bool = true) {
        self.persistent = persistent
        guard persistent else {
            fileURL = nil
            return
        }
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let dir = appSupport.appendingPathComponent("BiliSwift", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.fileURL = dir.appendingPathComponent("cookies.json")
        } else {
            self.fileURL = nil
        }
    }

    public func loadIfNeeded() {
        guard persistent, !loaded else { return }
        loaded = true

        if let fileURL,
           let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            cookies = decoded
            return
        }

        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            cookies = decoded
        }
    }

    public func allCookies() -> [String: String] {
        loadIfNeeded()
        return cookies
    }

    public func value(for name: String) -> String? {
        loadIfNeeded()
        return cookies[name]
    }

    public var isLoggedIn: Bool {
        loadIfNeeded()
        guard let sessdata = cookies["SESSDATA"], !sessdata.isEmpty else {
            return false
        }
        return true
    }

    public var csrfToken: String? {
        loadIfNeeded()
        return cookies["bili_jct"]
    }

    public var currentUserID: Int64? {
        loadIfNeeded()
        guard let raw = cookies["DedeUserID"] else { return nil }
        return Int64(raw)
    }

    public func cookieHeader() -> String? {
        loadIfNeeded()
        guard !cookies.isEmpty else { return nil }
        return cookies
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "; ")
    }

    public func setCookie(name: String, value: String) {
        loadIfNeeded()
        guard !name.isEmpty, !value.isEmpty else { return }
        cookies[name] = value
        persist()
    }

    public func absorb(httpResponse: HTTPURLResponse, url: URL) {
        loadIfNeeded()
        guard let headers = httpResponse.allHeaderFields as? [String: String] else { return }
        let parsed = HTTPCookie.cookies(withResponseHeaderFields: headers, for: url)
        guard !parsed.isEmpty else { return }
        var changed = false
        for cookie in parsed where !cookie.value.isEmpty {
            if cookies[cookie.name] != cookie.value {
                cookies[cookie.name] = cookie.value
                changed = true
            }
        }
        if changed {
            persist()
        }
    }

    /// Parses a raw Cookie header string (e.g. copied from browser DevTools) and persists all keys.
    public func importCookieString(_ raw: String) {
        loadIfNeeded()
        let pairs = raw.split(separator: ";")
        for pair in pairs {
            let trimmed = pair.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eqIndex = trimmed.firstIndex(of: "=") else { continue }
            let name = String(trimmed[..<eqIndex]).trimmingCharacters(in: .whitespaces)
            let value = String(trimmed[trimmed.index(after: eqIndex)...]).trimmingCharacters(in: .whitespaces)
            if !name.isEmpty && !value.isEmpty {
                cookies[name] = value
            }
        }
        persist()
    }

    /// Clears authentication cookies while preserving anonymous device identifiers (`buvid3`/`buvid4`/`b_nut`).
    public func clearAuthCookies() {
        loadIfNeeded()
        let authKeys = ["SESSDATA", "bili_jct", "DedeUserID", "DedeUserID__ckMd5", "sid", "ac_time_value"]
        for key in authKeys {
            cookies.removeValue(forKey: key)
        }
        persist()
    }

    public func clearAll() {
        loaded = true
        cookies.removeAll()
        persist()
    }

    private func persist() {
        guard persistent, let data = try? JSONEncoder().encode(cookies) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
        if let fileURL {
            try? data.write(to: fileURL, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        }
    }
}
