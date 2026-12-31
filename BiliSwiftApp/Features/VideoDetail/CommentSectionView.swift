import BiliCore
import SwiftUI

/// Full Bilibili Web comment section: hot/latest toggle, pinned UP comments, comment composer,
/// like action, and expandable sub-reply drawer (楼中楼).
public struct CommentSectionView: View {
    @Environment(AppStore.self) private var appStore

    public let oid: Int64
    public let commentType: Int
    public let initialPage: CommentsPage?
    private let loadEnabled: Bool
    public let onOpenUserSpace: ((Int64, String?) -> Void)?

    @State private var sortMode: CommentSortMode = .hot
    @State private var totalCount = 0
    @State private var pinned: [BiliComment] = []
    @State private var comments: [BiliComment] = []
    @State private var nextCursor = 0
    @State private var isEnd = false
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var seededOID: Int64?

    @State private var newCommentText = ""
    @State private var isPosting = false
    @State private var likedRPIDs: Set<Int64> = []

    @State private var activeSubReplyRoot: BiliComment?

    public init(
        oid: Int64,
        commentType: Int = 1,
        initialPage: CommentsPage? = nil,
        onOpenUserSpace: ((Int64, String?) -> Void)? = nil,
        loadEnabled: Bool = true
    ) {
        self.loadEnabled = loadEnabled
        self.oid = oid
        self.commentType = commentType
        self.initialPage = initialPage
        self.onOpenUserSpace = onOpenUserSpace
        if loadEnabled, let initialPage {
            _totalCount = State(initialValue: initialPage.totalCount)
            _pinned = State(initialValue: initialPage.pinnedReplies)
            _comments = State(initialValue: initialPage.replies)
            _nextCursor = State(initialValue: initialPage.nextCursor)
            _isEnd = State(initialValue: initialPage.isEnd)
            _seededOID = State(initialValue: oid)
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header & Sort Mode
            HStack {
                Text("评论")
                    .commentFont(.title3.bold())
                Text("\(BiliFormatters.compactCount(totalCount))")
                    .commentFont(.subheadline)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())

                Spacer()

                Picker("排序", selection: $sortMode) {
                    ForEach(CommentSortMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 130)
            }

            // Comment Composer
            HStack(spacing: 10) {
                TextField("发一条友善的评论...", text: $newCommentText, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(BiliTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))

                Button {
                    Task { await postRootComment() }
                } label: {
                    if isPosting {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("发布")
                    }
                }
                .buttonStyle(.glassProminent)
                .tint(BiliTheme.pink)
                .disabled(newCommentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isPosting)
            }

            if let errorMessage, comments.isEmpty {
                Text(errorMessage)
                    .commentFont(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            }

            // Pinned + Normal comments
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(pinned) { comment in
                    commentRow(comment)
                    Divider()
                }
                ForEach(comments) { comment in
                    commentRow(comment)
                        .onAppear {
                            if comment.id == comments.last?.id && !isEnd {
                                Task { await loadMore() }
                            }
                        }
                    Divider()
                }
            }

            if isLoading {
                ProgressView("加载评论中...")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
        }
        .task(id: "\(oid)-\(sortMode.rawValue)-\(loadEnabled)") {
            guard loadEnabled else { return }
            if sortMode == .hot && seededOID == oid {
                return
            }
            seededOID = nil
            if sortMode == .hot, commentType == 1,
               let page = await BiliVideoPrefetcher.shared.commentsFetchTask(aid: oid, appStore: appStore).value {
                guard !Task.isCancelled else { return }
                withAnimation(BiliMotion.arrival) {
                    totalCount = page.totalCount
                    pinned = page.pinnedReplies
                    comments = page.replies
                }
                nextCursor = page.nextCursor
                isEnd = page.isEnd
                seededOID = oid
            } else if !Task.isCancelled {
                await loadInitial()
            }
        }
        .onChange(of: initialPage?.totalCount) { _, _ in
            if loadEnabled, sortMode == .hot, comments.isEmpty, let initialPage {
                withAnimation(BiliMotion.curve(.easeOut(duration: 0.24))) {
                    totalCount = initialPage.totalCount
                    pinned = initialPage.pinnedReplies
                    comments = initialPage.replies
                    nextCursor = initialPage.nextCursor
                    isEnd = initialPage.isEnd
                    seededOID = oid
                }
            }
        }
        .sheet(item: $activeSubReplyRoot) { root in
            SubReplySheet(oid: oid, commentType: commentType, rootComment: root)
        }
    }

    private func commentRow(_ comment: BiliComment) -> some View {
        let liked = likedRPIDs.contains(comment.rpid) || comment.isLiked
        return HStack(alignment: .top, spacing: 10) {
            Group {
                if let onOpenUserSpace {
                    Button {
                        onOpenUserSpace(comment.mid, comment.authorName)
                    } label: {
                        BiliAsyncImage(url: comment.authorAvatarURL, preset: .avatar, fadeOnLoad: true)
                            .frame(width: 34, height: 34)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                } else {
                    NavigationLink(value: BiliRoute.space(mid: comment.mid, name: comment.authorName)) {
                        BiliAsyncImage(url: comment.authorAvatarURL, preset: .avatar, fadeOnLoad: true)
                            .frame(width: 34, height: 34)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(comment.authorName)
                        .commentFont(.subheadline.weight(.semibold))
                        .foregroundStyle(comment.isVIP ? BiliTheme.pink : .primary)

                    if (0...7).contains(comment.authorLevel) { LevelBadge(level: comment.authorLevel, senior: comment.isSenior) }

                    if comment.isPinned {
                        Text("置顶")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(BiliTheme.pink)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(BiliTheme.pink, lineWidth: 0.8))
                    }

                    Spacer()

                    Text(BiliFormatters.relativeDate(unixSeconds: comment.ctime))
                        .commentFont(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Text(comment.message)
                    .commentFont(.subheadline)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)

                HStack(spacing: 14) {
                    Button {
                        Task { await toggleLike(comment: comment, currentlyLiked: liked) }
                    } label: {
                        Label(
                            BiliFormatters.compactCount(comment.likeCount + (liked && !comment.isLiked ? 1 : 0)),
                            systemImage: liked ? "hand.thumbsup.fill" : "hand.thumbsup"
                        )
                        .commentFont(.caption)
                        .foregroundStyle(liked ? BiliTheme.pink : .secondary)
                    }
                    .buttonStyle(.plain)

                    Button {
                        activeSubReplyRoot = comment
                    } label: {
                        Label(
                            comment.subReplyCount > 0 ? "\(comment.subReplyCount) 条回复" : "回复",
                            systemImage: "bubble.right"
                        )
                        .commentFont(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)

                    if let location = comment.location, !location.isEmpty {
                        Text(location)
                            .commentFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }

                // Preview sub-replies (楼中楼预览)
                if !comment.previewReplies.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(comment.previewReplies.prefix(3)) { sub in
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                if (0...7).contains(sub.authorLevel) { LevelBadge(level: sub.authorLevel, senior: sub.isSenior) }
                                Text("\(Text(sub.authorName).fontWeight(.semibold).foregroundStyle(BiliTheme.pink))：\(sub.message)")
                                    .commentFont(.caption).lineLimit(2)
                            }
                        }
                        if comment.subReplyCount > comment.previewReplies.count {
                            Button("查看全部 \(comment.subReplyCount) 条回复") {
                                activeSubReplyRoot = comment
                            }
                            .commentFont(.caption.weight(.medium))
                            .foregroundStyle(BiliTheme.pink)
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(BiliTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private func loadInitial() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let page = try await appStore.commentService.fetchComments(
                oid: oid,
                type: commentType,
                sortMode: sortMode,
                nextCursor: 0
            )
            guard !Task.isCancelled else { return }
            withAnimation(BiliMotion.curve(.easeOut(duration: 0.18))) {
                totalCount = page.totalCount
                pinned = page.pinnedReplies
                comments = page.replies
                nextCursor = page.nextCursor
                isEnd = page.isEnd
            }
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard !isLoading, !isEnd else { return }
        isLoading = true
        defer { isLoading = false }
        if let page = try? await appStore.commentService.fetchComments(
            oid: oid,
            type: commentType,
            sortMode: sortMode,
            nextCursor: nextCursor
        ) {
            let existing = Set(comments.map(\.rpid))
            comments.append(contentsOf: page.replies.filter { !existing.contains($0.rpid) })
            nextCursor = page.nextCursor
            isEnd = page.isEnd
        }
    }

    private func postRootComment() async {
        guard appStore.isLoggedIn else {
            appStore.showLoginSheet = true
            return
        }
        let text = newCommentText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isPosting = true
        defer { isPosting = false }
        do {
            let created = try await appStore.commentService.postComment(oid: oid, message: text, type: commentType)
            comments.insert(created, at: 0)
            totalCount += 1
            newCommentText = ""
            appStore.showToast("评论发布成功")
        } catch {
            appStore.showToast(error.localizedDescription)
        }
    }

    private func toggleLike(comment: BiliComment, currentlyLiked: Bool) async {
        guard appStore.isLoggedIn else {
            appStore.showLoginSheet = true
            return
        }
        let target = !currentlyLiked
        if target {
            likedRPIDs.insert(comment.rpid)
        } else {
            likedRPIDs.remove(comment.rpid)
        }
        do {
            try await appStore.commentService.toggleCommentLike(
                oid: oid,
                rpid: comment.rpid,
                like: target,
                type: commentType
            )
        } catch {
            appStore.showToast(error.localizedDescription)
        }
    }
}

private struct SubReplySheet: View {
    @Environment(AppStore.self) private var appStore
    @Environment(\.dismiss) private var dismiss

    let oid: Int64
    let commentType: Int
    let rootComment: BiliComment

    @State private var subReplies: [BiliComment] = []
    @State private var isLoading = false
    @State private var replyText = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                List {
                    Section("主评论") {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(rootComment.authorName).commentFont(.headline)
                                if (0...7).contains(rootComment.authorLevel) { LevelBadge(level: rootComment.authorLevel, senior: rootComment.isSenior) }
                            }
                            Text(rootComment.message).commentFont(.subheadline)
                        }
                    }

                    Section("全部回复 (\(subReplies.count))") {
                        if isLoading && subReplies.isEmpty {
                            ProgressView()
                        } else {
                            ForEach(subReplies) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(item.authorName).commentFont(.subheadline.weight(.semibold))
                                        if (0...7).contains(item.authorLevel) { LevelBadge(level: item.authorLevel, senior: item.isSenior) }
                                        Spacer()
                                        Text(BiliFormatters.relativeDate(unixSeconds: item.ctime))
                                            .commentFont(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                    Text(item.message).commentFont(.subheadline)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("回复 @\(rootComment.authorName)...", text: $replyText)
                        .textFieldStyle(.roundedBorder)
                    Button("发送") {
                        Task { await sendSubReply() }
                    }
                    .buttonStyle(.glassProminent)
                    .tint(BiliTheme.pink)
                    .disabled(replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(12)
            }
            .navigationTitle("评论详情")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .frame(width: 480, height: 540)
        .task {
            isLoading = true
            defer { isLoading = false }
            subReplies = (try? await appStore.commentService.fetchSubReplies(
                oid: oid,
                rootRPID: rootComment.rpid,
                type: commentType
            )) ?? rootComment.previewReplies
        }
    }

    private func sendSubReply() async {
        guard appStore.isLoggedIn else {
            appStore.showLoginSheet = true
            return
        }
        let msg = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msg.isEmpty else { return }
        do {
            let posted = try await appStore.commentService.postComment(
                oid: oid,
                message: msg,
                type: commentType,
                root: rootComment.rpid,
                parent: rootComment.rpid
            )
            subReplies.append(posted)
            replyText = ""
            appStore.showToast("回复成功")
        } catch {
            appStore.showToast(error.localizedDescription)
        }
    }
}
