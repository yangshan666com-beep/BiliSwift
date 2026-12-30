import Foundation

public struct BiliCommentService: Sendable {
    private let client: BiliAPIClient

    public init(client: BiliAPIClient = .shared) {
        self.client = client
    }

    /// Fetches video or dynamic comments via `/x/v2/reply/wbi/main`.
    public func fetchComments(
        oid: Int64,
        type: Int = 1,
        sortMode: CommentSortMode = .hot,
        nextCursor: Int = 0
    ) async throws -> CommentsPage {
        struct MainReplyResponse: Decodable, Sendable {
            struct Cursor: Decodable, Sendable {
                let all_count: Int?
                let next: Int?
                let is_end: Bool?
            }
            struct Top: Decodable, Sendable {
                let upper: RawReply?
            }
            let cursor: Cursor?
            let top: Top?
            let top_replies: [RawReply]?
            let replies: [RawReply]?
        }

        let payload: MainReplyResponse = try await client.requestData(
            urlString: "https://api.bilibili.com/x/v2/reply/wbi/main",
            params: [
                "oid": String(oid),
                "type": String(type),
                "mode": String(sortMode.rawValue),
                "next": String(nextCursor),
                "plat": "1"
            ],
            useWBI: true
        )

        var pinned: [BiliComment] = []
        if let upperTop = payload.top?.upper {
            pinned.append(upperTop.toComment(isPinned: true))
        }
        if let topList = payload.top_replies {
            for r in topList where !pinned.contains(where: { $0.rpid == r.rpid }) {
                pinned.append(r.toComment(isPinned: true))
            }
        }

        let normalReplies = (payload.replies ?? []).map { $0.toComment(isPinned: false) }
        return CommentsPage(
            totalCount: payload.cursor?.all_count ?? normalReplies.count,
            nextCursor: payload.cursor?.next ?? 0,
            isEnd: payload.cursor?.is_end ?? normalReplies.isEmpty,
            pinnedReplies: pinned,
            replies: normalReplies
        )
    }

    /// Fetches nested sub-replies (楼中楼) for a root comment.
    public func fetchSubReplies(oid: Int64, rootRPID: Int64, page: Int = 1, type: Int = 1) async throws -> [BiliComment] {
        struct SubReplyResponse: Decodable, Sendable {
            let replies: [RawReply]?
        }
        let payload: SubReplyResponse = try await client.requestData(
            urlString: "https://api.bilibili.com/x/v2/reply/reply",
            params: [
                "oid": String(oid),
                "type": String(type),
                "root": String(rootRPID),
                "pn": String(page),
                "ps": "20"
            ]
        )
        return (payload.replies ?? []).map { $0.toComment(isPinned: false) }
    }

    /// Posts a new comment or replies to an existing comment (`POST /x/v2/reply/add`).
    public func postComment(
        oid: Int64,
        message: String,
        type: Int = 1,
        root: Int64? = nil,
        parent: Int64? = nil
    ) async throws -> BiliComment {
        struct AddReplyResponse: Decodable, Sendable {
            let reply: RawReply
        }
        var form: [String: String] = [
            "oid": String(oid),
            "type": String(type),
            "message": message,
            "plat": "1"
        ]
        if let root { form["root"] = String(root) }
        if let parent { form["parent"] = String(parent) }

        let payload: AddReplyResponse = try await client.postForm(
            urlString: "https://api.bilibili.com/x/v2/reply/add",
            form: form
        )
        return payload.reply.toComment(isPinned: false)
    }

    /// Likes or unlikes a comment (`POST /x/v2/reply/action`).
    public func toggleCommentLike(oid: Int64, rpid: Int64, like: Bool, type: Int = 1) async throws {
        let _: BiliEmptyData = try await client.postForm(
            urlString: "https://api.bilibili.com/x/v2/reply/action",
            form: [
                "oid": String(oid),
                "type": String(type),
                "rpid": String(rpid),
                "action": like ? "1" : "0"
            ]
        )
    }
}

private struct RawReply: Decodable, Sendable {
    struct Member: Decodable, Sendable {
        struct LevelInfo: Decodable, Sendable {
            let current_level: Int?
        }
        struct VIP: Decodable, Sendable {
            let vipStatus: Int?
        }
        let mid: String?
        let uname: String?
        let avatar: String?
        let level_info: LevelInfo?
        let is_senior_member: FlexInt?
        let vip: VIP?
    }

    struct Content: Decodable, Sendable {
        let message: String?
    }

    struct ReplyControl: Decodable, Sendable {
        let location: String?
        let is_up_top: Bool?
    }

    let rpid: Int64
    let oid: Int64
    let mid: Int64
    let ctime: Int64
    let like: Int?
    let action: Int?
    let rcount: Int?
    let member: Member?
    let content: Content?
    let replies: [RawReply]?
    let reply_control: ReplyControl?

    func toComment(isPinned: Bool) -> BiliComment {
        BiliComment(
            rpid: rpid,
            oid: oid,
            mid: mid,
            authorName: member?.uname ?? "用户",
            authorAvatarURL: BiliURLNormalizer.normalize(member?.avatar),
            authorLevel: member?.level_info?.current_level ?? -1,
            isSenior: member?.is_senior_member?.value == 1,
            isVIP: (member?.vip?.vipStatus ?? 0) == 1,
            isUPAuthor: reply_control?.is_up_top ?? false,
            isPinned: isPinned,
            message: content?.message ?? "",
            ctime: ctime,
            likeCount: like ?? 0,
            isLiked: (action ?? 0) == 1,
            subReplyCount: rcount ?? 0,
            location: reply_control?.location,
            previewReplies: (replies ?? []).map { $0.toComment(isPinned: false) }
        )
    }
}
