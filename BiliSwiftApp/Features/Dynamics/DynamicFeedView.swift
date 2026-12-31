import BiliCore
import SwiftUI

/// Bilibili Web Dynamic Feed (`动态`): followed UP avatar strip, type filters, video/image/repost/live cards.
public struct DynamicFeedView: View {
    @Environment(AppStore.self) private var appStore

    @State private var filter: DynamicFeedFilter = .all
    @State private var portalUPs: [DynamicPortalUP] = []
    @State private var selectedUPMid: Int64? = nil
    @State private var items: [BiliDynamicItem] = []
    @State private var nextOffset: String?
    @State private var hasMore = false
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var likedIDs: Set<String> = []

    public init() {}

    public var body: some View {
        Group {
            if !appStore.isLoggedIn {
                ContentUnavailableView {
                    Label("登录后查看关注动态", systemImage: "sparkles.rectangle.stack")
                } description: {
                    Text("扫码登录你的 Bilibili 账号，即可同步关注 UP 主的最新投稿与动态。")
                } actions: {
                    Button("扫码登录") {
                        appStore.showLoginSheet = true
                    }
                    .buttonStyle(.glassProminent)
                    .tint(BiliTheme.pink)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if !portalUPs.isEmpty {
                            portalBar
                        }

                        if let errorMessage, items.isEmpty {
                            ContentUnavailableView("动态加载失败", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                                .padding(.top, 40)
                        } else {
                            LazyVStack(spacing: 14) {
                                ForEach(appStore.pageActions.matches(items) { $0.authorName + $0.text }) { item in
                                    dynamicCard(item)
                                        .onAppear {
                                            if item.id == items.last?.id && hasMore {
                                                Task { await loadMore() }
                                            }
                                        }
                                }
                            }
                            .padding(.horizontal, 16)
                        }

                        if isLoading {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding()
                        }
                    }
                    .padding(.vertical, 10)
                    .frame(maxWidth: 780)
                    .frame(maxWidth: .infinity)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
        }
        .background(BiliTheme.groupedBackground)
        .navigationTitle("动态")
        .toolbar {
            if appStore.isLoggedIn {
                ToolbarItem(placement: .principal) {
                    BiliToolbarSections(label: "动态类型", selection: $filter, values: DynamicFeedFilter.allCases) { $0.title }
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        .pageRefresh(filter.title) {
            if appStore.isLoggedIn { await loadInitial() }
            else { await appStore.refreshAccountState() }
        }
        .task(id: "\(appStore.isLoggedIn)-\(filter.rawValue)-\(selectedUPMid ?? 0)") {
            guard appStore.isLoggedIn else { return }
            await loadInitial()
        }
    }

    private var portalBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                Button {
                    selectedUPMid = nil
                } label: {
                    VStack(spacing: 4) {
                        ZStack {
                            Circle()
                                .fill(selectedUPMid == nil ? BiliTheme.pink.opacity(0.18) : BiliTheme.cardBackground)
                                .frame(width: 48, height: 48)
                            Image(systemName: "person.2.fill")
                                .foregroundStyle(selectedUPMid == nil ? BiliTheme.pink : .secondary)
                        }
                        Text("全部动态")
                            .biliFont(.caption2)
                            .foregroundStyle(selectedUPMid == nil ? BiliTheme.pink : .secondary)
                    }
                }
                .buttonStyle(.plain)

                ForEach(portalUPs.prefix(20)) { up in
                    let isSelected = selectedUPMid == up.mid
                    Button {
                        selectedUPMid = isSelected ? nil : up.mid
                    } label: {
                        VStack(spacing: 4) {
                            ZStack(alignment: .topTrailing) {
                                BiliAsyncImage(url: up.avatarURL, preset: .avatar)
                                    .frame(width: 48, height: 48)
                                    .clipShape(Circle())
                                    .overlay(
                                        Circle()
                                            .stroke(isSelected ? BiliTheme.pink : .clear, lineWidth: 2.5)
                                    )
                                if up.hasUpdate {
                                    Circle()
                                        .fill(BiliTheme.pink)
                                        .frame(width: 10, height: 10)
                                        .overlay(Circle().strokeBorder(.white, lineWidth: 1))
                                }
                            }
                            Text(up.name)
                                .biliFont(.caption2)
                                .lineLimit(1)
                                .frame(width: 56)
                                .foregroundStyle(isSelected ? BiliTheme.pink : .primary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func dynamicCard(_ item: BiliDynamicItem) -> some View {
        let isLiked = likedIDs.contains(item.id) || item.isLiked
        return VStack(alignment: .leading, spacing: 10) {
            // Author Header
            HStack(spacing: 10) {
                NavigationLink(value: BiliRoute.space(mid: item.authorMid, name: item.authorName)) {
                    BiliAsyncImage(url: item.authorAvatarURL, preset: .avatar)
                        .frame(width: 40, height: 40)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.authorName)
                        .biliFont(.subheadline.bold())
                    Text("\(item.pubTimeText) \(item.pubActionText)")
                        .biliFont(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            DynamicPostBody(item: item, showAuthor: false)

            // Footer stats
            HStack(spacing: 24) {
                Label(BiliFormatters.compactCount(item.forwardCount), systemImage: "arrowshape.turn.up.right")
                Label(BiliFormatters.compactCount(item.commentCount), systemImage: "bubble.right")
                Button {
                    Task { await toggleLike(item: item, currentlyLiked: isLiked) }
                } label: {
                    Label(
                        BiliFormatters.compactCount(item.likeCount + (isLiked && !item.isLiked ? 1 : 0)),
                        systemImage: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup"
                    )
                    .foregroundStyle(isLiked ? BiliTheme.pink : .secondary)
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .biliFont(.caption)
            .foregroundStyle(.secondary)
            .padding(.top, 2)
        }
        .padding(14)
        .background(BiliTheme.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }



    private func loadInitial() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            if portalUPs.isEmpty {
                portalUPs = (try? await appStore.dynamicService.fetchPortalUPs()) ?? []
            }
            let page = try await appStore.dynamicService.fetchFeed(filter: filter, hostMid: selectedUPMid)
            items = page.items
            nextOffset = page.nextOffset
            hasMore = page.hasMore
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard !isLoading, hasMore, let offset = nextOffset else { return }
        isLoading = true
        defer { isLoading = false }
        if let page = try? await appStore.dynamicService.fetchFeed(filter: filter, hostMid: selectedUPMid, offset: offset) {
            let existing = Set(items.map(\.id))
            items.append(contentsOf: page.items.filter { !existing.contains($0.id) })
            nextOffset = page.nextOffset
            hasMore = page.hasMore
        }
    }

    private func toggleLike(item: BiliDynamicItem, currentlyLiked: Bool) async {
        let target = !currentlyLiked
        if target { likedIDs.insert(item.id) } else { likedIDs.remove(item.id) }
        do {
            try await appStore.dynamicService.toggleLike(dynamicID: item.id, like: target)
        } catch {
            appStore.showToast(error.localizedDescription)
        }
    }
}


/// Use a bounded value hierarchy rather than copying a few fields from the
/// original. Each post owns its own author, attachment links and identity.
struct DynamicPostBody: View {
    let item: BiliDynamicItem
    let showAuthor: Bool
    var depth = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showAuthor {
                HStack(spacing: 9) {
                    NavigationLink(value: BiliRoute.space(mid: item.authorMid, name: item.authorName)) {
                        HStack(spacing: 8) {
                            BiliAsyncImage(url: item.authorAvatarURL, preset: .avatar)
                                .frame(width: 30, height: 30).clipShape(Circle())
                            Text(item.authorName).biliFont(.headline).foregroundStyle(BiliTheme.pink)
                        }
                    }.buttonStyle(.plain).disabled(item.authorMid <= 0)
                    Text(item.pubTimeText).biliFont(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if let url = URL(string: "https://t.bilibili.com/\(item.id)") {
                        Link(destination: url) { Image(systemName: "arrow.up.right") }.help("在网页查看动态")
                    }
                }
            }
            if !item.text.isEmpty {
                Text(item.text).biliFont(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if !item.imageURLs.isEmpty {
                let count = min(3, item.imageURLs.count)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: count), spacing: 7) {
                    ForEach(Array(item.imageURLs.enumerated()), id: \.offset) { _, url in
                        Link(destination: url) {
                            BiliAspectImage(url: url, aspectRatio: count == 1 ? 1.65 : 1, cornerRadius: 10)
                        }.buttonStyle(.plain).help("查看原图")
                    }
                }.frame(maxWidth: 640)
            }
            if let video = item.video { archiveAttachmentView(video) }
            if let live = item.live {
                NavigationLink(value: BiliRoute.liveRoomID(roomID: live.roomID, title: live.title)) {
                    HStack {
                        BiliAsyncImage(url: live.coverURL).frame(width: 120, height: 70)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                        Label(live.title, systemImage: live.isLive ? "dot.radiowaves.left.and.right" : "tv")
                        Text(live.isLive ? "直播中" : "未开播").foregroundStyle(.secondary)
                    }
                }.buttonStyle(.plain)
            }
            switch item.repost {
            case .post(let original):
                VStack(alignment: .leading, spacing: 9) {
                    Label("转发", systemImage: "arrowshape.turn.up.right").biliFont(.caption).foregroundStyle(.secondary)
                    if depth < 4 {
                        DynamicPostBody(item: original, showAuthor: true, depth: depth + 1)
                    } else if let url = URL(string: "https://t.bilibili.com/\(original.id)") {
                        Link("查看完整转发", destination: url)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
#if BILI_ACCOUNT_TEST
                .onAppear { AccountSmoke.seen.insert("repost rendered") }
#endif
            case .unavailable(let why):
                Label(why, systemImage: "eye.slash").biliFont(.subheadline).foregroundStyle(.secondary).padding(12)
            case nil:
                if item.text.isEmpty && item.imageURLs.isEmpty && item.video == nil && item.live == nil,
                   let url = URL(string: "https://t.bilibili.com/\(item.id)") {
                    Link("在哔哩哔哩查看完整内容", destination: url)
                }
            }
        }
    }

    private func archiveAttachmentView(_ video: BiliDynamicItem.ArchiveAttachment) -> some View {
        WatchLink(bvid: video.bvid, title: video.title, cover: video.coverURL) {
            HStack(spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    BiliAsyncImage(url: video.coverURL)
                        .frame(width: 156, height: 94)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    if !video.durationText.isEmpty {
                        Text(video.durationText)
                            .biliFont(.caption2.monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 4))
                            .padding(5)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(video.title)
                        .biliFont(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    HStack(spacing: 10) {
                        Label(video.playText, systemImage: "play.rectangle")
                        Label(video.danmakuText, systemImage: "text.bubble")
                    }
                    .biliFont(.caption2)
                    .foregroundStyle(.secondary)
                    .labelStyle(CompactIconLabelStyle())
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(BiliTheme.groupedBackground, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}
