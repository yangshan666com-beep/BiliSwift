import Foundation

/// Read-only web inbox. Session metadata never marks a conversation as read.
/// Resolve display names in one batch, independently of the message bodies.
public struct BiliConversation: Identifiable, Sendable {
    public let id: Int64
    public let name: String
    public let avatarURL: URL?
    public let timestamp: Int64
    public let unread: Int
    public let preview: String
}

public struct BiliDirectMessage: Identifiable, Sendable {
    public let id: Int64
    public let sender: Int64
    public let timestamp: Int64
    public let text: String
    public let image: URL?
}

extension BiliSpaceService {
    private struct MessageBody: Decodable, Sendable {
        let content: String?
        let url: String?
        let title: String?
        let desc: String?
    }

    private struct WireMessage: Decodable, Sendable {
        let msg_seq: Int64?
        let sender_uid: Int64?
        let timestamp: Int64?
        let msg_type: Int?
        let content: String?

        var display: (text: String, image: URL?) {
            let body = content.flatMap { try? JSONDecoder().decode(MessageBody.self, from: Data($0.utf8)) }
            switch msg_type {
            case 1:
                if let text = body?.content, !text.isEmpty { return (text, nil) }
            case 2:
                if let link = BiliURLNormalizer.normalize(body?.url), link.scheme == "https",
                   let host = link.host(), host.hasSuffix(".hdslb.com") { return ("[图片]", link) }
                return ("[图片]", nil)
            case 5: return ("[消息已撤回]", nil)
            default: break
            }
            return (body?.title ?? body?.desc ?? "[请在网页版查看此消息]", nil)
        }
    }

    public func fetchConversations(before: Int64? = nil) async throws -> (items: [BiliConversation], next: Int64?) {
        struct Page: Decodable, Sendable {
            struct Row: Decodable, Sendable {
                let talker_id: Int64
                let session_type: Int
                let session_ts: Int64?
                let unread_count: Int?
                let last_msg: WireMessage?
            }
            let session_list: [Row]?
        }
        struct Profile: Decodable, Sendable {
            let mid: Int64
            let face: String?
            let name: String?
        }
        var params = ["session_type":"1", "group_fold":"1", "unfollow_fold":"0", "sort_rule":"1",
                      "build":"0", "mobi_app":"web", "size":"20"]
        if let before { params["end_ts"] = String(before) }
        let page: Page = try await client.requestData(
            urlString: "https://api.vc.bilibili.com/session_svr/v1/session_svr/get_sessions",
            params: params, referer: "https://message.bilibili.com/")
        let all = page.session_list ?? []
        let rows = all.filter { $0.session_type == 1 && $0.talker_id > 0 }
        var names: [Int64: Profile] = [:]
        try Task.checkCancellation()
        if !rows.isEmpty, let profiles: [Profile] = try? await client.requestData(
            urlString: "https://api.vc.bilibili.com/account/v1/user/cards",
            params: ["uids":rows.map { String($0.talker_id) }.joined(separator:","), "build":"0", "mobi_app":"web"],
            referer: "https://message.bilibili.com/") {
            for profile in profiles { names[profile.mid] = profile }
        }
        try Task.checkCancellation()
        let items = rows.map { row in
            let user = names[row.talker_id]
            return BiliConversation(id: row.talker_id, name: user?.name ?? "UID \(row.talker_id)",
                avatarURL: BiliURLNormalizer.normalize(user?.face),
                timestamp: row.last_msg?.timestamp ?? ((row.session_ts ?? 0) / 1_000_000),
                unread: row.unread_count ?? 0, preview: row.last_msg?.display.text ?? "")
        }
        let cursor = all.count >= 20 ? all.last?.session_ts : nil
        return (items, cursor == before ? nil : cursor)
    }

    public func fetchConversation(talker: Int64, before: Int64? = nil) async throws -> [BiliDirectMessage] {
        struct Response: Decodable, Sendable { let messages: [WireMessage]? }
        var params = ["talker_id":String(talker), "session_type":"1", "size":"30",
                      "build":"0", "mobi_app":"web"]
        if let before { params["end_seqno"] = String(before) }
        let response: Response = try await client.requestData(
            urlString: "https://api.vc.bilibili.com/svr_sync/v1/svr_sync/fetch_session_msgs",
            params: params, referer: "https://message.bilibili.com/")
        return (response.messages ?? []).compactMap { raw -> BiliDirectMessage? in
            guard let sequence = raw.msg_seq, let sender = raw.sender_uid else { return nil }
            let output = raw.display
            return BiliDirectMessage(id: sequence, sender: sender, timestamp: raw.timestamp ?? 0,
                                     text: output.text, image: output.image)
        }.sorted { $0.id < $1.id }
    }
}
