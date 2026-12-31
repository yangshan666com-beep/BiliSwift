import BiliCore
import SwiftUI

/// Full Bilibili Web Search Hub: 热搜榜, 搜索历史, 联想建议, 多分类 (视频/番剧/影视/直播/UP主/专栏), 排序与时长筛选.
public struct SearchHubView: View {
    @Environment(AppStore.self) private var appStore

    @State private var query = ""
    @State private var submittedQuery = ""
    @State private var hotItems: [HotSearchItem] = []
    @State private var suggestions: [String] = []

    @State private var selectedType: BiliSearchType = .video
    @State private var selectedOrder: BiliSearchOrder = .totalrank
    @State private var selectedDuration: BiliSearchDuration = .all

    @State private var videoResults: [BiliVideoCard] = []
    @State private var userResults: [SearchUserItem] = []
    @State private var bangumiResults: [SearchBangumiItem] = []
    @State private var liveResults: [BiliLiveRoom] = []
    @State private var articleResults: [SearchArticleItem] = []

    @State private var searchRevision = 0
    @State private var isSearching = false
    @State private var errorMessage: String?

    private let videoColumns = Array(
        repeating: GridItem(.flexible(), spacing: 14),
        count: 4
    )

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if submittedQuery.isEmpty {
                    discoveryLanding
                } else {
                    searchResultsBody
                }
            }
            .padding(16)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .background(BiliTheme.ambientCanvas)
        .navigationTitle("搜索")
        .searchable(text: $query, prompt: "搜索视频、BV号、UP主、番剧或直播...")
        .searchSuggestions {
            ForEach(suggestions, id: \.self) { tip in
                Button {
                    triggerSearch(tip)
                } label: {
                    Label(tip, systemImage: "magnifyingglass")
                }
            }
        }
        .onSubmit(of: .search) {
            triggerSearch(query)
        }
        .pageRefresh {
            if submittedQuery.isEmpty {
                do { hotItems = try await appStore.searchService.fetchHotSearch() }
                catch { appStore.showToast(error.localizedDescription) }
            } else { searchRevision &+= 1 }
        }
        .task(id: query) {
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            suggestions = []
            guard !term.isEmpty else {
                submittedQuery = ""
                searchRevision &+= 1
                isSearching = false
                return
            }
            guard term != submittedQuery else { return }
            do {
                try await Task.sleep(for: .milliseconds(180))
                let matches = try await appStore.searchService.fetchSuggestions(term: term)
                try Task.checkCancellation()
                var seen = Set<String>()
                suggestions = matches.filter { seen.insert($0).inserted }
            } catch { return }
        }
        .task(id: searchRevision) { await performSearch(revision: searchRevision) }
        .onChange(of: appStore.externalSearchTrigger) { _, incoming in
            if let incoming, !incoming.isEmpty {
                triggerSearch(incoming)
                appStore.externalSearchTrigger = nil
            }
        }
        .task {
            if let incoming = appStore.externalSearchTrigger, !incoming.isEmpty {
                triggerSearch(incoming)
                appStore.externalSearchTrigger = nil
            }
            if hotItems.isEmpty {
                hotItems = (try? await appStore.searchService.fetchHotSearch()) ?? []
            }
        }
    }

    private var discoveryLanding: some View {
        VStack(alignment: .leading, spacing: 22) {
            if !appStore.searchHistory.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("搜索历史").biliFont(.headline)
                        Spacer()
                        Button("清空", role: .destructive) {
                            appStore.clearSearchHistory()
                        }
                        .biliFont(.caption)
                    }

                    FlowLayout(spacing: 8) {
                        ForEach(appStore.searchHistory, id: \.self) { hist in
                            Button {
                                triggerSearch(hist)
                            } label: {
                                Text(hist)
                                    .biliFont(.caption)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                            }
                            .buttonStyle(BiliPillChipStyle(isSelected: false))
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Label("Bilibili 热搜", systemImage: "flame.fill")
                    .biliFont(.headline)
                    .foregroundStyle(BiliTheme.pink)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 360), spacing: 10)], spacing: 8) {
                    ForEach(hotItems) { item in
                        Button {
                            triggerSearch(item.keyword)
                        } label: {
                            HStack(spacing: 10) {
                                Text("\(item.position)")
                                    .biliFont(.caption.bold().monospacedDigit())
                                    .foregroundStyle(item.position <= 3 ? BiliTheme.pink : .secondary)
                                    .frame(width: 22)
                                Text(item.showName)
                                    .biliFont(.subheadline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(BiliTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var searchResultsBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Search Category Tabs
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(BiliSearchType.allCases) { type in
                        Button {
                            selectedType = type
                            searchRevision &+= 1
                        } label: {
                            Text(type.title)
                                .biliFont(.caption.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(BiliPillChipStyle(isSelected: selectedType == type))
                    }
                }
            }

            // Video Sort & Duration Filters
            if selectedType == .video {
                HStack(spacing: 10) {
                    Menu {
                        ForEach(BiliSearchOrder.allCases) { order in
                            Button(order.title) {
                                selectedOrder = order
                                searchRevision &+= 1
                            }
                        }
                    } label: {
                        Label(selectedOrder.title, systemImage: "arrow.up.arrow.down")
                            .biliFont(.caption)
                    }
                    .buttonStyle(.glass)

                    Menu {
                        ForEach(BiliSearchDuration.allCases) { dur in
                            Button(dur.title) {
                                selectedDuration = dur
                                searchRevision &+= 1
                            }
                        }
                    } label: {
                        Label(selectedDuration.title, systemImage: "clock")
                            .biliFont(.caption)
                    }
                    .buttonStyle(.glass)
                    Spacer()
                }
            }

            if isSearching {
                ProgressView("正在搜索「\(submittedQuery)」...")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 50)
            } else if let errorMessage {
                ContentUnavailableView("搜索出错", systemImage: "magnifyingglass", description: Text(errorMessage))
            } else if currentResultCount == 0 {
                ContentUnavailableView.search(text: submittedQuery)
            } else {
                switch selectedType {
                case .video:
                    LazyVGrid(columns: videoColumns, spacing: 18) {
                        ForEach((videoResults).enumerated(), id: \.element.id) { index, video in
                            VideoCardView(video: video)
                                .equatable()
                                .previewArrival(index)
                        }
                    }
                case .user:
                    LazyVStack(spacing: 10) {
                        ForEach(userResults) { user in
                            NavigationLink(value: BiliRoute.space(mid: user.mid, name: user.uname)) {
                                HStack(spacing: 12) {
                                    BiliAsyncImage(url: user.avatarURL, preset: .avatar)
                                        .frame(width: 52, height: 52)
                                        .clipShape(Circle())
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(user.uname).biliFont(.headline).foregroundStyle(.primary)
                                            if (0...7).contains(user.level) { LevelBadge(level: user.level, senior: user.isSenior) }
                                        }
                                        Text("\(BiliFormatters.compactCount(user.fans)) 粉丝 · \(user.videos) 投稿")
                                            .biliFont(.caption)
                                            .foregroundStyle(.secondary)
                                        if !user.sign.isEmpty {
                                            Text(user.sign)
                                                .biliFont(.caption)
                                                .foregroundStyle(.tertiary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                }
                                .padding(12)
                                .background(BiliTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                case .bangumi, .movie:
                    LazyVStack(spacing: 12) {
                        ForEach(bangumiResults.enumerated(), id: \.element.id) { index, item in
                            NavigationLink(value: BiliRoute.bangumi(seasonID: item.seasonID, title: item.title)) {
                                HStack(spacing: 12) {
                                    BiliAsyncImage(url: item.coverURL, preset: .poster)
                                        .frame(width: 84, height: 112)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(item.title).biliFont(.headline).foregroundStyle(.primary)
                                        Text("\(item.areas) · \(item.styles)")
                                            .biliFont(.caption).foregroundStyle(.secondary)
                                        if let score = item.score, score > 0 {
                                            Text(String(format: "%.1f 分", score))
                                                .biliFont(.caption.bold()).foregroundStyle(BiliTheme.gold)
                                        }
                                        Text(item.desc).biliFont(.caption).foregroundStyle(.tertiary).lineLimit(2)
                                    }
                                    Spacer()
                                }
                                .padding(10)
                                .background(BiliTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14))
                            }
                            .buttonStyle(.plain)
                            .previewArrival(index)
                        }
                    }
                case .live:
                    LazyVGrid(columns: videoColumns, spacing: 14) {
                        ForEach(liveResults) { room in
                            NavigationLink(value: BiliRoute.live(room: room)) {
                                VStack(alignment: .leading, spacing: 6) {
                                    BiliAspectImage(url: room.coverURL, aspectRatio: 16 / 10, cornerRadius: 10)
                                    Text(room.title).biliFont(.subheadline.weight(.medium)).lineLimit(1)
                                    Text("\(room.uname) · \(room.onlineText)").biliFont(.caption).foregroundStyle(.secondary)
                                }
                                .padding(8)
                                .background(BiliTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                case .article:
                    LazyVStack(spacing: 10) {
                        ForEach(articleResults) { art in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(art.title).biliFont(.headline)
                                if !art.desc.isEmpty {
                                    Text(art.desc).biliFont(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                                HStack(spacing: 12) {
                                    Text(art.categoryName)
                                    Label(BiliFormatters.compactCount(art.viewCount), systemImage: "eye")
                                    Label(BiliFormatters.compactCount(art.likeCount), systemImage: "hand.thumbsup")
                                }
                                .biliFont(.caption2)
                                .foregroundStyle(.tertiary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(BiliTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
            }
        }
    }

    private var currentResultCount: Int {
        switch selectedType {
        case .video: videoResults.count
        case .user: userResults.count
        case .bangumi, .movie: bangumiResults.count
        case .live: liveResults.count
        case .article: articleResults.count
        }
    }

    private func triggerSearch(_ term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        query = trimmed
        if Self.videoID(in: trimmed) != nil { selectedType = .video }
        suggestions = []
        submittedQuery = trimmed
        appStore.addSearchHistory(trimmed)
        searchRevision &+= 1
    }

    private static func videoID(in text: String) -> String? {
        guard let match = text.firstMatch(of: /(?:^|\/video\/)(BV[0-9A-Za-z]{10})(?:$|[\/?#])/) else { return nil }
        return String(match.1)
    }

    private func performSearch(revision: Int) async {
        let keyword = submittedQuery
        guard !keyword.isEmpty else { return }
        isSearching = true
        errorMessage = nil
        defer { if revision == searchRevision { isSearching = false } }
        func current() -> Bool { !Task.isCancelled && revision == searchRevision && submittedQuery == keyword }
        let service = appStore.searchService
        do {
            switch selectedType {
            case .video:
                let result: [BiliVideoCard]
                if let id = Self.videoID(in: keyword) {
                    guard let detail = await BiliVideoPrefetcher.shared.detailFetchTask(bvid: id, appStore: appStore).value else {
                        if current() { errorMessage = "暂时无法读取这个 BV 号，请检查后重试" }
                        return
                    }
                    let v = detail.view
                    result = [BiliVideoCard(aid: v.aid, bvid: v.bvid, cid: v.cid, title: v.title,
                                            coverURL: v.coverURL, duration: v.duration, ownerMid: v.owner.mid,
                                            ownerName: v.owner.name, ownerFaceURL: v.owner.avatarURL,
                                            viewCount: v.stat.view ?? 0, danmakuCount: v.stat.danmaku ?? 0,
                                            likeCount: v.stat.like ?? 0, pubDate: v.pubdate ?? 0)]
                } else {
                    result = try await service.searchVideos(keyword: keyword, page: 1, order: selectedOrder, duration: selectedDuration)
                }
                if current() { videoResults = result }
            case .user:
                let result = try await service.searchUsers(keyword: keyword)
                if current() { userResults = result }
            case .bangumi, .movie:
                let result = try await service.searchBangumi(keyword: keyword, type: selectedType)
                if current() { bangumiResults = result }
            case .live:
                let result = try await service.searchLiveRooms(keyword: keyword)
                if current() { liveResults = result }
            case .article:
                let result = try await service.searchArticles(keyword: keyword)
                if current() { articleResults = result }
            }
        } catch {
            if current() { errorMessage = error.localizedDescription }
        }
    }
}

/// Lightweight SwiftUI `Layout` for wrapping search history chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 400
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: maxWidth, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX {
                x = bounds.minX
                y += lineHeight + spacing
                lineHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
