import AppKit
import BiliCore
import SwiftUI

/// Bilibili Web Homepage Personalized Recommendations (`首页推荐`).
public struct HomeFeedView: View {
    @Environment(AppStore.self) private var appStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model: Model
    @State private var query = ""
    @State private var suggestions: [String] = []
    @State private var count = 4
    private let ui = InterfacePreferences.shared
    private var horizontalInset: CGFloat { 40 }

    @State private var scroll: ScrollPosition
    @State private var initialOffset: CGFloat?

    // AppKit rebuilds the native tab list after sidebar customization. The
    // window owns these values so reordering never requests a new feed.
    @MainActor @Observable final class Model {
        var videos: [BiliVideoCard] = []
        @ObservationIgnored var received: [BiliVideoCard] = []
        @ObservationIgnored var receivedIDs: Set<String> = []
        var replacing = false
        var canContinue = true
        var freshIndex = 0
        var isLoading = false
        var errorMessage: String?
        var generation = 0
        @ObservationIgnored var savedOffset: CGFloat?
        @ObservationIgnored var initialRequest: Task<Void, Never>?
    }

    nonisolated static func columnCount(width: CGFloat, scale: CGFloat) -> Int {
        // Width is the actual split-view detail after sidebar, margins and
        // scroller. The preferred width includes the two nine-point insets.
        let minimum = 221 * max(1, min(1.19, scale))
        return min(5, max(2, Int((width + 14) / (minimum + 14))))
    }
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 14, alignment: .top), count: count)
    }

    public init() { self.init(model: Model()) }
    init(model: Model) {
        _model = State(initialValue: model)
        _initialOffset = State(initialValue: model.savedOffset)
        _scroll = State(initialValue: model.savedOffset.map { ScrollPosition(y: $0) } ?? ScrollPosition(edge: .top))
    }

    public var body: some View {
        let inset = horizontalInset
        let scale = CGFloat(ui.fontScale)
        ScrollView {
            if !model.replacing && model.videos.isEmpty && (model.errorMessage != nil || model.freshIndex > 0) {
                ContentUnavailableView {
                    Label(model.errorMessage == nil ? "本页推荐已过滤" : "加载推荐失败",
                          systemImage: model.errorMessage == nil ? "line.3.horizontal.decrease.circle" : "wifi.exclamationmark")
                } description: {
                    Text(model.errorMessage ?? "可以换一批，或在设置的「内容」中调整屏蔽规则。")
                } actions: {
                    Button(model.errorMessage == nil ? "换一批" : "重试") { Task { await refreshFeed() } }
                        .buttonStyle(.glassProminent).tint(BiliTheme.pink)
                }.padding(.top, 80)
            } else {
                LazyVGrid(columns: columns, spacing: 18) {
                    if model.replacing || model.videos.isEmpty {
                        ForEach(0..<(count * 4), id: \.self) { _ in HomePlaceholder() }
                    } else {
                        let trigger = model.videos.suffix(count + 2).first?.id
                        ForEach(model.videos.enumerated(), id: \.element.id) { index, video in
                            VideoCardView(video: video).equatable()
                                .previewArrival(index)
                                .onAppear {
                                    if trigger == video.id && model.canContinue {
                                        Task { await loadMore() }
                                    }
                                }
                        }
                    }
                }
                .padding(.horizontal, horizontalInset)
                .padding(.top, 16)
                .padding(.bottom, 24)
                .background {
                    FeedPositionTracker(offset: initialOffset, model: model, store: appStore) {
                        self.initialOffset = nil
                    }.allowsHitTesting(false)
                }
                if !model.replacing && !model.videos.isEmpty {
                    if model.isLoading { ProgressView().controlSize(.small).padding() }
                    else if !model.canContinue || model.errorMessage != nil {
                        Button("继续加载") { Task { await loadMore() } }.buttonStyle(.glass)
                    }
                }
            }
        }
        .onGeometryChange(for: Int.self) { proxy in
            Self.columnCount(width: proxy.size.width - 2 * inset, scale: scale)
        } action: { count = $0 }
#if BILI_TEST
        .onChange(of: count, initial: true) { _, n in ExperienceCheck.homeColumnCount = n }
        .onAppear { ExperienceCheck.searchText = $query }
        .onChange(of: suggestions) { _, matches in ExperienceCheck.matches = matches }
#endif
        .onDisappear { appStore.scrollFeed(false) }
        .onChange(of: ui.recommendations) { _, rule in
            model.videos = model.received.filter(rule.allows)
            model.canContinue = true
            scroll.scrollTo(edge: .top)
        }
        .scrollPosition($scroll)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .background(BiliTheme.ambientCanvas)
        .navigationTitle("")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Group {
                    if let mark = NSImage(named: "HomeWordmark") {
                        Image(nsImage: mark).renderingMode(.original).resizable()
                            .scaledToFit().frame(width: 68, height: 31)
                    } else {
                        Text("bilibili")
                            .headingFont(.system(size: 23, weight: .black, design: .rounded))
                            .tracking(-1.15)
                            .foregroundStyle(ClientAccent.sakura.color)
                    }
                }
                .accessibilityLabel("哔哩哔哩")
            }.sharedBackgroundVisibility(.hidden)
        }
        .searchable(text: $query, placement: InterfacePreferences.shared.homeSearch == .centered ? .toolbarPrincipal : .toolbar, prompt: "搜索视频、UP 主或番剧")
        .searchSuggestions {
            ForEach(suggestions, id: \.self) { tip in
                Label(tip, systemImage: "magnifyingglass").searchCompletion(tip)
            }
        }
        .task(id: query) {
            let current = query
            let term = current.trimmingCharacters(in: .whitespacesAndNewlines)
            suggestions = []
            guard !term.isEmpty else { return }
            do {
                try await Task.sleep(for: .milliseconds(125))
                let items = try await appStore.searchService.fetchSuggestions(term: term)
                guard current == query, !Task.isCancelled else { return }
                var seen = Set<String>()
                suggestions = Array(items.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(8))
            } catch { /* A failed suggestion never blocks a regular search. */ }
        }
        .onSubmit(of: .search) {
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty else { return }
            appStore.addSearchHistory(term)
            appStore.externalSearchTrigger = term
            appStore.selectedTab = .search
        }
        .pageRefresh { await refreshFeed() }
        .onAppear {
            // Search suggestions can remount the toolbar while the initial
            // request is running. The feed owns it until its generation ends.
            guard model.initialRequest == nil else { return }
            model.initialRequest = Task { @MainActor in
                defer { model.initialRequest = nil }
                await loadInitial()
            }
        }
    }

    private func loadInitial() async {
        guard model.received.isEmpty, !model.isLoading else {
            if !model.received.isEmpty { model.videos = model.received.filter(ui.recommendations.allows) }
            return
        }
        model.generation &+= 1
        model.savedOffset = nil
        initialOffset = nil
        scroll.scrollTo(edge: .top)
        model.videos.removeAll()
        model.freshIndex = 0
        model.isLoading = false
        await refreshFeed()
    }

    private func refreshFeed() async {
        model.generation &+= 1
        model.isLoading = false
        model.replacing = true
        model.savedOffset = nil
        appStore.endCardHover()
        scroll.scrollTo(edge: .top)
#if BILI_TEST
        ExperienceCheck.note("feed placeholder requested")
#endif
        await load(page: model.freshIndex + 1, append: false)
    }

    private func loadMore() async {
        await load(page: model.freshIndex + 1, append: true)
    }

    private func load(page: Int, append: Bool) async {
        guard !model.isLoading else { return }
        let ticket = model.generation
        model.isLoading = true
        model.errorMessage = nil
        defer { if ticket == model.generation { model.isLoading = false; model.replacing = false } }
        do {
            let response = try await appStore.feedService.fetchHomeRecommendations(freshIndex: page, pageSize: 20)
            guard ticket == model.generation, !Task.isCancelled else { return }
            if !append {
                model.received.removeAll(keepingCapacity: true)
                model.receivedIDs.removeAll(keepingCapacity: true)
            }
            let unique = response.filter { model.receivedIDs.insert($0.id).inserted }
            model.received.append(contentsOf: unique)
            let visible = unique.filter(ui.recommendations.allows)
            if append { model.videos.append(contentsOf: visible) } else { model.videos = visible }
            model.canContinue = visible.count > count + 2
#if BILI_TEST
            ExperienceCheck.note("feed text \(model.videos.count) columns \(count)")
#endif
            model.freshIndex = page
            appStore.hero.warmCandidate = model.videos.first
            if model.received.isEmpty { model.errorMessage = "暂无视频，请稍后重试。" }
        } catch {
            guard ticket == model.generation, !Task.isCancelled else { return }
#if BILI_TEST
            ExperienceCheck.note("feed error \(type(of: error))")
#endif
            model.errorMessage = error.localizedDescription
            if !model.videos.isEmpty { appStore.showToast(error.localizedDescription) }
        }
    }
}

/// A restored ScrollPosition uses the lazy grid's estimated row heights.
/// Reconcile it once with the real AppKit clip after the grid is in a window.
private struct FeedPositionTracker: NSViewRepresentable {
    let offset: CGFloat?
    let model: HomeFeedView.Model
    let store: AppStore
    let didRestore: () -> Void

    /// Sample native scrolling at the screen cadence. Never invalidate
    /// the SwiftUI grid for a new offset, and stop sampling when idle.
    final class Anchor: NSView {
        weak var store: AppStore?
        weak var model: HomeFeedView.Model?
        weak var clip: NSClipView?
        var restore: ((NSScrollView) -> Void)?
        private var ticker: CADisplayLink?
        private var lastChange = 0.0

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopTracking()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, let scroll = self.enclosingScrollView else { return }
                let action = self.restore
                self.restore = nil
                action?(scroll)
                self.clip = scroll.contentView
                scroll.contentView.postsBoundsChangedNotifications = true
                NotificationCenter.default.addObserver(self, selector: #selector(self.moved),
                    name: NSView.boundsDidChangeNotification, object: scroll.contentView)
            }
        }

        @objc private func moved() {
            guard store?.selectedTab == .home, let clip, !clip.inLiveResize, window != nil else { return }
            lastChange = CACurrentMediaTime()
            guard ticker == nil else { return }
            let link = displayLink(target: self, selector: #selector(sync))
            let fps = Float(max(1, min(120, window?.screen?.maximumFramesPerSecond ?? 60)))
            link.preferredFrameRateRange = .init(minimum: fps, maximum: fps, preferred: fps)
            ticker = link
            store?.scrollFeed(true)
            link.add(to: .main, forMode: .common)
        }
        @objc private func sync() {
            if let clip, let scroll = enclosingScrollView, store?.selectedTab == .home {
                let y = clip.bounds.minY
                model?.savedOffset = y > -scroll.contentInsets.top + 0.5 ? y : nil
            }
            if CACurrentMediaTime() - lastChange > 0.09 || window == nil || store?.selectedTab != .home {
                finishScrolling()
            }
        }
        private func finishScrolling() {
            guard let link = ticker else { return }
            link.invalidate()
            ticker = nil
            store?.scrollFeed(false)
        }
        func stopTracking() {
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: clip)
            finishScrolling()
            clip = nil
        }
    }
    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.model = model
        anchor.store = store
        if let offset {
            anchor.restore = { native in
                defer { didRestore() }
                let clip = native.contentView
#if BILI_TEST
                ExperienceCheck.note("restore offset \(offset) clip \(clip.bounds.minY)")
#endif
                guard abs(clip.bounds.minY - offset) > 0.5, !native.inLiveResize else { return }
                clip.scroll(to: NSPoint(x: clip.bounds.minX, y: offset))
                native.reflectScrolledClipView(clip)
            }
        }
        return anchor
    }
    func updateNSView(_ view: Anchor, context: Context) {}
    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.stopTracking() }
}

private struct HomePlaceholder: View {
    private var scale: CGFloat { InterfacePreferences.shared.previewScale * InterfacePreferences.shared.fontScale }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            RoundedRectangle(cornerRadius: 11).fill(.quaternary).aspectRatio(16 / 9, contentMode: .fit)
            VStack(alignment: .leading, spacing: 8) {
                Capsule().fill(.quaternary).frame(height: 10 * scale)
                Capsule().fill(.quaternary).frame(width: 124, height: 10 * scale)
                Capsule().fill(.quaternary).frame(width: 76, height: 8 * scale)
            }.frame(height: 58 * scale, alignment: .top)
        }
        .padding(9).background(BiliTheme.cardBackground, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityHidden(true)
#if BILI_TEST
        .onAppear { ExperienceCheck.note("placeholder visible") }
#endif
    }
}
