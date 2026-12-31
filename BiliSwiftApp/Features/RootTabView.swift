import BiliCore
import SwiftUI

public struct RootTabView: View {
    @Environment(AppStore.self) private var appStore
    private let sidebar = SidebarLayout.shared
    @State private var homeFeed = HomeFeedView.Model()
    @State private var paths: [TabID: NavigationPath] = [:]

    public init() {}

    /// Keep deep links available when the corresponding shortcut is hidden.
    private var tabs: [TabID] {
        let selected = appStore.selectedTab
        var result = sidebar.visible
        if appStore.screenings.sessionVisible && !result.contains(.screenings) { result.append(.screenings) }
        if !result.contains(selected) { result.append(selected) }
        return result
    }

    private func path(for tab: TabID) -> Binding<NavigationPath> {
        if tab == .messages {
            @Bindable var store = appStore
            return $store.messagePath
        }
        if tab == .library {
            @Bindable var store = appStore
            return $store.libraryPath
        }
        return Binding(get: { paths[tab] ?? NavigationPath() }, set: { paths[tab] = $0 })
    }

    public var body: some View {
        @Bindable var store = appStore
        TabView(selection: $store.selectedTab) {
            ForEach(tabs) { tab in
                Tab(value: tab) {
                    // The sidebar keeps inactive tab hosts alive. Only one host
                    // may register a destination for BiliRoute, otherwise an
                    // inactive stack can claim a link from the visible page.
                    if store.selectedTab == tab {
                        biliNavigationStack(tab: tab, path: path(for: tab)) {
                            page(tab)
                        }
                        .id(tab)
                        .environment(\.browsingTab, tab)
                    }
                } label: {
                    Label(tab.item.title, systemImage: tab.item.icon)
                        .biliFont(.body)
                }
                .badge(tab == .messages ? appStore.unreadMessages?.total ?? 0 :
                       tab == .screenings ? appStore.screenings.unread : 0)
            }
        }
        // A sidebar edit is a single structural change. Keep the navigation
        // paths outside the native table while it adopts the new row order.
        .id(sidebar.visible)
        .tabViewStyle(.sidebarAdaptable)
        .tabViewSidebarBottomBar {
            VStack(spacing: 2) {
                if InterfacePreferences.shared.showShortcuts { SidebarShortcuts() }
                SidebarAccount {
                    if appStore.isLoggedIn {
                        appStore.openLibrary()
                    } else if appStore.accountError != nil {
                        Task { await appStore.refreshAccountState() }
                    } else if !appStore.isCheckingAuth { appStore.showLoginSheet = true }
                }
            }
            .background { SidebarEdge().allowsHitTesting(false) }
        }
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .onChange(of: sidebar.visible, initial: true) { _, visible in
            let temporary = appStore.selectedTab == .screenings && appStore.screenings.sessionVisible
            if !temporary && !visible.contains(appStore.selectedTab) { appStore.selectedTab = visible.first ?? .home }
        }
        .biliFont(.body)
        .tint(BiliTheme.pink)
        .overlay {
            if !(store.selectedTab == .library && store.libraryPath.isEmpty), store.pageActions.activeID != nil {
                MorphingGlassSearchOverlay { query in
                    appStore.externalSearchTrigger = query
                    appStore.selectedTab = .search
                }
            }
        }

        .background { HeroAnchor { appStore.hero.host = $0 }.allowsHitTesting(false) }
#if BILI_TEST
        .onChange(of: paths.mapValues(\.count)) { _, values in
            if CommandLine.arguments.contains("lookups") {
                ExperienceCheck.note("paths \(values.map { "\($0.key.rawValue)=\($0.value)" })")
                ExperienceCheck.currentPath = path(for: store.selectedTab)
            }
        }
#endif
        .onChange(of: path(for: appStore.selectedTab).wrappedValue.count) {
            // A push can destroy and recreate the overlay in one transaction.
            // Clear the source editor even if it misses the activeID change.
            appStore.searchPresented = false
            appStore.pageActions.term = ""
        }
        .onChange(of: appStore.selectedTab) {
            appStore.endCardHover()
            appStore.searchPresented = false
        }
        .overlay(alignment: .top) {
            BiliToastOverlay()
                .padding(.top, 14)
                .allowsHitTesting(false)
        }
        .overlay {
            if let notice = store.screenings.inspected {
                ScreeningAlert(notice: notice, row: nil, count: tabs.count, manual: true)
                    .id(notice.id).transition(.identity)
            } else if let notice = store.screenings.presented, InterfacePreferences.shared.screeningsEnabled,
               appStore.hero.phase == .idle, !store.searchPresented, !store.showLoginSheet,
               !BiliPlayerController.hasActiveItem, store.selectedTab == .home, path(for: .home).wrappedValue.isEmpty {
                ScreeningAlert(notice: notice, row: tabs.firstIndex(of: .screenings), count: tabs.count)
                    .id(notice.id)
                    .transition(.identity)
            }
        }
        .task(id: InterfacePreferences.shared.screeningsEnabled) {
            guard InterfacePreferences.shared.screeningsEnabled else { store.screenings.presented = nil; return }
#if BILI_TEST
            if CommandLine.arguments.contains("events") { return }
#endif
            while !Task.isCancelled {
                await store.screenings.refresh(using: store.dynamicService)
                do { try await Task.sleep(for: .seconds(900)) } catch { break }
            }
        }
        .sheet(isPresented: $store.showLoginSheet) {
            QRLoginSheet()
        }
        .task {
            await appStore.bootstrapSession()
        }
        .task(priority: .utility) {
            do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
            appStore.hero.prepareWindow(appStore: appStore)
        }
    }

    @ViewBuilder private func page(_ tab: TabID) -> some View {
        switch tab {
        case .home: HomeFeedView(model: homeFeed)
        case .dynamics: DynamicFeedView()
        case .bangumi: BangumiHubView()
        case .live: LiveHubView()
        case .library:
            LibraryMeView()
                .task(id: appStore.pendingLibraryRoute) {
                    await Task.yield()
                    if !Task.isCancelled { appStore.resolveLibraryRoute() }
                }
        case .search: SearchHubView()
        case .popular: PopularView()
        case .ranking: RankingView()
        case .partitions: PartitionBrowseView()
        case .history: HistoryView()
        case .favorites: FavoritesView()
        case .watchLater: WatchLaterView()
        case .following: FollowingView()
        case .messages: MessagesView()
        case .series: MySeriesView()
        case .screenings: ScreeningList()
        case .submissions:
            if let mid = appStore.currentUser?.mid, appStore.isLoggedIn {
                UserSpaceView(mid: mid, initialName: appStore.currentUser?.uname).id(mid)
            } else { AccountPrompt(title: "登录查看我的投稿") }
        }
    }

    @ViewBuilder
    private func biliNavigationStack<Content: View>(
        tab: TabID, path: Binding<NavigationPath>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        NavigationStack(path: path) {
            destinationWrapped(content, tab: tab)
        }
    }

    @ViewBuilder
    private func destinationWrapped<Content: View>(@ViewBuilder _ content: () -> Content, tab: TabID) -> some View {
        content()
            .toolbar {
                if path(for: appStore.selectedTab).wrappedValue.isEmpty {
                    ToolbarItem(placement: .navigation) {
                        Button { appStore.returnToPreviousTab() } label: {
                            Label("返回", systemImage: "chevron.backward")
                        }
                        .disabled(appStore.visited.isEmpty).help("返回上一页")
                        .keyboardShortcut("[", modifiers: .command)
                    }
                }
                if appStore.selectedTab != .messages {
                    ToolbarItem(placement: .primaryAction) {
                    Button {
                        appStore.openMessages()
                    } label: {
                        let count = appStore.unreadMessages?.total ?? 0
                        Label("私信与消息", systemImage: count > 0 ? "envelope.badge" : "envelope")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(count > 0 ? BiliTheme.pink : .primary, Color.primary)
                            .accessibilityValue("未读 \(count) 条")
                    }.help("打开私信与消息")
                    }
                }
            }
            .navigationDestination(for: BiliRoute.self) { route in
                Group {
                    destination(route)
                }
                .environment(\.browsingTab, tab)
                .environment(\.browsingDepth, max(1, path(for: tab).wrappedValue.count))
            }
    }

    @ViewBuilder private func destination(_ route: BiliRoute) -> some View {
        switch route {
        case .video(let bvid, let cid, let title):
            VideoDetailView(bvid: bvid, initialCID: cid, initialTitle: title)
        case .space(let mid, let name):
            UserSpaceView(mid: mid, initialName: name)
        case .bangumi(let seasonID, let title):
            BangumiDetailView(seasonID: seasonID, initialTitle: title)
        case .live(let room):
            LiveRoomView(roomID: room.roomID, room: room, titleHint: room.title)
        case .liveRoomID(let roomID, let title):
            LiveRoomView(roomID: roomID, room: nil, titleHint: title)
        case .favoriteFolder(let folder):
            FavoriteFolderDetailView(folder: folder)
        case .history:
            HistoryView()
        case .watchLater:
            WatchLaterView()
        case .favorites:
            FavoritesView()
        case .following:
            FollowingView()
        case .messages:
            MessagesView()
        case .inbox:
            MessagesView().onAppear { appStore.messageSection = .inbox }
        case .conversation(let talker, let name, let owner):
            ConversationView(talker: talker, name: name, owner: owner)
        }
    }
}

private struct BiliToastOverlay: View {
    @Environment(AppStore.self) private var appStore

    var body: some View {
        if let message = appStore.toastMessage {
            Text(message)
                .biliFont(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .glassEffect(.regular, in: Capsule())
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
