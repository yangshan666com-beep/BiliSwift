import BiliCore
import SwiftUI

/// UP Host Space page (`UP主空间`): banner, profile, relation stats, follow button, sorted videos & dynamics.
public struct UserSpaceView: View {
    enum SpaceTab: String, CaseIterable, Identifiable {
        case videos = "视频"
        case dynamics = "动态"
        var id: String { rawValue }
    }

    enum VideoSort: String, CaseIterable, Identifiable {
        case pubdate = "pubdate"
        case click = "click"
        case stow = "stow"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .pubdate: return "最新发布"
            case .click: return "最多播放"
            case .stow: return "最多收藏"
            }
        }
    }

    @Environment(\.browsingTab) private var browsingTab
    @Environment(AppStore.self) private var appStore

    public let mid: Int64
    public let initialName: String?

    @State private var info: UserSpaceInfo?
    @State private var stat: UserRelationStat?
    @State private var isFollowed = false
    @State private var selectedTab: SpaceTab = .videos
    @State private var videoSort: VideoSort = .pubdate
    @State private var videos: [BiliVideoCard] = []
    @State private var dynamics: [BiliDynamicItem] = []
    @State private var page = 1
    @State private var dynamicOffset: String?
    @State private var isLoading = false

    @State private var profileError: String?
    @State private var contentError: String?
    @State private var following = false
    @State private var generation = 0
    @State private var canLoadMore = true
    @State private var busyProfile = false
    @State private var appeared = false
    private var isMine: Bool { appStore.isLoggedIn && appStore.currentUser?.mid == mid }
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: 208 * InterfacePreferences.shared.fontScale, maximum: 330), spacing: 14)]
    }

    public init(mid: Int64, initialName: String? = nil) {
        self.mid = mid
        self.initialName = initialName
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerBanner
#if BILI_ACCOUNT_TEST
                    .onChange(of: info?.mid, initial: true) { _, id in
                        if id == mid { AccountSmoke.seen.insert("space") }
                    }
                    .onChange(of: videos.isEmpty, initial: true) { _, empty in
                        if !empty { AccountSmoke.seen.insert("posts") }
                    }
#endif
                if let profileError {
                    HStack {
                        Label(profileError, systemImage: "person.crop.circle.badge.exclamationmark")
                        Button("重试") { Task { await loadHeader() } }.disabled(busyProfile)
                        if let url = URL(string: "https://space.bilibili.com/\(mid)") {
                            Link("在网页中打开", destination: url)
                        }
                    }.foregroundStyle(.secondary).padding(.horizontal)
                }

                HStack(spacing: 12) {
                    BiliToolbarSections(label: "空间标签", selection: $selectedTab, values: SpaceTab.allCases) { $0.rawValue }
                        .fixedSize()
                    Spacer(minLength: 4)
                    if selectedTab == .videos {
                        Picker("排序", selection: $videoSort) {
                            ForEach(VideoSort.allCases) { sort in
                                Text(sort.title).tag(sort)
                            }
                        }.pickerStyle(.menu).labelsHidden().fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                Group {
                if selectedTab == .videos {

                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach((browsingTab == nil ? videos : appStore.pageActions.matches(videos) { $0.title + $0.ownerName }).enumerated(), id: \.element.id) { index, video in
                            VideoCardView(video: video)
                                .equatable()
                                .previewArrival(index)
                                .onAppear {
                                    if canLoadMore && video.id == videos.last?.id {
                                        Task { await loadContent(append: true) }
                                    }
                                }
                        }
                    }
                    .padding(.horizontal, 20)
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(browsingTab == nil ? dynamics : appStore.pageActions.matches(dynamics) { $0.text + $0.authorName }) { dyn in
                            DynamicPostBody(item: dyn, showAuthor: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20))
                        }
                    }
                    .padding(.horizontal, 20)
                }

                }
                .id(selectedTab)
                .transition(.move(edge: selectedTab == .videos ? .leading : .trailing).combined(with: .opacity))
                .animation(BiliMotion.arrival, value: videos.isEmpty && dynamics.isEmpty)
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding()
                } else if let contentError {
                    VStack(spacing: 10) {
                        Text(contentError).foregroundStyle(.secondary)
                        Button("重新加载") { Task { await loadContent(append: !videos.isEmpty || !dynamics.isEmpty) } }
                    }.frame(maxWidth: .infinity).padding()
                } else if selectedTab == .videos ? videos.isEmpty : dynamics.isEmpty {
                    ContentUnavailableView(selectedTab == .videos ? "暂无投稿" : "暂无动态",
                                           systemImage: selectedTab == .videos ? "play.rectangle" : "rectangle.stack")
                } else if canLoadMore {
                    Button("加载更多") { Task { await loadContent(append: true) } }.buttonStyle(.glass)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 24)
            .animation(BiliMotion.arrival, value: selectedTab)
            .opacity(appeared ? 1 : 0).offset(y: appeared ? 0 : 10)
            .onAppear { withAnimation(BiliMotion.arrival) { appeared = true } }
            .onDisappear { appeared = false }
        }
        .background(BiliTheme.ambientCanvas)
        .background(alignment: .top) { BiliTheme.pink.opacity(0.06) }
        .navigationTitle(info?.name ?? initialName ?? "UP主空间")
        .scrollEdgeEffectStyle(.soft, for: .top)
        .pageRefresh(selectedTab == .videos ? "投稿" : "动态") {
            async let header: Void = loadHeader()
            await loadContent()
            await header
        }
        .task(id: "\(mid)-\(appStore.currentUser?.mid ?? 0)") { await loadHeader() }
        .task(id: "\(mid)-\(selectedTab.rawValue)-\(videoSort.rawValue)-\(appStore.currentUser?.mid ?? 0)") {
            await loadContent()
        }
    }

    private var headerBanner: some View {
        VStack(alignment: .leading, spacing: 0) {
            ProfileCover(url: info?.topPhotoURL ?? (isMine ? appStore.profile?.topPhotoURL : nil))
            HStack(alignment: .top, spacing: 14) {
                BiliAsyncImage(url: info?.avatarURL ?? (isMine ? appStore.currentUser?.avatarURL : nil), preset: .avatar, fadeOnLoad: true)
                    .frame(width: 76, height: 76)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(BiliTheme.cardBackground, lineWidth: 1.5))
                    .offset(y: -4)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(info?.name ?? initialName ?? "UP主")
                            .biliFont(.title3.bold())
                        if let level = info?.level, (0...7).contains(level) { LevelBadge(level: level, senior: info?.isSenior == true) }
                        if info?.isLive == true, let roomID = info?.liveRoomID {
                            NavigationLink(value: BiliRoute.liveRoomID(roomID: roomID, title: info?.liveTitle)) {
                                Text("直播中")
                                    .biliFont(.caption2.bold())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(BiliTheme.pink, in: Capsule())
                            }
                        }
                    }

                    if let stat {
                        HStack(spacing: 16) {
                            Label("关注 \(stat.following)", systemImage: "person.badge.plus")
                            Label("粉丝 \(BiliFormatters.compactCount(stat.follower))", systemImage: "person.2")
                        }.biliFont(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    }

                    if let sign = info?.sign, !sign.isEmpty {
                        Text(sign)
                            .biliFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer()

                if !isMine, info != nil {
                    Button {
                        Task { await toggleFollow() }
                    } label: {
                        Text(isFollowed ? "已关注" : "+ 关注")
                            .biliFont(.caption.weight(.semibold))
                    }
                    .buttonStyle(.glassProminent)
                    .tint(isFollowed ? .gray : BiliTheme.pink)
                    .disabled(following || busyProfile)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
            .padding(.top, -42)
        }
        .padding(.horizontal, 20).padding(.top, 16)
        .animation(BiliMotion.arrival, value: info?.mid)
    }

    private func loadHeader() async {
        if isMine, let profile = appStore.profile, profile.mid == mid { info = profile }
        busyProfile = true
        profileError = nil
        defer { busyProfile = false }
        async let counts = try? appStore.spaceService.fetchUserRelationStat(mid: mid)
        do {
            let result = try await appStore.spaceService.fetchUserSpaceInfo(mid: mid)
            guard !Task.isCancelled else { return }
            info = result
            isFollowed = result.isFollowed
            if isMine { appStore.profile = result }
        } catch {
            if !Task.isCancelled { profileError = error.localizedDescription }
        }
        if let result = await counts, !Task.isCancelled { stat = result }
    }

    private func loadContent(append: Bool = false) async {
        if append && (isLoading || !canLoadMore) { return }
        generation &+= 1
        let ticket = generation
        isLoading = true
        contentError = nil
        if !append {
            videos = []
            dynamics = []
            dynamicOffset = nil
            page = 0
            canLoadMore = true
        }
        defer { if generation == ticket { isLoading = false } }
        do {
            if selectedTab == .videos {
                let next = try await appStore.spaceService.fetchSpaceVideos(mid: mid, page: page + 1, order: videoSort.rawValue)
                guard generation == ticket, !Task.isCancelled else { return }
                var seen = Set(videos.map(\.id))
                let fresh = next.filter { seen.insert($0.id).inserted }
                videos += fresh
                page += 1
                canLoadMore = next.count == 30 && !fresh.isEmpty
            } else {
                let result = try await appStore.dynamicService.fetchSpaceDynamics(hostMid: mid, offset: dynamicOffset)
                guard generation == ticket, !Task.isCancelled else { return }
                var seen = Set(dynamics.map(\.id))
                let fresh = result.items.filter { seen.insert($0.id).inserted }
                dynamics += fresh
                canLoadMore = result.hasMore && result.nextOffset != dynamicOffset && result.nextOffset?.isEmpty == false
                dynamicOffset = result.nextOffset
            }
        } catch {
            if generation == ticket, !Task.isCancelled { contentError = error.localizedDescription }
        }
    }

    private func toggleFollow() async {
        guard appStore.isLoggedIn else { appStore.showLoginSheet = true; return }
        guard !isMine, !following else { return }
        following = true
        defer { following = false }
        let target = !isFollowed
        do {
            try await appStore.videoService.setFollow(mid: mid, follow: target)
            isFollowed = target
            appStore.showToast(target ? "关注成功" : "已取消关注")
        } catch {
            appStore.showToast(error.localizedDescription)
        }
    }
}
