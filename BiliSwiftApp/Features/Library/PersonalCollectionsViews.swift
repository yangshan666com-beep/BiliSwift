import BiliCore
import SwiftUI

private struct LibraryLayoutPicker: View {
    @Binding var asGrid: Bool
    var body: some View {
        Picker("显示方式", selection: $asGrid) {
            Label("封面", systemImage: "square.grid.2x2").tag(true)
            Label("列表", systemImage: "list.bullet").tag(false)
        }.labelsHidden().pickerStyle(.segmented).help("切换封面与列表")
    }
}

// MARK: - History (观看历史)

public struct HistoryView: View {
    @Environment(AppStore.self) private var appStore

    @State private var items: [HistoryItem] = []
    @State private var cursorMax: Int64 = 0
    @State private var cursorViewAt: Int64 = 0
    @State private var cursorBusiness = ""
    @State private var hasMore = false
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var confirmClear = false
    @AppStorage("library.historyGrid") private var asGrid = true

    public init() {}

    public var body: some View {
        Group {
            if !appStore.isLoggedIn {
                loginRequiredPlaceholder("登录查看网页端观看历史")
            } else if asGrid {
                ScrollView {
                    LazyVGrid(columns: collectionColumns, spacing: 18) {
                        ForEach(items) { item in
                            VStack(alignment: .leading, spacing: 7) {
                                let card = BiliVideoCard(aid: item.oid, bvid: item.bvid, cid: item.cid,
                                    title: item.title, coverURL: item.coverURL, duration: item.duration,
                                    ownerMid: item.authorMid, ownerName: item.authorName,
                                    rcmdReason: item.progress == -1 ? "已看完" : "看到 \(BiliFormatters.duration(item.progress))")
                                VideoCardView(video: card).equatable().disabled(item.bvid.isEmpty)
                                ProgressView(value: item.progressRatio)
                                    .progressViewStyle(.linear).tint(BiliTheme.pink).padding(.horizontal, 8)
                                HStack {
                                    Text(BiliFormatters.relativeDate(unixSeconds: item.viewAt))
                                        .biliFont(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("删除", systemImage: "trash", role: .destructive) {
                                        Task { await delete(item) }
                                    }.buttonStyle(.borderless).labelStyle(.iconOnly).help("删除此条记录")
                                }.padding(.horizontal, 8)
                            }
                        }
                        if hasMore {
                            Button("载入更多记录") { Task { await loadMore() } }
                                .disabled(isLoading)
                                .frame(maxWidth: .infinity, minHeight: 100)
                                .task(id: cursorMax) { await loadMore() }
                        }
                    }.padding(20).padding(.bottom, 58)
                }.scrollEdgeEffectStyle(.soft, for: .top)
            } else {
                List {
                    ForEach(items) { item in
                        WatchLink(bvid: item.bvid, cid: item.cid, title: item.title, cover: item.coverURL) {
                            HStack(spacing: 12) {
                                ZStack(alignment: .bottomLeading) {
                                    BiliAsyncImage(url: item.coverURL, preset: .card)
                                        .frame(width: 132, height: 80)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))

                                    GeometryReader { geo in
                                        Rectangle()
                                            .fill(BiliTheme.pink)
                                            .frame(width: geo.size.width * item.progressRatio, height: 3)
                                    }
                                    .frame(width: 132, height: 3)
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title)
                                        .biliFont(.subheadline.weight(.medium))
                                        .lineLimit(2)
                                    Text(item.authorName)
                                        .biliFont(.caption)
                                        .foregroundStyle(.secondary)
                                    HStack(spacing: 8) {
                                        Text(item.progress == -1 ? "已看完" : "看到 \(BiliFormatters.duration(item.progress))")
                                            .foregroundStyle(BiliTheme.pink)
                                        Text(BiliFormatters.relativeDate(unixSeconds: item.viewAt))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .biliFont(.caption2)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                        .disabled(item.bvid.isEmpty)
                        .swipeActions {
                            Button("删除", role: .destructive) {
                                Task { await delete(item) }
                            }
                        }
                        .onAppear {
                            if item.id == items.last?.id && hasMore {
                                Task { await loadMore() }
                            }
                        }
                    }

                    if isLoading {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .navigationTitle("观看历史")
        .toolbar {
            if appStore.isLoggedIn && !items.isEmpty {
                ToolbarItem { LibraryLayoutPicker(asGrid: $asGrid) }
                ToolbarItem(placement: .destructiveAction) {
                    Button("清空") { confirmClear = true }
                }
            }
        }
        .confirmationDialog("确定清空全部观看历史吗？", isPresented: $confirmClear) {
            Button("清空全部历史", role: .destructive) {
                Task {
                    do {
                        try await appStore.spaceService.clearHistory()
                        items.removeAll()
                        hasMore = false
                        appStore.showToast("已清空历史记录")
                    } catch { appStore.showToast(error.localizedDescription) }
                }
            }
        }
        .overlay {
            if appStore.isLoggedIn && items.isEmpty {
                CollectionState(loading: isLoading, error: loadError, title: "暂无观看历史") { await loadInitial() }
            }
        }
        .pageRefresh { await loadInitial() }
        .task(id: appStore.currentUser?.mid) {
            items.removeAll()
            if appStore.isLoggedIn { await loadInitial() }
        }
    }

    private func loadInitial() async {
        isLoading = true
        defer { isLoading = false }
        loadError = nil
        do {
            let page = try await appStore.spaceService.fetchHistory()
            try Task.checkCancellation()
            items = page.items
            cursorMax = page.max
            cursorViewAt = page.viewAt
            cursorBusiness = page.business
            hasMore = page.hasMore
        } catch {
            loadError = error.localizedDescription
            if !items.isEmpty { appStore.showToast(error.localizedDescription) }
        }
    }

    private func loadMore() async {
        guard !isLoading, hasMore else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await appStore.spaceService.fetchHistory(max: cursorMax, viewAt: cursorViewAt, business: cursorBusiness)
            try Task.checkCancellation()
            let existing = Set(items.map(\.id))
            items.append(contentsOf: page.items.filter { !existing.contains($0.id) })
            cursorMax = page.max
            cursorViewAt = page.viewAt
            cursorBusiness = page.business
            hasMore = page.hasMore
        } catch { appStore.showToast(error.localizedDescription) }
    }

    private func delete(_ item: HistoryItem) async {
        do {
            try await appStore.spaceService.deleteHistoryItem(business: item.business, oid: item.oid)
            items.removeAll { $0.id == item.id }
        } catch { appStore.showToast(error.localizedDescription) }
    }
}

// MARK: - Watch Later (稍后再看)

public struct WatchLaterView: View {
    @Environment(AppStore.self) private var appStore

    private var videos: [BiliVideoCard] { appStore.laterVideos }
    @AppStorage("library.laterGrid") private var asGrid = true
    @State private var isLoading = false
    @State private var loadError: String?

    public init() {}

    public var body: some View {
        Group {
            if !appStore.isLoggedIn {
                loginRequiredPlaceholder("登录查看稍后再看列表")
            } else if videos.isEmpty && loadError != nil {
                CollectionState(loading: isLoading, error: loadError, title: "稍后再看") { await load() }
            } else if videos.isEmpty && !isLoading {
                ContentUnavailableView("稍后再看为空", systemImage: "clock.badge.checkmark", description: Text("在任意视频卡片右键或详情页点击「稍后再看」即可添加。"))
            } else if asGrid {
                ScrollView {
                    LazyVGrid(columns: collectionColumns, spacing: 18) {
                        ForEach(videos) { video in
                            VStack(alignment: .trailing, spacing: 6) {
                                VideoCardView(video: video).equatable()
                                Button("移出稍后再看", systemImage: "minus.circle") {
                                    Task { await remove(video) }
                                }.buttonStyle(.borderless).biliFont(.caption).padding(.trailing, 8)
                            }
                        }
                    }.padding(20).padding(.bottom, 58)
                }.scrollEdgeEffectStyle(.soft, for: .top)
            } else {
                List {
                    ForEach(videos) { video in
                        WatchLink(video) {
                            HStack(spacing: 12) {
                                BiliAsyncImage(url: video.coverURL, preset: .card)
                                    .frame(width: 132, height: 80)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(video.title).biliFont(.subheadline.weight(.medium)).lineLimit(2)
                                    Text(video.ownerName).biliFont(.caption).foregroundStyle(.secondary)
                                    Text(BiliFormatters.duration(video.duration))
                                        .biliFont(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                        .swipeActions {
                            Button("移出", role: .destructive) {
                                Task { await remove(video) }
                            }
                        }
                    }
                }
            }
        }
        .overlay { if isLoading && videos.isEmpty { ProgressView() } }
        .navigationTitle("稍后再看")
        .toolbar {
            if appStore.isLoggedIn && !videos.isEmpty {
                ToolbarItem { LibraryLayoutPicker(asGrid: $asGrid) }
            }
        }
        .pageRefresh { await load() }
        .task(id: appStore.currentUser?.mid) {
            if appStore.isLoggedIn { await load() }
        }
    }

    private func remove(_ video: BiliVideoCard) async {
        guard appStore.laterIDs.contains(video.bvid) else { return }
        await appStore.toggleLater(video)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        loadError = nil
        do {
            try await appStore.reloadLater()
        } catch {
            loadError = error.localizedDescription
            if !videos.isEmpty { appStore.showToast(error.localizedDescription) }
        }
    }
}

// MARK: - Favorites (收藏夹)

private struct FolderTile: View {
    @Environment(AppStore.self) private var store
    let folder: FavFolder
    @State private var thumbnail: CGImage?
    @State private var highlighted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Color.clear
                .aspectRatio(16/9, contentMode: .fit)
                .overlay {
                    if let thumbnail {
                        Image(decorative: thumbnail, scale: 1).resizable().scaledToFill()
                            .scaleEffect(highlighted ? 1.035 : 1)
                            .transition(.opacity)
                    } else {
                        ZStack {
                            BiliTheme.pink.opacity(0.07)
                            Image(systemName: "folder.fill").font(.system(size: 40))
                                .foregroundStyle(BiliTheme.pink.opacity(0.6))
                        }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Label("\(folder.mediaCount)", systemImage: "square.stack.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .foregroundStyle(.white).background(.black.opacity(0.55), in: Capsule())
                        .padding(9)
                }
                .clipShape(RoundedRectangle(cornerRadius: 13))
                .background(alignment: .top) {
                    RoundedRectangle(cornerRadius: 12).fill(.quaternary)
                        .padding(.horizontal, 10).offset(y: -5)
                }
                .padding(.top, 5)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "folder.fill").foregroundStyle(BiliTheme.pink)
                Text(folder.title).biliFont(.headline).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 3)
        }
        .contentShape(Rectangle())
        .onHover { highlighted = $0 }
        .animation(BiliMotion.curve(.smooth(duration: 0.20)), value: highlighted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(folder.title)，\(folder.mediaCount) 个内容")
        .task(id: folder) {
            thumbnail = nil
            var image = await BiliDecodedImageStore.shared.prefetchAsync(url: folder.coverURL)
            if image == nil, !Task.isCancelled, folder.mediaCount > 0,
               let videos = try? await store.spaceService.fetchFavFolderItems(mediaID: folder.id),
               let cover = videos.first(where: { !$0.bvid.isEmpty && $0.coverURL != nil })?.coverURL {
                image = await BiliDecodedImageStore.shared.prefetchAsync(url: cover)
            }
            guard !Task.isCancelled else { return }
            withAnimation(BiliMotion.arrival) { thumbnail = image }
#if BILI_ACCOUNT_TEST
            if image != nil { AccountSmoke.seen.insert("folder artwork") }
#endif
        }
    }
}

@MainActor private var collectionColumns: [GridItem] {
    [GridItem(.adaptive(minimum: 220 * InterfacePreferences.shared.fontScale), spacing: 18, alignment: .top)]
}

public struct FavoritesView: View {
    @Environment(AppStore.self) private var appStore
    @State private var folders: [FavFolder] = []
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var generation = 0

    public init() {}

    public var body: some View {
        Group {
            if !appStore.isLoggedIn {
                loginRequiredPlaceholder("登录查看你的收藏夹")
            } else {
                ScrollView {
                    LazyVGrid(columns: collectionColumns, alignment: .leading, spacing: 24) {
                        ForEach(folders) { folder in
                            NavigationLink(value: BiliRoute.favoriteFolder(folder)) {
                                FolderTile(folder: folder)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 78)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
                .overlay {
                    if folders.isEmpty {
                        CollectionState(loading: isLoading, error: loadError, title: "暂无收藏夹") { await reload() }
                    }
                }
            }
        }
        .background(BiliTheme.ambientCanvas)
        .navigationTitle("我的收藏夹")
        .navigationSubtitle(folders.isEmpty ? "" : "\(folders.count) 个收藏夹")
        .toolbar {
            Button("刷新收藏夹", systemImage: "arrow.clockwise") { Task { await reload() } }
                .disabled(isLoading || !appStore.isLoggedIn)
        }
        .pageRefresh { await reload() }
        .task(id: appStore.currentUser?.mid) {
            folders.removeAll()
            await reload()
        }
    }

    private func reload() async {
        guard appStore.isLoggedIn, let mid = appStore.currentUser?.mid else { return }
        generation &+= 1
        let ticket = generation
        isLoading = true
        loadError = nil
        defer { if ticket == generation { isLoading = false } }
        do {
            let result = try await appStore.spaceService.fetchFavoriteLibrary(mid: mid)
            guard !Task.isCancelled, ticket == generation, mid == appStore.currentUser?.mid else { return }
            folders = result
        } catch {
            guard !Task.isCancelled, ticket == generation else { return }
            loadError = error.localizedDescription
            if !folders.isEmpty { appStore.showToast(error.localizedDescription) }
        }
    }
}

public struct FavoriteFolderDetailView: View {
    @Environment(AppStore.self) private var appStore
    public let folder: FavFolder
    @State private var items: [FavResourceItem] = []
    @State private var nextPage = 1
    @State private var hasMore = true
    @State private var isLoading = false
    @State private var loadError: String?

    public init(folder: FavFolder) { self.folder = folder }

    public var body: some View {
        ScrollView {
            LazyVGrid(columns: collectionColumns, alignment: .leading, spacing: 18) {
                ForEach(items) { item in
                    if item.bvid.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            BiliAspectImage(url: item.coverURL, aspectRatio: 16/9)
                                .saturation(0).opacity(0.5)
                                .overlay { Image(systemName: "video.slash").font(.title) }
                            Text(item.title).lineLimit(2)
                            Text("视频已失效或暂不支持播放").biliFont(.caption).foregroundStyle(.secondary)
                        }.padding(9)
                    } else {
                        VideoCardView(video: BiliVideoCard(
                            aid: item.id, bvid: item.bvid, title: item.title, coverURL: item.coverURL,
                            duration: item.duration, ownerMid: item.upperMid, ownerName: item.upperName,
                            viewCount: item.playCount))
                            .equatable()
#if BILI_ACCOUNT_TEST
                            .onAppear { AccountSmoke.seen.insert("folder video") }
#endif
                    }
                }
                if !items.isEmpty && hasMore {
                    Group {
                        if isLoading { ProgressView().controlSize(.small) }
                        else if let loadError {
                            VStack {
                                Text(loadError).biliFont(.caption)
                                Button("重试") { Task { await load() } }
                            }
                        } else {
                            Button("载入下一页") { Task { await load() } }
                        }
                    }.frame(maxWidth: .infinity, minHeight: 90)
                    .task(id: nextPage) { if loadError == nil { await load() } }
                }
            }
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 78)
        }
        .background(BiliTheme.ambientCanvas)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .overlay {
            if !appStore.isLoggedIn { loginRequiredPlaceholder("登录查看收藏") }
            else if items.isEmpty {
                CollectionState(loading: isLoading, error: loadError, title: "收藏夹还是空的") { await load(reset: true) }
            }
        }
        .navigationTitle(folder.title)
        .navigationSubtitle("已载入 \(items.count) 个内容")
        .toolbar {
            Button("刷新收藏内容", systemImage: "arrow.clockwise") { Task { await load(reset: true) } }
                .disabled(isLoading)
        }
        .pageRefresh { await load(reset: true) }
        .task(id: appStore.currentUser?.mid) {
            guard appStore.currentUser?.mid == folder.mid else { items = []; return }
            if items.isEmpty { await load(reset: true) }
        }
    }

    private func load(reset: Bool = false) async {
        guard !isLoading, (reset || hasMore), appStore.currentUser?.mid == folder.mid else { return }
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let page = reset ? 1 : nextPage
            let result = try await appStore.spaceService.fetchFavFolderPage(mediaID: folder.id, page: page)
            guard !Task.isCancelled, appStore.currentUser?.mid == folder.mid else { return }
            var ids = reset ? Set<Int64>() : Set(items.map(\.id))
            let batch = result.items.filter { ids.insert($0.id).inserted }
            if reset { items = batch } else { items.append(contentsOf: batch) }
            hasMore = result.hasMore && !batch.isEmpty
            nextPage = page + 1
        } catch {
            guard !Task.isCancelled else { return }
            loadError = error.localizedDescription
            if reset && !items.isEmpty { appStore.showToast(error.localizedDescription) }
        }
    }
}

private struct CollectionState: View {
    let loading: Bool
    let error: String?
    let title: String
    let reload: () async -> Void
    var body: some View {
        if loading { ProgressView("正在载入…") }
        else if let error {
            ContentUnavailableView {
                Label("加载失败", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("重试") { Task { await reload() } }.buttonStyle(.glass)
            }
        } else {
            ContentUnavailableView(title, systemImage: "tray")
        }
    }
}

// MARK: - Messages (消息通知)

enum MessageSection: String, CaseIterable, Identifiable {
    case inbox = "私信", reply = "回复我的", at = "@我的", like = "收到的赞"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .inbox: "envelope"
        case .reply: "bubble.left.and.bubble.right"
        case .at: "at"
        case .like: "hand.thumbsup"
        }
    }
    var kind: BiliSpaceService.NoticeKind? {
        switch self {
        case .inbox: nil
        case .reply: .reply
        case .at: .at
        case .like: .like
        }
    }
    func count(_ value: MessageUnread?) -> Int {
        switch self {
        case .reply: value?.reply ?? 0
        case .at: value?.at ?? 0
        case .like: value?.like ?? 0
        case .inbox: 0
        }
    }
}

struct MessagesView: View {
    @Environment(AppStore.self) private var store
    @State private var backwards = false

    var body: some View {
        Group {
            if store.isLoggedIn, let owner = store.currentUser?.mid {
                VStack(spacing: 0) {
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 12) {
                            ForEach(MessageSection.allCases) { section in
                                option(section)
                            }
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 14)
                    Group {
                        if let kind = store.messageSection.kind {
                            ReplyNotifications(kind: kind, owner: owner)
                        } else {
                            InboxList(owner: owner)
                        }
                    }
                    .id("\(owner)-\(store.messageSection.rawValue)-\(store.messageVisit)")
                    .transition(.asymmetric(insertion: .move(edge: backwards ? .leading : .trailing),
                                            removal: .opacity).combined(with: .opacity))
                }
                .clipped()
                .task(id: store.messageVisit) { await store.refreshUnread() }
                .toolbar {
                    if store.messageSection != .inbox {
                        Link("系统通知", destination: URL(string: "https://message.bilibili.com/#/system")!)
                    }
                }
            } else {
                AccountPrompt(title: "登录查看私信和互动消息")
            }
        }.navigationTitle(store.messageSection == .inbox ? "我的私信" : "消息中心")
    }

    private func option(_ section: MessageSection) -> some View {
        let selected = store.messageSection == section
        let unread = section.count(store.unreadMessages)
        return Button {
            let all = MessageSection.allCases
            backwards = (all.firstIndex(of: section) ?? 0) < (all.firstIndex(of: store.messageSection) ?? 0)
            withAnimation(BiliMotion.curve(.smooth(duration: 0.25))) { store.messageSection = section }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: section.symbol).symbolVariant(selected ? .fill : .none)
                Text(section.rawValue).biliFont(.headline)
                if unread > 0 {
                    Text(unread > 99 ? "99+" : String(unread)).biliFont(.caption.bold())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundStyle(.white).background(BiliTheme.pink, in: Capsule())
                }
            }
            .lineLimit(1)
            .foregroundStyle(selected ? BiliTheme.pink : .primary)
            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(selected ? BiliTheme.pink.opacity(0.19) : .clear).interactive(), in: Capsule())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct InboxList: View {
    let owner: Int64
    @Environment(AppStore.self) private var store
    @State private var threads: [BiliConversation] = []
    @State private var next: Int64?
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        List {
            ForEach(threads) { thread in
                NavigationLink(value: BiliRoute.conversation(talker: thread.id, name: thread.name, owner: owner)) {
                    HStack(spacing: 12) {
                        BiliAsyncImage(url: thread.avatarURL, preset: .avatar) {
                            Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.tertiary)
                        }
                        .frame(width: 44, height: 44).clipShape(Circle())
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(thread.name).biliFont(.headline).lineLimit(1)
                                Spacer()
                                if thread.timestamp > 0 {
                                    Text(BiliFormatters.relativeDate(unixSeconds: thread.timestamp))
                                        .biliFont(.caption).foregroundStyle(.tertiary)
                                }
                            }
                            HStack {
                                Text(thread.preview).biliFont(.body).foregroundStyle(.secondary).lineLimit(1)
                                Spacer()
                                if thread.unread > 0 {
                                    Text(thread.unread > 99 ? "99+" : "\(thread.unread)")
                                        .biliFont(.caption.bold()).foregroundStyle(.white)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(BiliTheme.pink, in: Capsule())
                                }
                            }
                        }
                    }.padding(.vertical, 7).contentShape(Rectangle())
                }
            }
            if !threads.isEmpty, next != nil || error != nil {
                Button(error == nil ? "载入更多会话" : "重试") {
                    Task { await load(append: next != nil) }
                }.disabled(loading)
            }
        }
        .listStyle(.inset)
        .overlay {
            if threads.isEmpty {
                CollectionState(loading: loading, error: error, title: "还没有私信") { await load() }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Link(destination: URL(string: "https://message.bilibili.com/#/whisper")!) {
                    Image(systemName: "globe").frame(width: 32, height: 32).contentShape(Circle())
                }
                .buttonStyle(.plain).glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel("在浏览器中打开私信").help("在浏览器中打开私信")
            }.sharedBackgroundVisibility(.hidden)
        }
        .pageRefresh { await load() }
        .task { if threads.isEmpty { await load() } }
    }

    private func load(append: Bool = false) async {
        guard !loading, store.currentUser?.mid == owner else { return }
        loading = true
        defer { loading = false }
        error = nil
        do {
            let page = try await store.spaceService.fetchConversations(before: append ? next : nil)
            guard !Task.isCancelled, store.currentUser?.mid == owner else { return }
            var seen = append ? Set(threads.map(\.id)) : []
            let new = page.items.filter { seen.insert($0.id).inserted }
            threads = append ? threads + new : new
            next = new.isEmpty ? nil : page.next
#if BILI_ACCOUNT_TEST
            AccountSmoke.seen.insert("private inbox")
            if threads.contains(where: { $0.avatarURL != nil }) { AccountSmoke.seen.insert("private profiles") }
#endif
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            if !threads.isEmpty { store.showToast(error.localizedDescription) }
        }
    }
}

struct ConversationView: View {
    let talker: Int64
    let name: String
    let owner: Int64
    @Environment(AppStore.self) private var store
    @State private var rows: [BiliDirectMessage] = []
    @State private var more = false
    @State private var loading = false
    @State private var failure: String?
    private var valid: Bool { store.isLoggedIn && store.currentUser?.mid == owner }

    var body: some View {
        Group {
            if valid {
                ScrollView {
                    LazyVStack(spacing: 16) {
                        if more {
                            Button(failure == nil ? "更早的消息" : "重试") { Task { await load(older: true) } }
                                .disabled(loading)
                        }
                        ForEach(rows) { row in
                            let mine = row.sender == owner
                            VStack(alignment: mine ? .trailing : .leading, spacing: 5) {
                                if row.timestamp > 0 {
                                    Text(Date(timeIntervalSince1970: TimeInterval(row.timestamp)), format: .dateTime.month().day().hour().minute())
                                        .biliFont(.caption2).foregroundStyle(.secondary)
                                }
                                if let url = row.image {
                                    BiliAsyncImage(url: url, preset: .original, contentMode: .fit)
                                        .frame(width: 226, height: 164).clipShape(RoundedRectangle(cornerRadius: 12))
                                } else {
                                    Text(row.text).textSelection(.enabled)
                                        .padding(.horizontal, 14).padding(.vertical, 10)
                                        .background(mine ? BiliTheme.pink.opacity(0.17) : BiliTheme.cardBackground,
                                                    in: RoundedRectangle(cornerRadius: 15))
                                }
                            }
                            .frame(maxWidth: 530, alignment: mine ? .trailing : .leading)
                            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
                        }
                    }.padding(22)
                }
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .overlay {
                    if rows.isEmpty {
                        CollectionState(loading: loading, error: failure, title: "暂无消息") { await load() }
                    }
                }
                .toolbar {
                    Link("在网页中回复", destination: URL(string: "https://message.bilibili.com/#/whisper/mid\(talker)")!)
                }
                .pageRefresh { await load() }
            } else {
                ContentUnavailableView("请使用原账号查看会话", systemImage: "lock")
            }
        }
        .navigationTitle(valid ? name : "私信")
        .task(id: store.currentUser?.mid) {
            rows.removeAll()
            if valid { await load() }
        }
    }

    private func load(older: Bool = false) async {
        guard valid, !loading else { return }
        loading = true
        failure = nil
        defer { loading = false }
        do {
            let batch = try await store.spaceService.fetchConversation(talker: talker, before: older ? rows.first?.id : nil)
            guard valid, !Task.isCancelled else { return }
            var ids = older ? Set(rows.map(\.id)) : []
            let fresh = batch.filter { ids.insert($0.id).inserted }
            rows = older ? fresh + rows : fresh
            more = batch.count == 30 && !fresh.isEmpty
        } catch {
            guard !Task.isCancelled else { return }
            failure = error.localizedDescription
            if !rows.isEmpty { store.showToast(error.localizedDescription) }
        }
    }
}

private struct ReplyNotifications: View {
    let kind: BiliSpaceService.NoticeKind
    let owner: Int64
    @Environment(AppStore.self) private var store
    @State private var replies: [MessageNotificationItem] = []
    @State private var cursor: BiliSpaceService.NoticeCursor?
    @State private var loading = false
    @State private var problem: String?
    @State private var generation = 0

    var body: some View {
        List {
            ForEach(replies) { msg in
                HStack(alignment: .top, spacing: 14) {
                    NavigationLink(value: BiliRoute.space(mid: msg.userMid, name: msg.userName)) {
                        BiliAsyncImage(url: msg.userAvatarURL, preset: .avatar)
                            .frame(width: 40, height: 40).clipShape(Circle())
                    }.buttonStyle(.plain).disabled(msg.userMid <= 0)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(msg.userName).biliFont(.headline)
                            Text(kind == .reply ? "回复了你" : kind == .at ? "提到了你" : "赞了你")
                                .foregroundStyle(.secondary)
                            Spacer()
                            if msg.time > 0 {
                                Text(BiliFormatters.relativeDate(unixSeconds: msg.time))
                                    .biliFont(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if !msg.content.isEmpty { Text(msg.content).biliFont(.body).textSelection(.enabled) }
                        if !msg.sourceTitle.isEmpty && msg.sourceTitle != msg.content {
                            Text(msg.sourceTitle).biliFont(.subheadline).foregroundStyle(.secondary)
                        }
                        if let bvid = msg.targetBVID {
                            WatchLink(bvid: bvid) { Label("查看原视频", systemImage: "play.circle") }
                        } else if let url = msg.targetURL, url.scheme == "https",
                                  let host = url.host, host == "bilibili.com" || host.hasSuffix(".bilibili.com") {
                            Link("查看原内容", destination: url)
                        }
                    }
                }.padding(.vertical, 9)
            }
            if !replies.isEmpty, cursor != nil || problem != nil {
                Button(problem == nil ? "更多消息" : "重试") { Task { await load(more: cursor != nil) } }.disabled(loading)
            }
        }
        .listStyle(.inset)
        .overlay {
            if replies.isEmpty {
                CollectionState(loading: loading, error: problem, title: "暂时没有这类消息") { await load() }
            }
        }
        .pageRefresh { await load() }
        .task { await load() }
    }

    private func load(more: Bool = false) async {
        generation &+= 1
        let request = generation
        loading = true
        problem = nil
        defer { if generation == request { loading = false } }
        do {
            let page = try await store.spaceService.fetchNotifications(kind, before: more ? cursor : nil)
            guard generation == request, !Task.isCancelled, store.currentUser?.mid == owner else { return }
            var seen = more ? Set(replies.map(\.id)) : []
            let rows = page.items.filter { seen.insert($0.id).inserted }
            replies = more ? replies + rows : rows
            cursor = rows.isEmpty ? nil : page.next
#if BILI_ACCOUNT_TEST
            AccountSmoke.seen.insert("messages")
            AccountSmoke.seen.insert("notifications " + kind.rawValue)
#endif
            await store.refreshUnread()
        } catch {
            guard generation == request, !Task.isCancelled else { return }
            problem = error.localizedDescription
            if !replies.isEmpty { store.showToast(error.localizedDescription) }
        }
    }
}

struct MySeriesView: View {
    @Environment(AppStore.self) private var store
    @State private var shows: [BiliSpaceService.FollowedSeries] = []
    @State private var page = 1
    @State private var more = false
    @State private var loading = false
    @State private var failure: String?
    @State private var generation = 0
    var body: some View {
        Group {
            if !store.isLoggedIn { AccountPrompt(title: "登录查看我的追番") }
            else if shows.isEmpty {
                CollectionState(loading: loading, error: failure, title: "还没有追番") { await load(reset: true) }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 144, maximum: 218), spacing: 16)], spacing: 20) {
                        ForEach(shows) { show in
                            NavigationLink(value: BiliRoute.bangumi(seasonID: show.season_id, title: show.title)) {
                                VStack(alignment: .leading, spacing: 7) {
                                    BiliAspectImage(url: show.coverURL, aspectRatio: 0.75, cornerRadius: 13)
                                    Text(show.title).biliFont(.headline).lineLimit(2)
                                    Text(show.progress ?? show.new_ep?.index_show ?? "").biliFont(.caption).foregroundStyle(.secondary)
                                }
                            }.buttonStyle(.plain)
                        }
                    }.padding(20)
                    if more || failure != nil {
                        Button(failure == nil ? "加载更多" : "重试") { Task { await load(reset: !more) } }
                            .buttonStyle(.glass).disabled(loading)
                    }
                }
            }
        }
        .navigationTitle("我的追番")
        .task(id: store.currentUser?.mid) { await load(reset: true) }
        .pageRefresh { await load(reset: true) }
    }

    private func load(reset: Bool) async {
        if reset { generation &+= 1; page = 1; shows = []; loading = false; more = false }
        guard !loading, store.isLoggedIn, let owner = store.currentUser?.mid else { return }
        let ticket = generation
        loading = true
        failure = nil
        defer { if ticket == generation { loading = false } }
        do {
            let result = try await store.spaceService.fetchFollowedSeries(mid: owner, page: page)
            guard ticket == generation, !Task.isCancelled, store.currentUser?.mid == owner else { return }
            var known = Set(shows.map(\.id))
            let batch = result.items.filter { known.insert($0.id).inserted }
            shows += batch
            more = shows.count < result.total && !batch.isEmpty
            page += 1
#if BILI_ACCOUNT_TEST
            AccountSmoke.seen.insert("followed series")
#endif
        } catch {
            if ticket == generation, !Task.isCancelled { failure = error.localizedDescription }
        }
    }
}

private func loginRequiredPlaceholder(_ title: String) -> some View {
    AccountPrompt(title: title)
}

struct AccountPrompt: View {
    @Environment(AppStore.self) private var appStore
    let title: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "person.crop.circle.badge.exclamationmark")
        } actions: {
            if appStore.isCheckingAuth { ProgressView() }
            else if let error = appStore.accountError {
                Text(error)
                Button("重试") { Task { await appStore.refreshAccountState() } }
            } else {
                Button("扫码登录") { appStore.showLoginSheet = true }
                    .buttonStyle(.glassProminent).tint(BiliTheme.pink)
            }
        }
    }
}
