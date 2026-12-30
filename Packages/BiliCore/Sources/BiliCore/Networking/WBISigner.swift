import CryptoKit
import Foundation

/// Implements Bilibili Web WBI signature (`w_rid` & `wts`) used by `/wbi/` endpoints.
public struct WBISigner: Sendable {
    /// Official Bilibili Web WBI mixin permutation table.
    public static let mixinKeyEncTab: [Int] = [
        46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35,
        27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
        37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4,
        22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52
    ]

    public struct Keys: Sendable, Equatable {
        public let imgKey: String
        public let subKey: String
        public let fetchedAt: Date

        public init(imgKey: String, subKey: String, fetchedAt: Date = .now) {
            self.imgKey = imgKey
            self.subKey = subKey
            self.fetchedAt = fetchedAt
        }

        public var mixinKey: String {
            WBISigner.deriveMixinKey(imgKey: imgKey, subKey: subKey)
        }

        /// WBI keys rotate roughly once a day; refresh every 6 hours to stay fresh.
        public var isExpired: Bool {
            Date.now.timeIntervalSince(fetchedAt) > 6 * 3600
        }
    }

    /// Extracts the hex filename stem from a Bilibili `wbi_img` URL.
    public static func extractKey(from urlString: String) -> String {
        guard let lastComponent = urlString.split(separator: "/").last else {
            return ""
        }
        return String(lastComponent.split(separator: ".").first ?? lastComponent)
    }

    /// Derives the 32-character `mixin_key` from `img_key + sub_key`.
    public static func deriveMixinKey(imgKey: String, subKey: String) -> String {
        let raw = Array(imgKey + subKey)
        var mixed: [Character] = []
        mixed.reserveCapacity(32)
        for index in mixinKeyEncTab where index < raw.count {
            mixed.append(raw[index])
            if mixed.count == 32 {
                break
            }
        }
        return String(mixed)
    }

    /// Signs a dictionary of query parameters, returning sorted `URLQueryItem`s including `wts` and `w_rid`.
    public static func sign(
        params: [String: String],
        imgKey: String,
        subKey: String,
        timestamp: Int = Int(Date().timeIntervalSince1970)
    ) -> [URLQueryItem] {
        let mixinKey = deriveMixinKey(imgKey: imgKey, subKey: subKey)
        var mutable = params
        mutable["wts"] = String(timestamp)

        let forbidden = CharacterSet(charactersIn: "!'()*")
        let sortedKeys = mutable.keys.sorted()

        var encodedPairs: [String] = []
        encodedPairs.reserveCapacity(sortedKeys.count)
        var resultItems: [URLQueryItem] = []
        resultItems.reserveCapacity(sortedKeys.count + 1)

        for key in sortedKeys {
            guard let rawValue = mutable[key] else { continue }
            let filtered = rawValue.unicodeScalars
                .filter { !forbidden.contains($0) }
                .map(String.init)
                .joined()
            let encodedKey = percentEncodeRFC3986(key)
            let encodedValue = percentEncodeRFC3986(filtered)
            encodedPairs.append("\(encodedKey)=\(encodedValue)")
            resultItems.append(URLQueryItem(name: key, value: filtered))
        }

        let queryString = encodedPairs.joined(separator: "&")
        let wRid = md5Hex(queryString + mixinKey)
        resultItems.append(URLQueryItem(name: "w_rid", value: wRid))
        return resultItems
    }

    /// Produces a pre-encoded query string matching the exact WBI signature digest.
    public static func signedQueryString(
        params: [String: String],
        imgKey: String,
        subKey: String,
        timestamp: Int = Int(Date().timeIntervalSince1970)
    ) -> String {
        let mixinKey = deriveMixinKey(imgKey: imgKey, subKey: subKey)
        var mutable = params
        mutable["wts"] = String(timestamp)

        let forbidden = CharacterSet(charactersIn: "!'()*")
        let sortedKeys = mutable.keys.sorted()

        let encodedPairs = sortedKeys.compactMap { key -> String? in
            guard let rawValue = mutable[key] else { return nil }
            let filtered = rawValue.unicodeScalars
                .filter { !forbidden.contains($0) }
                .map(String.init)
                .joined()
            return "\(percentEncodeRFC3986(key))=\(percentEncodeRFC3986(filtered))"
        }

        let queryString = encodedPairs.joined(separator: "&")
        let wRid = md5Hex(queryString + mixinKey)
        return "\(queryString)&w_rid=\(wRid)"
    }

    public static func md5Hex(_ input: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static let rfc3986Unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    public static func percentEncodeRFC3986(_ string: String) -> String {
        string.addingPercentEncoding(withAllowedCharacters: rfc3986Unreserved) ?? string
    }
}
