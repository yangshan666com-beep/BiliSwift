import BiliCore
import Observation
import SwiftUI

/// User-configurable Danmaku rendering preferences.
@MainActor
@Observable
public final class DanmakuSettings {
    public var isEnabled: Bool = UserDefaults.standard.object(forKey: "Danmaku.isEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isEnabled, forKey: "Danmaku.isEnabled") }
    }
    public var opacity: Double = UserDefaults.standard.object(forKey: "Danmaku.opacity") as? Double ?? 0.88 {
        didSet { UserDefaults.standard.set(opacity, forKey: "Danmaku.opacity") }
    }
    public var fontScale: Double = UserDefaults.standard.object(forKey: "Danmaku.fontScale") as? Double ?? 1.0 {
        didSet { UserDefaults.standard.set(fontScale, forKey: "Danmaku.fontScale") }
    }
    public var speedMultiplier: Double = UserDefaults.standard.object(forKey: "Danmaku.speedMultiplier") as? Double ?? 1.0 {
        didSet { UserDefaults.standard.set(speedMultiplier, forKey: "Danmaku.speedMultiplier") }
    }
    public var displayAreaFraction: Double = UserDefaults.standard.object(forKey: "Danmaku.displayAreaFraction") as? Double ?? 0.65 {
        didSet { UserDefaults.standard.set(displayAreaFraction, forKey: "Danmaku.displayAreaFraction") }
    }
    public var showScrolling: Bool = UserDefaults.standard.object(forKey: "Danmaku.showScrolling") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showScrolling, forKey: "Danmaku.showScrolling") }
    }
    public var showTop: Bool = UserDefaults.standard.object(forKey: "Danmaku.showTop") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showTop, forKey: "Danmaku.showTop") }
    }
    public var showBottom: Bool = UserDefaults.standard.object(forKey: "Danmaku.showBottom") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showBottom, forKey: "Danmaku.showBottom") }
    }

    public init() {}
}

/// Global `@Observable` application store injected via `.environment(appStore)`.
@MainActor
@Observable
public final class AppStore {
    // Services
    public let apiClient: BiliAPIClient
    public let authService: BiliAuthService
    public let feedService: BiliFeedService
    public let videoService: BiliVideoService
    public let danmakuService: BiliDanmakuService
    public let commentService: BiliCommentService
    public let searchService: BiliSearchService
    public let dynamicService: BiliDynamicService
    public let liveService: BiliLiveService
    public let pgcService: BiliPGCService
    public let spaceService: BiliSpaceService

    // Account & Auth State
    public var currentUser: NavUserInfo?
    public var navStat: NavStat?
    public var unreadMessages: MessageUnread?
    var profile: UserSpaceInfo?
    var accountError: String?
    var profileError: String?
    private var accountRevision = 0
    let screenings = ScreeningStore()
    private(set) var visited: [RootTabView.TabID] = []
    @ObservationIgnored private var goingBack = false
    var selectedTab: RootTabView.TabID = .home {
        didSet {
            guard selectedTab != oldValue, !goingBack else { return }
            visited.append(oldValue)
            if visited.count > 64 { visited.removeFirst() }
        }
    }
    func returnToPreviousTab() {
        guard let previous = visited.popLast() else { return }
        goingBack = true
        selectedTab = previous
        goingBack = false
    }
    var libraryPath = NavigationPath()
    private(set) var pendingLibraryRoute: BiliRoute?

    func resolveLibraryRoute() {
        guard selectedTab == .library, let route = pendingLibraryRoute else { return }
        pendingLibraryRoute = nil
        libraryPath.append(route)
    }
    var messagePath = NavigationPath()
    var messageSection = MessageSection.inbox
    private(set) var messageVisit = 0
    func openMessages(_ section: MessageSection = .inbox) {
        endCardHover()
        searchPresented = false
        messageSection = section
        messagePath = NavigationPath()
        messageVisit &+= 1
        selectedTab = .messages
    }

    private(set) var laterIDs: Set<String> = []
    private(set) var laterVideos: [BiliVideoCard] = []
    private(set) var savingLater: Set<String> = []
    @ObservationIgnored private var laterRevision = 0
    @ObservationIgnored private var laterLoaded = false

    func applyLater(_ videos: [BiliVideoCard]) {
        laterRevision &+= 1
        laterVideos = videos
        laterIDs = Set(videos.map(\.bvid))
        laterLoaded = true
    }
    private func clearLater() {
        applyLater([])
        laterLoaded = false
        savingLater = []
    }

    func reloadLater() async throws {
        guard let owner = currentUser?.mid else { return }
        let version = laterRevision
        let videos = try await spaceService.fetchWatchLater()
        try Task.checkCancellation()
        guard currentUser?.mid == owner, version == laterRevision else { return }
        applyLater(videos)
    }

    func toggleLater(_ video: BiliVideoCard) async {
        await changeLater(video.bvid, card: video, toggle: true)
    }
    func saveLater(_ id: String) async { await changeLater(id, card: nil, toggle: false) }
    private func changeLater(_ id: String, card: BiliVideoCard?, toggle: Bool) async {
        guard isLoggedIn, let owner = currentUser?.mid else { showLoginSheet = true; return }
        guard !id.isEmpty, savingLater.insert(id).inserted else { return }
        defer { savingLater.remove(id) }
        do {
            if !laterLoaded { try await reloadLater() }
            guard currentUser?.mid == owner, !Task.isCancelled else { return }
            if laterIDs.contains(id) {
                guard toggle else { showToast("已在稍后再看中"); return }
                let aid = [card?.aid, laterVideos.first(where: { $0.bvid == id })?.aid].compactMap { $0 }.first { $0 > 0 }
                guard let aid else { showToast("视频编号暂不可用，请刷新稍后再看"); return }
                try await videoService.removeFromWatchLater(aid: aid)
                guard currentUser?.mid == owner else { return }
                laterRevision &+= 1
                laterIDs.remove(id)
                laterVideos.removeAll { $0.bvid == id }
                showToast("已移出稍后再看")
            } else {
                try await videoService.addToWatchLater(bvid: id)
                guard currentUser?.mid == owner else { return }
                laterRevision &+= 1
                laterIDs.insert(id)
                if let card, !laterVideos.contains(where: { $0.bvid == id }) { laterVideos.insert(card, at: 0) }
                showToast("已加入稍后再看")
                if card == nil { try? await reloadLater() }
            }
        } catch { if currentUser?.mid == owner && !Task.isCancelled { showToast(error.localizedDescription) } }
    }

    func openLibrary(_ destination: BiliRoute? = nil) {
        if case .inbox = destination { openMessages(); return }
        if case .messages = destination { openMessages(.reply); return }
        // NavigationStack can reset a supplied path while a hidden Tab is
        // inserted. Let its root appear before resolving an inbound route.
        pendingLibraryRoute = destination
        libraryPath = NavigationPath()
        if selectedTab == .library { resolveLibraryRoute() }
        else { selectedTab = .library }
    }
    public var isCheckingAuth: Bool = false
    public var showLoginSheet: Bool = false

    // Shared Preferences & History
    public var danmakuSettings = DanmakuSettings()
    public var preferDASHPlayback: Bool = UserDefaults.standard.object(forKey: "BiliSwift.preferDASH") as? Bool ?? true {
        didSet { UserDefaults.standard.set(preferDASHPlayback, forKey: "BiliSwift.preferDASH") }
    }
    public var defaultQuality = VideoQuality(rawValue: UserDefaults.standard.integer(forKey: "BiliSwift.quality")) ?? .q1080p {
        didSet { UserDefaults.standard.set(defaultQuality.rawValue, forKey: "BiliSwift.quality") }
    }
    public var appearance: String = UserDefaults.standard.string(forKey: "BiliSwift.appearance") ?? "system" {
        didSet { UserDefaults.standard.set(appearance, forKey: "BiliSwift.appearance") }
    }
    var videoColorScheme: ColorScheme? { InterfacePreferences.shared.videoAppearance.resolve(colorScheme) }
    var colorScheme: ColorScheme? { appearance == "system" ? nil : (appearance == "dark" ? .dark : .light) }
    var searchPresented = false
    var showingScopedResults: Bool {
        searchPresented && pageActions.scope != nil && !pageActions.term.isEmpty
    }
    @ObservationIgnored weak var hoveredCard: HeroCardSource?
    @ObservationIgnored private weak var pointerCard: HeroCardSource?
    @ObservationIgnored private var pointerVideo: BiliVideoCard?
    @ObservationIgnored private var controlsUnderPointer: Set<String> = []
    @ObservationIgnored private var scrollingFeed = false

    func hoverCard(_ card: HeroCardSource, video: BiliVideoCard, inside: Bool) {
        if inside {
            pointerCard = card
            pointerVideo = video
            restoreCardHover()
        } else {
            if pointerCard === card { pointerCard = nil; pointerVideo = nil }
            if hoveredCard === card { endCardHover() }
            card.hovered = false
            BiliVideoPrefetcher.shared.cancelHoverPrefetch(bvid: video.bvid)
        }
    }

    func hoverFloatingControl(_ name: String, inside: Bool) {
        if inside {
            controlsUnderPointer.insert(name)
            endCardHover()
        } else if controlsUnderPointer.remove(name) != nil {
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.restoreCardHover()
            }
        }
    }
    func scrollFeed(_ active: Bool) {
        scrollingFeed = active
        if active { endCardHover() } else { restoreCardHover() }
    }
    private func restoreCardHover() {
        guard controlsUnderPointer.isEmpty, !scrollingFeed, !searchPresented || showingScopedResults,
              hero.phase == .idle || hero.phase == .expanded,
              let card = pointerCard, card.mounted, !card.tracking,
              let video = pointerVideo, video.id == card.representedID else { return }
        if hoveredCard === card && card.hovered { return }
        endCardHover()
        hoveredCard = card
        card.hovered = true
        BiliVideoPrefetcher.shared.scheduleHoverPrefetch(video: video, appStore: self)
    }
    func endCardHover() {
        if let id = hoveredCard?.representedID { BiliVideoPrefetcher.shared.cancelHoverPrefetch(bvid: id) }
        hoveredCard?.hovered = false
        hoveredCard = nil
    }
    public var searchHistory: [String] = []

    let pageActions = PageActions()
    public let hero = BiliHeroPresentationController()

    // Global Search Bar Trigger
    public var externalSearchTrigger: String?

    // Toast notification banner
    public var toastMessage: String?
    private var toastTask: Task<Void, Never>?

    private let searchHistoryKey = "com.biliswift.searchHistory"

    public init(apiClient: BiliAPIClient = .shared) {
        self.apiClient = apiClient
        self.authService = BiliAuthService(client: apiClient)
        self.feedService = BiliFeedService(client: apiClient)
        self.videoService = BiliVideoService(client: apiClient)
        self.danmakuService = BiliDanmakuService(client: apiClient)
        self.commentService = BiliCommentService(client: apiClient)
        self.searchService = BiliSearchService(client: apiClient)
        self.dynamicService = BiliDynamicService(client: apiClient)
        self.liveService = BiliLiveService(client: apiClient)
        self.pgcService = BiliPGCService(client: apiClient)
        self.spaceService = BiliSpaceService(client: apiClient)

        if let saved = UserDefaults.standard.stringArray(forKey: searchHistoryKey) {
            self.searchHistory = saved
        }
    }

    public var isLoggedIn: Bool {
        currentUser?.isLogin == true
    }

    public func bootstrapSession() async {
        isCheckingAuth = true
        await apiClient.ensureBuvidBootstrapped()
        await refreshAccountState()
    }

    public func refreshAccountState() async {
        accountRevision &+= 1
        let revision = accountRevision
        isCheckingAuth = true
        accountError = nil
        defer { if revision == accountRevision { isCheckingAuth = false } }
        do {
            let nav = try await authService.fetchNavUserInfo()
            guard revision == accountRevision else { return }
            if nav.mid != currentUser?.mid || !nav.isLogin {
                profile = nil
                clearLater()
                messagePath = NavigationPath()
                navStat = nil
                unreadMessages = nil
                profileError = nil
            }
            currentUser = nav
            guard nav.isLogin, let mid = nav.mid, mid > 0 else { return }
            async let stats: Void = refreshStats(revision)
            async let messages: Void = refreshUnread()
            async let card: Void = refreshProfile(mid, revision: revision)
            async let later: Void? = try? reloadLater()
            _ = await (stats, messages, card, later)
        } catch {
            if revision == accountRevision, !Task.isCancelled { accountError = error.localizedDescription }
        }
    }

    private func refreshStats(_ revision: Int) async {
        if let stat = try? await authService.fetchNavStat(), accountRevision == revision { navStat = stat }
    }

    func refreshUnread() async {
        guard isLoggedIn else { return }
        let revision = accountRevision
        if let count = try? await spaceService.fetchMessageUnread(), revision == accountRevision {
            unreadMessages = count
        }
    }

    private func refreshProfile(_ mid: Int64, revision: Int) async {
        do {
            let info = try await spaceService.fetchUserSpaceInfo(mid: mid)
            guard revision == accountRevision, info.mid == mid else { return }
            profile = info
            profileError = nil
        } catch {
            if revision == accountRevision, !Task.isCancelled { profileError = error.localizedDescription }
        }
    }

    public func logout() async {
        accountRevision &+= 1
        await authService.logout()
        accountRevision &+= 1
        isCheckingAuth = false
        libraryPath = NavigationPath()
        currentUser = nil
        pendingLibraryRoute = nil
        clearLater()
        messagePath = NavigationPath()
        navStat = nil
        profile = nil
        accountError = nil
        profileError = nil
        unreadMessages = nil
        showToast("已退出登录")
    }

    public func addSearchHistory(_ keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        searchHistory.removeAll { $0 == trimmed }
        searchHistory.insert(trimmed, at: 0)
        if searchHistory.count > 20 {
            searchHistory = Array(searchHistory.prefix(20))
        }
        UserDefaults.standard.set(searchHistory, forKey: searchHistoryKey)
    }

    public func clearSearchHistory() {
        searchHistory.removeAll()
        UserDefaults.standard.removeObject(forKey: searchHistoryKey)
    }

    public func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(BiliMotion.curve(.snappy)) {
            toastMessage = message
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            withAnimation(BiliMotion.curve(.easeOut)) {
                toastMessage = nil
            }
        }
    }
}
