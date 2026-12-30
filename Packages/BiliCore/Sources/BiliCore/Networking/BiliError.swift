import Foundation

/// Typed errors returned by Bilibili Web API and BiliCore services.
public enum BiliError: LocalizedError, Sendable, Equatable {
    case invalidURL(String)
    case network(String)
    case httpStatus(Int, String?)
    case apiError(code: Int, message: String)
    case decoding(String)
    case notLoggedIn
    case missingCSRF
    case missingWBIKeys
    case riskControlBlocked
    case unsupportedStream(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "无效的请求地址：\(url)"
        case .network(let reason):
            return "网络请求失败：\(reason)"
        case .httpStatus(let code, let body):
            if code == 412 {
                return "触发 B 站风控限制 (HTTP 412)，请稍后重试或扫码登录账号。"
            }
            return "服务器返回 HTTP \(code)\(body.map { " (\($0.prefix(80)))" } ?? "")"
        case .apiError(let code, let message):
            switch code {
            case -101:
                return "账号未登录，请先扫码登录 Bilibili 账号。"
            case -111:
                return "CSRF 校验失败，请重新登录账号。"
            case -403:
                return "访问权限不足：\(message)"
            case -404:
                return "请求的内容不存在或已被删除。"
            case -352:
                return "B 站暂时限制了这次请求（-352），请稍后刷新或登录后重试。"
            case -412:
                return "请求被风控拦截，请稍后重试或登录账号。"
            case 62002:
                return "稿件不可见或正在审核中。"
            default:
                return message.isEmpty ? "B 站接口错误 (code: \(code))" : "\(message) (\(code))"
            }
        case .decoding(let detail):
            return "数据解析失败：\(detail)"
        case .notLoggedIn:
            return "该操作需要登录 Bilibili 账号。"
        case .missingCSRF:
            return "缺少 bili_jct 凭证，请重新扫码登录。"
        case .missingWBIKeys:
            return "无法获取 WBI 签名密钥，请检查网络连接。"
        case .riskControlBlocked:
            return "当前请求触发 B 站风控校验，请登录账号后重试。"
        case .unsupportedStream(let reason):
            return "无法解析播放流：\(reason)"
        }
    }
}

/// Standard Bilibili Web API JSON envelope `{ code, message, ttl, data }`.
public struct BiliEnvelope<T: Decodable & Sendable>: Decodable, Sendable {
    public let code: Int
    public let message: String?
    public let msg: String?
    public let ttl: Int?
    public let data: T?
    public let result: T?

    public var resolvedMessage: String {
        message ?? msg ?? ""
    }
}

/// Empty payload for mutation endpoints that only return `{ code: 0 }`.
public struct BiliEmptyData: Decodable, Sendable {}

/// Helper for normalizing Bilibili image/media URLs (handles `//` and `http://`).
public enum BiliURLNormalizer {
    public static func normalize(_ raw: String?) -> URL? {
        guard var trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        // Profile banners and some media covers arrive as bare BFS object keys.
        if trimmed.hasPrefix("bfs/") || trimmed.hasPrefix("/bfs/") {
            trimmed = "https://i0.hdslb.com" + (trimmed.hasPrefix("/") ? "" : "/") + trimmed
        } else if trimmed.hasPrefix("//") {
            trimmed = "https:" + trimmed
        } else if trimmed.hasPrefix("http://") {
            trimmed = "https://" + trimmed.dropFirst("http://".count)
        }
        return URL(string: trimmed)
    }

    public static func stripHTMLTags(_ text: String) -> String {
        text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }
}
