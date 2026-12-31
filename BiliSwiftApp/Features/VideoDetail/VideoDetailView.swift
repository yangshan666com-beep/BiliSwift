import BiliCore
import SwiftUI

/// Full Bilibili Web Video Watch Page for macOS:
/// - Desktop 2-column layout (player and actions on left, introduction or comments on right)
/// - Native AVPlayer + media-synchronized danmaku + Subtitles + Quality/DASH switching
/// - Web Action Bar: 点赞, 投币 (1/2枚), 收藏夹选择, 一键三连, 稍后再看, 分享
/// - AI 视频总结 (timestamp clickable to seek!)
/// - Multi-part (分P) & UGC Season (合集) selector + Related videos + Comments
public struct VideoDetailView: View {
    @Environment(AppStore.self) private var appStore

    public let bvid: String
    public let initialCID: Int64?
    public let initialTitle: String?
    public let initialVideoCard: BiliVideoCard?
    public let preloadedDetail: BiliVideoDetail?
    public let preloadedComments: CommentsPage?
    let heroSession: HeroPlaybackSession?
    private var isEmbeddedInHero: Bool { heroSession != nil }
    public let onSelectRelatedVideo: ((BiliVideoCard) -> Void)?
    public let onOpenUserSpace: ((Int64, String?) -> Void)?

    private enum SectionTab: String, CaseIterable { case overview = "简介", comments = "评论" }
    @State private var section: SectionTab = .overview
    @State private var folded: CGFloat = 0
    @State private var hasReadComments = false
    @State private var detail: BiliVideoDetail?
    @State private var seededComments: CommentsPage?
    @State private var loadedKey: String?
    @State private var activeCID: Int64 = 0
    @State private var playerController: BiliPlayerController
    @State private var tripleStatus = VideoTripleStatus()
    @State private var likeDelta = 0
    // A delayed initial request can still supply unaffected buttons.
    // Only protect fields changed by the user for this video.
    private enum Interaction { case like, coin, favorite, follow }
    @State private var editedFields: Set<Interaction> = []
    @State private var updatingReaction = false
    @State private var aiSummary: AISummaryResult?
    @State private var isLoadingAISummary = false
    @State private var showFullDescription = false
    @State private var showFavSheet = false
    @State private var showCoinDialog = false
    @State private var isLoading = true
    @State private var errorMessage: String?

    init(
        bvid: String,
        initialCID: Int64? = nil,
        initialTitle: String? = nil,
        initialVideoCard: BiliVideoCard? = nil,
        preloadedDetail: BiliVideoDetail? = nil,
        preloadedComments: CommentsPage? = nil,
        heroSession: HeroPlaybackSession? = nil,
        onSelectRelatedVideo: ((BiliVideoCard) -> Void)? = nil,
        onOpenUserSpace: ((Int64, String?) -> Void)? = nil
    ) {
        self.bvid = bvid
        self.initialCID = initialCID
        self.initialTitle = initialTitle
        self.initialVideoCard = initialVideoCard
        self.preloadedDetail = preloadedDetail
        self.preloadedComments = preloadedComments
        self.heroSession = heroSession
        self._playerController = State(initialValue: heroSession?.player ?? BiliPlayerController())
        self.onSelectRelatedVideo = onSelectRelatedVideo
        self.onOpenUserSpace = onOpenUserSpace
        let matchingDetail = preloadedDetail?.view.bvid == bvid ? preloadedDetail : nil
        _detail = State(initialValue: matchingDetail)
        _seededComments = State(initialValue: matchingDetail != nil ? preloadedComments : nil)
        _activeCID = State(initialValue: initialCID ?? matchingDetail?.view.cid ?? 0)
        _isLoading = State(initialValue: matchingDetail == nil)
    }

    public var body: some View {
        Group {
            if isEmbeddedInHero && (isLoading || detail != nil) {
                watchLayout(detail)
            } else if let detail {
                watchLayout(detail).navigationTitle(detail.view.title)
            } else if isLoading {
                ProgressView("正在加载视频详情...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("视频加载失败", systemImage: "play.slash")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("重试") {
                        loadedKey = nil
                        Task { await loadAll() }
                    }
                        .buttonStyle(.glassProminent)
                        .tint(BiliTheme.pink)
                }
            }
        }
        .onChange(of: playerController.isVideoFrameReady) { _, ready in
            if ready, let heroSession { appStore.hero.frameReady(in: heroSession) }
        }
        .task(id: "\(bvid)-\(initialCID ?? 0)-\(heroSession?.preparing == true)") {
            // A hosting view can disappear when AppKit reparents it. Only
            // closing or switching videos should cancel a watch request.
            if let heroSession {
                guard !heroSession.preparing, heroSession.detailTask == nil,
                      appStore.hero.session === heroSession, heroSession.current.bvid == bvid else { return }
                heroSession.detailTask = Task { @MainActor in await loadAll() }
            } else { await loadAll() }
        }
        .onDisappear {
            if !isEmbeddedInHero {
                playerController.teardown()
                loadedKey = nil
            }
        }
        .sheet(isPresented: $showFavSheet) {
            if let aid = detail?.view.aid {
                FavoritePickerSheet(aid: aid) { saved in
                    editedFields.insert(.favorite)
                    tripleStatus.isFavoured = saved
                    BiliVideoPrefetcher.shared.invalidateDetail(bvid)
                }
            }
        }
        .confirmationDialog("为该视频投币", isPresented: $showCoinDialog) {
            Button("投 1 枚硬币（同时点赞）") { Task { await performCoin(count: 1) } }
            Button("投 2 枚硬币（同时点赞）") { Task { await performCoin(count: 2) } }
            Button("取消", role: .cancel) {}
        }
    }

    /// The stage stays in place while either column scrolls. This also keeps
    /// the return geometry valid after reading comments or a long playlist.
    private func watchLayout(_ detail: BiliVideoDetail?) -> some View {
        return GeometryReader { proxy in
            let metrics = WatchLayout(proxy.size)
            let compact = folded * folded * (3 - 2 * folded)
            let ratio = 1 - compact * 0.31
            HStack(alignment: .top, spacing: WatchLayout.gap) {
                VStack(spacing: 8) {
                    BiliVideoPlayerView(
                        controller: playerController,
                        coverURL: initialVideoCard?.coverURL ?? detail?.view.coverURL,
                        heroSession: heroSession,
                        onSelectQuality: { quality, useDASH in
                            guard let detail else { return }
                            playerController.changeQuality(bvid: detail.view.bvid, aid: detail.view.aid,
                                cid: activeCID, quality: quality, dash: useDASH, appStore: appStore)
                        },
                        onSendDanmaku: { text, color, mode in
                            guard let detail else { return }
                            Task { await sendDanmaku(text: text, color: color, mode: mode, aid: detail.view.aid) }
                        }
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .scaleEffect(ratio, anchor: .top)
                    .padding(.bottom, -(1 - ratio) * (metrics.width * 9 / 16 + 118))
                    .layoutPriority(1)
                    .onChange(of: playerController.wantsPlayback) { _, playing in
                        if playing && folded > 0 {
                            withAnimation(BiliMotion.curve(.smooth(duration: 0.27))) { folded = 0 }
                        }
                    }

                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            videoHeaderAndActions(detail)
                            if let detail {
                                aiSummaryCard(detail).transition(.opacity)
                            }
                        }
                        .padding(.horizontal, 4)
                        .padding(.bottom, 14)
                        .animation(BiliMotion.arrival, value: detail != nil)
                    }
                }
                .frame(width: metrics.width, height: max(1, proxy.size.height - WatchLayout.top), alignment: .top)
                .background {
                    PauseScrollArea(enabled: !playerController.wantsPlayback && playerController.isVideoFrameReady &&
                        !playerController.isFullscreen && !playerController.scrubbing &&
                        (heroSession == nil || appStore.hero.phase == .expanded), progress: $folded,
                        height: metrics.width * 9 / 16 + 118)
                }
                VStack(alignment: .leading, spacing: 12) {
                    BiliToolbarSections(label: "视频信息", selection: $section, values: SectionTab.allCases) { $0.rawValue }
                        .padding(.leading, 4)
#if BILI_TEST
                        .onAppear {
                            guard heroSession?.preparing == false else { return }
                            let selection = $section
                            ExperienceCheck.commentsTab = Binding(
                                get: { selection.wrappedValue == .comments },
                                set: { selection.wrappedValue = $0 ? .comments : .overview })
                        }
#endif
                        .onChange(of: section) {
                            if section == .comments { hasReadComments = true }
                            if isEmbeddedInHero { playerController.inlineSurface?.window?.makeFirstResponder(nil) }
                        }
                    // Two persistent scroll views share one horizontal
                    // translation. Their text never crossfades on top of
                    // one another, even if the gesture reverses mid-spring.
                    HStack(alignment: .top, spacing: 0) {
                        overview(detail)
                            .frame(width: metrics.sidebar)
                            .clipped()
                            .allowsHitTesting(section == .overview)
                            .accessibilityHidden(section != .overview)
                        // Keep the second scroll surface and its header mounted
                        // offscreen. A newly inserted AppKit scroll view would
                        // start at the final x while the author is still leaving.
                        ScrollView {
                            if let detail {
                                CommentSectionView(oid: detail.view.aid, commentType: 1,
                                    initialPage: seededComments, onOpenUserSpace: onOpenUserSpace,
                                    loadEnabled: hasReadComments || section == .comments)
                                    .padding(.horizontal, 5).padding(.bottom, 16)
                            }
                        }
                        .frame(width: metrics.sidebar)
                        .clipped()
                        .allowsHitTesting(section == .comments)
                        .disabled(section != .comments)
                        .accessibilityHidden(section != .comments)
                    }
                    .frame(width: metrics.sidebar * 2, alignment: .leading)
                    .geometryGroup()
                    .offset(x: section == .overview ? 0 : -metrics.sidebar)
                    .frame(width: metrics.sidebar, alignment: .leading)
                    .clipped()
                    .animation(BiliMotion.section, value: section)
                }
                .frame(width: metrics.sidebar)
            }
            .padding(.horizontal, WatchLayout.margin)
            .padding(.top, WatchLayout.top)
        }
    }

    private func overview(_ detail: BiliVideoDetail?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ownerCard(detail)
                    .previewArrival((heroSession?.revision ?? 0) > 0 ? 0 : -1)
                // Keep the author and tab controls mounted while only the
                // rows below them switch from reserved slots to live data.
                ZStack(alignment: .topLeading) {
                    if let detail {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            pagesAndSeasonSection(detail)
                                .previewArrival(1)
                            relatedVideosSection(detail)
                        }
                        .transition(.opacity)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Capsule().fill(.quaternary).frame(width: 78, height: 14)
                                .padding(.vertical, 2)
                            ForEach(0..<6, id: \.self) { _ in
                                HStack(alignment: .top, spacing: 10) {
                                    RoundedRectangle(cornerRadius: 8).frame(width: 136, height: 82)
                                    VStack(alignment: .leading, spacing: 8) {
                                        Capsule().frame(height: 10)
                                        Capsule().frame(height: 8).padding(.trailing, 24)
                                        Capsule().frame(width: 60, height: 7)
                                    }.padding(.top, 4)
                                }.foregroundStyle(.quaternary)
                            }
                        }
                        .opacity(0.55)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                    }
                }
                .animation(BiliMotion.arrival, value: detail != nil)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 16)
        }
    }

    private func videoHeaderAndActions(_ detail: BiliVideoDetail?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !isEmbeddedInHero, let detail {
                Text(detail.view.title)
                    .introFont(.title3.bold())
                    .textSelection(.enabled)
    
                HStack(spacing: 14) {
                    Label(BiliFormatters.compactCount(detail.view.stat.view ?? 0), systemImage: "play.rectangle")
                    Label(BiliFormatters.compactCount(detail.view.stat.danmaku ?? 0), systemImage: "text.bubble")
                    if let pub = detail.view.pubdate {
                        Label(BiliFormatters.relativeDate(unixSeconds: pub), systemImage: "clock")
                    }
                    Text(detail.view.bvid)
                        .introFont(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                    Spacer()
                }
                .introFont(.caption)
                .foregroundStyle(.secondary)
    
            }
            BiliTripleActionBar(
                bvid: bvid,
                stat: detail?.view.stat,
                likeDelta: likeDelta,
                status: tripleStatus,
                busy: detail == nil || updatingReaction,
                onLike: {
                    Task { await toggleLike(bvid: bvid) }
                },
                onCoin: {
                    guard appStore.isLoggedIn else {
                        appStore.showLoginSheet = true
                        return
                    }
                    showCoinDialog = true
                },
                onFavorite: {
                    guard appStore.isLoggedIn else {
                        appStore.showLoginSheet = true
                        return
                    }
                    showFavSheet = true
                },
                onTriple: {
                    guard let detail else { return false }
                    return await performTriple(bvid: bvid, aid: detail.view.aid)
                },
                onWatchLater: {
                    Task { await addWatchLater(bvid: bvid) }
                }
            )
            .disabled(detail == nil)

            if let detail, !detail.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(detail.tags) { tag in
                            Text("#\(tag.tag_name)")
                                .introFont(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(BiliTheme.cardBackground, in: Capsule())
                        }
                    }
                }
            }

            // Description + Tags
            if let desc = detail?.view.desc, !desc.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(desc)
                        .introFont(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(showFullDescription ? nil : 3)
                        .textSelection(.enabled)

                    if desc.count > 90 {
                        Button(showFullDescription ? "收起简介" : "展开全部简介") {
                            withAnimation(BiliMotion.curve(.snappy)) { showFullDescription.toggle() }
                        }
                        .introFont(.caption.weight(.medium))
                        .foregroundStyle(BiliTheme.pink)
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BiliTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private func ownerCard(_ detail: BiliVideoDetail?) -> some View {
        let mid = detail?.view.owner.mid ?? initialVideoCard?.ownerMid ?? 0
        let name = detail?.view.owner.name ?? initialVideoCard?.ownerName ?? ""
        return HStack(spacing: 12) {
            Group {
                if let onOpenUserSpace {
                    Button { onOpenUserSpace(mid, name) } label: { ownerLabel(detail, name: name) }
                        .buttonStyle(.plain)
                } else {
                    NavigationLink(value: BiliRoute.space(mid: mid, name: name)) {
                        ownerLabel(detail, name: name)
                    }.buttonStyle(.plain)
                }
            }
            .disabled(mid <= 0)

            Spacer()

            Button {
                Task { await toggleFollow(mid: mid) }
            } label: {
                Text(tripleStatus.isFollowingOwner ? "已关注" : "+ 关注")
                    .introFont(.caption.weight(.semibold))
                    .contentTransition(.opacity)
            }
            .buttonStyle(.glassProminent)
            .tint(tripleStatus.isFollowingOwner ? .gray : BiliTheme.pink)
            .disabled(detail == nil || mid <= 0)
        }
        .padding(12)
        .background(BiliTheme.cardBackground.opacity(0.82), in: RoundedRectangle(cornerRadius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(BiliMotion.arrival, value: detail != nil)
        .animation(BiliMotion.arrival, value: tripleStatus.isFollowingOwner)
    }

    private func ownerLabel(_ detail: BiliVideoDetail?, name: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            // Keep one clip and one 44-point layout slot through the image
            // crossfade. The incoming and outgoing layers must share the mask.
            Circle().fill(.quaternary)
                .frame(width: 44, height: 44)
                .overlay {
                    BiliAsyncImage(url: detail?.view.owner.avatarURL ?? initialVideoCard?.ownerFaceURL,
                                   preset: .avatar, fadeOnLoad: true) { Color.clear }
                }
                .compositingGroup()
                .clipShape(Circle())
                .fixedSize()

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(name).introFont(.subheadline.bold()).foregroundStyle(.primary)
                        .lineLimit(1).contentTransition(.opacity)
                    if let card = detail?.card?.card, let level = card.level_info?.current_level,
                       (0...7).contains(level) {
                        LevelBadge(level: level, senior: card.is_senior_member?.value == 1)
                    }
                }
                if let fans = detail?.card?.follower {
                    Text("\(BiliFormatters.compactCount(fans)) 粉丝")
                        .introFont(.caption)
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }
                if let sign = detail?.card?.card?.sign, !sign.isEmpty {
                    Text(sign)
                        .introFont(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .transition(.opacity)
                }
            }
            .frame(minHeight: 50 * InterfacePreferences.shared.fontScale, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private func pagesAndSeasonSection(_ detail: BiliVideoDetail) -> some View {
        if let pages = detail.view.pages, pages.count > 1 {
            EpisodeBrowser(title: "分 P 选集", items: pages, selection: activeCID, height: 215) { page, _, selected in
                Button { switchPart(cid: page.cid, detail: detail) } label: {
                    EpisodeLabel(number: "P\(page.page)", title: page.part.isEmpty ? page.displayTitle : page.part,
                                 selected: selected, enabled: page.cid > 0, info: BiliFormatters.duration(page.duration))
                }
                .buttonStyle(.plain)
                .disabled(page.cid <= 0)
            }
        }

        if let season = detail.view.ugc_season, let episodes = season.sections?.flatMap(\.episodes), !episodes.isEmpty {
            let current = episodes.first { $0.bvid == detail.view.bvid && $0.cid == activeCID }
                ?? episodes.first { $0.bvid == detail.view.bvid }
            EpisodeBrowser(title: "合集 · \(season.title)", items: episodes, selection: current?.id, height: 230) { ep, index, selected in
                let label = EpisodeLabel(number: "\(index + 1)", title: ep.title, selected: selected, enabled: !ep.bvid.isEmpty)
                Group {
                    if ep.bvid == detail.view.bvid {
                        Button { switchPart(cid: ep.cid, detail: detail) } label: { label }
                    } else if let onSelectRelatedVideo {
                        Button {
                            onSelectRelatedVideo(BiliVideoCard(
                                aid: ep.aid, bvid: ep.bvid, cid: ep.cid, title: ep.title,
                                coverURL: nil, duration: 0, ownerMid: detail.view.owner.mid,
                                ownerName: detail.view.owner.name, ownerFaceURL: detail.view.owner.avatarURL))
                        } label: { label }
                    } else {
                        NavigationLink(value: BiliRoute.video(bvid: ep.bvid, cid: ep.cid, title: ep.title)) { label }
                    }
                }
                .buttonStyle(.plain)
                .disabled(ep.bvid.isEmpty)
            }
        }
    }

    private func aiSummaryCard(_ detail: BiliVideoDetail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("AI 视频总结", systemImage: "sparkles")
                    .introFont(.subheadline.bold())
                    .foregroundStyle(BiliTheme.pink)
                Spacer()
                if aiSummary == nil && !isLoadingAISummary {
                    Button("生成总结") {
                        Task { await loadAISummary(detail: detail) }
                    }
                    .introFont(.caption.weight(.semibold))
                    .buttonStyle(.glass)
                } else if isLoadingAISummary {
                    ProgressView().controlSize(.small)
                }
            }

            if let aiSummary {
                if aiSummary.isAvailable {
                    if !aiSummary.summary.isEmpty {
                        Text(aiSummary.summary)
                            .introFont(.subheadline)
                            .foregroundStyle(.primary)
                    }
                    ForEach(aiSummary.outline) { section in
                        VStack(alignment: .leading, spacing: 4) {
                            Button {
                                playerController.seek(to: Double(section.timestamp))
                            } label: {
                                HStack(spacing: 6) {
                                    Text(BiliFormatters.duration(section.timestamp))
                                        .introFont(.caption2.monospacedDigit().bold())
                                        .foregroundStyle(BiliTheme.pink)
                                    Text(section.title)
                                        .introFont(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                }
                            }
                            .buttonStyle(.plain)

                            ForEach(section.parts) { part in
                                Button {
                                    playerController.seek(to: Double(part.timestamp))
                                } label: {
                                    HStack(alignment: .top, spacing: 6) {
                                        Text(BiliFormatters.duration(part.timestamp))
                                            .introFont(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                        Text(part.content)
                                            .introFont(.caption)
                                            .foregroundStyle(.secondary)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.top, 4)
                    }
                } else {
                    HStack {
                        Text(appStore.isLoggedIn ? "该视频暂无 AI 总结。" : "登录账号后即可生成 B 站 AI 视频总结。")
                            .introFont(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if !appStore.isLoggedIn {
                            Button("去登录") {
                                appStore.showLoginSheet = true
                            }
                            .introFont(.caption.weight(.semibold))
                            .buttonStyle(.glass)
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(BiliTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14))
    }

    private func relatedVideosSection(_ detail: BiliVideoDetail) -> some View {
        let rule = InterfacePreferences.shared.recommendations
        let visible = detail.related.lazy.filter { rule.allows($0) }.prefix(15)
        return VStack(alignment: .leading, spacing: 10) {
            Text("相关推荐")
                .introFont(.headline)
            if visible.isEmpty, !detail.related.isEmpty {
                Text("已按内容设置过滤相关推荐").introFont(.callout).foregroundStyle(.secondary)
            }
            LazyVStack(spacing: 10) {
                ForEach(Array(visible).enumerated(), id: \.element.id) { i, item in
                    RelatedCard(item: item, select: onSelectRelatedVideo)
                        .previewArrival(i + 2)
                }
            }
        }
    }

    private func loadAll() async {
        guard !Task.isCancelled else { return }
        let key = "\(bvid)-\(initialCID ?? 0)"
        guard loadedKey != key else { return }
        loadedKey = key
        errorMessage = nil
        aiSummary = nil
        if detail == nil {
            isLoading = true
        }
        defer {
            if Task.isCancelled && detail == nil { loadedKey = nil }
            else { isLoading = false }
        }
        let visit = heroSession?.restoring
        let resume = visit.flatMap { $0.position > 0.05 ? $0.position : nil }
        let early = (initialVideoCard?.aid ?? 0) > 0 && (initialCID ?? 0) > 0
        if early, let card = initialVideoCard, let initialCID, heroSession?.launchedCID != initialCID {
            playerController.playVideo(bvid: card.bvid, aid: card.aid, cid: initialCID,
                quality: appStore.defaultQuality.rawValue, preferDASH: appStore.preferDASHPlayback, appStore: appStore, resumeTime: resume, autoplay: visit?.playing ?? true)
        }
        do {
            let fetched: BiliVideoDetail
            if let existing = detail, existing.view.bvid == bvid {
                fetched = existing
            } else if let pre = preloadedDetail, pre.view.bvid == bvid {
                fetched = pre
                detail = pre
                if let preComments = preloadedComments, seededComments == nil {
                    seededComments = preComments
                }
            } else if let cached = BiliVideoPrefetcher.shared.cachedBundle(for: bvid, aid: initialVideoCard?.aid ?? 0) {
                fetched = cached.detail
                detail = cached.detail
                if let c = cached.comments, seededComments == nil {
                    seededComments = c
                }
            } else if let prefetched = await BiliVideoPrefetcher.shared.detailFetchTask(bvid: bvid, appStore: appStore).value {
                guard !Task.isCancelled else { return }
                fetched = prefetched
                detail = prefetched
                if seededComments == nil {
                    seededComments = BiliVideoPrefetcher.shared.cachedComments(for: prefetched.view.aid)
                }
            } else {
                let loaded = try await appStore.videoService.fetchVideoDetail(bvid: bvid)
                guard !Task.isCancelled else { return }
                fetched = loaded
                detail = loaded
            }

            guard !Task.isCancelled else { return }
            let cid = initialCID.flatMap { $0 > 0 ? $0 : nil } ?? fetched.view.cid
            activeCID = cid
            if isEmbeddedInHero { appStore.hero.updateTitle(detail: fetched.view) }
            if !early, heroSession?.launchedCID != cid {
                playerController.playVideo(
                    bvid: fetched.view.bvid, aid: fetched.view.aid, cid: cid,
                    quality: appStore.defaultQuality.rawValue, preferDASH: appStore.preferDASHPlayback, appStore: appStore, resumeTime: resume, autoplay: visit?.playing ?? true)
            }
            if appStore.isLoggedIn {
                let status = await appStore.videoService.fetchTripleStatus(
                    bvid: fetched.view.bvid, aid: fetched.view.aid, isFollowingOwner: fetched.card?.following ?? false)
                guard !Task.isCancelled else { return }
                if !editedFields.contains(.like) { tripleStatus.isLiked = status.isLiked }
                if !editedFields.contains(.coin) { tripleStatus.coinCount = status.coinCount }
                if !editedFields.contains(.favorite) { tripleStatus.isFavoured = status.isFavoured }
                if !editedFields.contains(.follow) { tripleStatus.isFollowingOwner = status.isFollowingOwner }
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            playerController.stopCurrentItem()
            errorMessage = error.localizedDescription
        }
    }

    private func switchPart(cid: Int64, detail: BiliVideoDetail) {
        guard cid > 0, activeCID != cid else { return }
        if let session = heroSession, let onSelectRelatedVideo {
            let v = detail.view
            onSelectRelatedVideo(BiliVideoCard(aid: v.aid, bvid: v.bvid, cid: cid, title: v.title,
                coverURL: session.current.coverURL, duration: session.current.duration,
                ownerMid: v.owner.mid, ownerName: v.owner.name, ownerFaceURL: v.owner.avatarURL))
            return
        }
        activeCID = cid
        aiSummary = nil
        playerController.playVideo(
            bvid: detail.view.bvid, aid: detail.view.aid, cid: cid,
            quality: playerController.currentQuality, preferDASH: appStore.preferDASHPlayback, appStore: appStore)
    }

    private func loadAISummary(detail: BiliVideoDetail) async {
        let cid = activeCID
        isLoadingAISummary = true
        defer { isLoadingAISummary = false }
        do {
            let summary = try await appStore.videoService.fetchAISummary(
                bvid: detail.view.bvid,
                cid: activeCID,
                upMid: detail.view.owner.mid
            )
            if activeCID == cid { aiSummary = summary }
        } catch {
            guard activeCID == cid else { return }
            aiSummary = AISummaryResult(summary: "", outline: [], isAvailable: false)
        }
    }

    private func sendDanmaku(text: String, color: UInt32, mode: DanmakuMode, aid: Int64) async {
        guard appStore.isLoggedIn else {
            appStore.showLoginSheet = true
            return
        }
        let sentCID = activeCID
        let progressMs = Int(playerController.clock.currentTime * 1000)
        do {
            try await appStore.danmakuService.sendDanmaku(
                aid: aid,
                cid: activeCID,
                message: text,
                progressMilliseconds: progressMs,
                colorRGB: color,
                mode: mode
            )
            let localItem = DanmakuItem(
                id: "local-\(UUID().uuidString)",
                timeSeconds: playerController.clock.currentTime + 0.1,
                mode: mode,
                colorRGB: color,
                content: text,
                isSelfSent: true
            )
            playerController.appendSentDanmaku(localItem, cid: sentCID)
            appStore.showToast("弹幕发送成功")
        } catch {
            appStore.showToast(error.localizedDescription)
        }
    }

    private func toggleLike(bvid: String) async {
        guard appStore.isLoggedIn else { appStore.showLoginSheet = true; return }
        guard !updatingReaction else { return }
        updatingReaction = true
        editedFields.insert(.like)
        defer { updatingReaction = false }
        let target = !tripleStatus.isLiked
        let change = target ? 1 : -1
        tripleStatus.isLiked = target
        likeDelta += change
        do {
            try await appStore.videoService.toggleLike(bvid: bvid, like: target)
            BiliVideoPrefetcher.shared.invalidateDetail(bvid)
            appStore.showToast(target ? "点赞成功" : "已取消点赞")
        } catch {
            let server = try? await appStore.videoService.isLiked(bvid: bvid)
            tripleStatus.isLiked = server ?? !target
            if tripleStatus.isLiked != target { likeDelta -= change }
            if server != target { appStore.showToast(error.localizedDescription) }
        }
    }

    private func performCoin(count: Int) async {
        guard !updatingReaction else { return }
        updatingReaction = true
        defer { updatingReaction = false }
        do {
            try await appStore.videoService.giveCoins(bvid: bvid, count: count)
            editedFields.formUnion([.like, .coin])
            tripleStatus.coinCount = min(2, tripleStatus.coinCount + count)
            if !tripleStatus.isLiked { likeDelta += 1 }
            tripleStatus.isLiked = true
            BiliVideoPrefetcher.shared.invalidateDetail(bvid)
            appStore.showToast("投币成功（\(count) 枚）")
        } catch {
            appStore.showToast(error.localizedDescription)
        }
    }

    private func performTriple(bvid: String, aid: Int64) async -> Bool {
        guard appStore.isLoggedIn else { appStore.showLoginSheet = true; return false }
        guard !updatingReaction else { return false }
        updatingReaction = true
        defer { updatingReaction = false }
        do {
            let res = try await appStore.videoService.tripleAction(bvid: bvid)
            var acknowledged = tripleStatus
            if res.like { acknowledged.isLiked = true }
            if res.coin { acknowledged.coinCount = max(acknowledged.coinCount, 1) }
            if res.fav { acknowledged.isFavoured = true }
            var refreshed = await appStore.videoService.fetchTripleStatus(
                bvid: bvid, aid: aid, isFollowingOwner: tripleStatus.isFollowingOwner, fallback: acknowledged)
            // A successful write may precede the read endpoint's cached state.
            if res.like { refreshed.isLiked = true }
            if res.coin { refreshed.coinCount = max(refreshed.coinCount, acknowledged.coinCount) }
            if res.fav { refreshed.isFavoured = true }
            editedFields.formUnion([.like, .coin, .favorite])
            if refreshed.isLiked != tripleStatus.isLiked { likeDelta += refreshed.isLiked ? 1 : -1 }
            BiliVideoPrefetcher.shared.invalidateDetail(bvid)
            tripleStatus.isLiked = refreshed.isLiked
            tripleStatus.coinCount = refreshed.coinCount
            tripleStatus.isFavoured = refreshed.isFavoured
            let complete = refreshed.isLiked && refreshed.coinCount > 0 && refreshed.isFavoured
            appStore.showToast(complete ? "一键三连成功！" : "未全部完成，请查看点赞、投币和收藏状态")
            return complete
        } catch {
            appStore.showToast(error.localizedDescription)
            return false
        }
    }

    private func addWatchLater(bvid: String) async { await appStore.saveLater(bvid) }

    private func toggleFollow(mid: Int64) async {
        guard appStore.isLoggedIn else { appStore.showLoginSheet = true; return }
        let target = !tripleStatus.isFollowingOwner
        do {
            try await appStore.videoService.setFollow(mid: mid, follow: target)
            editedFields.insert(.follow)
            tripleStatus.isFollowingOwner = target
            appStore.showToast(target ? "关注成功" : "已取消关注")
        } catch {
            appStore.showToast(error.localizedDescription)
        }
    }
}

private struct FavoritePickerSheet: View {
    @Environment(AppStore.self) private var appStore
    @Environment(\.dismiss) private var dismiss

    let aid: Int64
    let onSaved: (Bool) -> Void

    @State private var folders: [FavFolder] = []
    @State private var selectedIDs: Set<Int64> = []
    @State private var isLoading = true
    @State private var originalIDs: Set<Int64> = []
    @State private var saving = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            List(folders) { folder in
                Button {
                    if selectedIDs.contains(folder.id) {
                        selectedIDs.remove(folder.id)
                    } else {
                        selectedIDs.insert(folder.id)
                    }
                } label: {
                    HStack {
                        Image(systemName: selectedIDs.contains(folder.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selectedIDs.contains(folder.id) ? BiliTheme.pink : .secondary)
                        VStack(alignment: .leading) {
                            Text(folder.title)
                            Text("\(folder.mediaCount) 个内容").introFont(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            .overlay {
                if isLoading { ProgressView() }
                else if let errorText {
                    VStack {
                        Text(errorText).multilineTextAlignment(.center)
                        Button("重新载入") { Task { await load() } }
                    }
                    .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                } else if folders.isEmpty { Text("当前账号没有可用收藏夹") }
            }
            .navigationTitle("选择收藏夹")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确定") {
                        saving = true
                        Task {
                            defer { saving = false }
                            do {
                                try await appStore.videoService.dealFavorite(
                                    aid: aid, addMediaIDs: Array(selectedIDs.subtracting(originalIDs)),
                                    removeMediaIDs: Array(originalIDs.subtracting(selectedIDs)))
                                appStore.showToast("收藏夹已更新")
                                onSaved(!selectedIDs.isEmpty)
                                dismiss()
                            } catch {
                                errorText = error.localizedDescription
                            }
                        }
                    }
                    .disabled(isLoading || saving || originalIDs == selectedIDs || errorText != nil)
                }
            }
        }
        .frame(width: 360, height: 420)
        .disabled(saving)
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        guard let mid = appStore.currentUser?.mid else { errorText = "请先登录"; return }
        do {
            folders = try await appStore.spaceService.fetchCreatedFavFolders(mid: mid, resourceAID: aid)
            originalIDs = Set(folders.filter(\.containsResource).map(\.id))
            selectedIDs = originalIDs
        } catch {
            errorText = error.localizedDescription
        }
    }
}

private struct RelatedCard: View {
    @Environment(AppStore.self) private var store
    let item: BiliVideoCard
    let select: ((BiliVideoCard) -> Void)?
    @State private var hover = false

    var body: some View {
        Group {
            if let select {
                Button { select(item) } label: { relatedRowContent(item).contentShape(Rectangle()) }
            } else {
                NavigationLink(value: BiliRoute.video(bvid: item.bvid, cid: item.cid > 0 ? item.cid : nil, title: item.title)) {
                    relatedRowContent(item)
                }
            }
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topLeading) {
            if hover && !item.bvid.isEmpty {
                SaveForLaterButton(video: item)
                    .scaleEffect(0.82, anchor: .topTrailing)
                    .frame(width: 131, alignment: .trailing).padding(.top, 5)
                    .transition(.opacity)
            }
        }
#if BILI_TEST
        .background {
            HeroAnchor { view in
                ExperienceCheck.relatedProbes[ObjectIdentifier(view)] = (view, $hover)
            }.allowsHitTesting(false)
        }
#endif
        .onHover { inside in
            hover = inside
            if inside { BiliVideoPrefetcher.shared.scheduleHoverPrefetch(video: item, appStore: store) }
            else { BiliVideoPrefetcher.shared.cancelHoverPrefetch(bvid: item.bvid) }
        }
        .onDisappear {
            if hover { BiliVideoPrefetcher.shared.cancelHoverPrefetch(bvid: item.bvid) }
            hover = false
        }
        .animation(BiliMotion.curve(.interactiveSpring(response: 0.26, dampingFraction: 0.9)), value: hover)
    }
    private func relatedRowContent(_ item: BiliVideoCard) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                BiliAsyncImage(url: item.coverURL, preset: .card, fadeOnLoad: true)
                    .frame(width: 136, height: 82)
                    .overlay {
                        if hover {
                            CardPlayBadge(pressed: false).scaleEffect(0.77)
                                .transition(.opacity.combined(with: .scale(scale: 0.8)))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                Text(BiliFormatters.duration(item.duration))
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 3))
                    .padding(4)
            }
            .scaleEffect(hover ? 1.028 : 1)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .introFont(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Text(item.ownerName)
                    .introFont(.caption2)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Label(BiliFormatters.compactCount(item.viewCount), systemImage: "play.rectangle")
                    Label(BiliFormatters.compactCount(item.danmakuCount), systemImage: "text.bubble")
                }
                .introFont(.caption2)
                .foregroundStyle(.tertiary)
                .labelStyle(CompactIconLabelStyle())
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Loading & Actions

}
