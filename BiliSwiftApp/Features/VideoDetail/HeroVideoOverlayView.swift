import AppKit
import BiliCore
import Observation
import OSLog
import SwiftUI

public struct BiliPrefetchedVideoBundle: Sendable {
    public let detail: BiliVideoDetail
    public let comments: CommentsPage?
}

/// Hover + click prefetcher with decoupled detail & comment caches, deduplicated in-flight tasks,
/// 180s TTL, and automatic background thumbnail pre-decoding (`ImageIO`).
@MainActor
public final class BiliVideoPrefetcher {
    public static let shared = BiliVideoPrefetcher()

    private struct CachedDetail {
        let detail: BiliVideoDetail
        let fetchedAt: Date
    }

    private struct CachedComments {
        let page: CommentsPage
        let fetchedAt: Date
    }

    private var detailCache: [String: CachedDetail] = [:]
    private var commentsCache: [Int64: CachedComments] = [:]
    private var detailInFlight: [String: Task<BiliVideoDetail?, Never>] = [:]
    private var commentsInFlight: [Int64: Task<CommentsPage?, Never>] = [:]
    private var hoverDebounceTasks: [String: Task<Void, Never>] = [:]

    private let cacheTTL: TimeInterval = 180
    private let maxCacheCount = 48

    func invalidateDetail(_ bvid: String) { detailCache.removeValue(forKey: bvid) }

    public func cachedDetail(for bvid: String) -> BiliVideoDetail? {
        guard let entry = detailCache[bvid] else { return nil }
        if Date().timeIntervalSince(entry.fetchedAt) > cacheTTL {
            detailCache.removeValue(forKey: bvid)
            return nil
        }
        return entry.detail
    }

    public func cachedComments(for aid: Int64) -> CommentsPage? {
        guard aid > 0, let entry = commentsCache[aid] else { return nil }
        if Date().timeIntervalSince(entry.fetchedAt) > cacheTTL {
            commentsCache.removeValue(forKey: aid)
            return nil
        }
        return entry.page
    }

    public func cachedBundle(for bvid: String, aid: Int64 = 0) -> BiliPrefetchedVideoBundle? {
        guard let detail = cachedDetail(for: bvid) else { return nil }
        let resolvedAID = aid > 0 ? aid : detail.view.aid
        return BiliPrefetchedVideoBundle(detail: detail, comments: cachedComments(for: resolvedAID))
    }

    /// Starts prefetching detail, tags, related thumbnails, and UP avatar after a 60ms hover pause.
    public func scheduleHoverPrefetch(video: BiliVideoCard, appStore: AppStore) {
        let bvid = video.bvid
        guard !bvid.isEmpty else { return }
        if cachedDetail(for: bvid) != nil || detailInFlight[bvid] != nil { return }

        hoverDebounceTasks[bvid]?.cancel()
        hoverDebounceTasks[bvid] = Task { @MainActor [weak self, weak appStore] in
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, let self, let appStore else { return }
            self.hoverDebounceTasks.removeValue(forKey: bvid)
            self.startPrefetch(video: video, appStore: appStore)
        }
    }

    public func cancelHoverPrefetch(bvid: String) {
        hoverDebounceTasks[bvid]?.cancel()
        hoverDebounceTasks.removeValue(forKey: bvid)
    }

    public func startPrefetch(
        video: BiliVideoCard,
        appStore: AppStore
    ) {
        let bvid = video.bvid
        hoverDebounceTasks[bvid]?.cancel()
        hoverDebounceTasks.removeValue(forKey: bvid)

        BiliDecodedImageStore.shared.prefetch(url: video.ownerFaceURL, preset: .avatar)
        BiliDecodedImageStore.shared.prefetch(url: video.coverURL, preset: .card)

        // Build the comment tree and request the first page only on demand.
        _ = detailFetchTask(bvid: bvid, appStore: appStore)
    }

    public func detailFetchTask(bvid: String, appStore: AppStore) -> Task<BiliVideoDetail?, Never> {
        if let cached = cachedDetail(for: bvid) {
            return Task { cached }
        }
        if let existing = detailInFlight[bvid] {
            return existing
        }

        let videoService = appStore.videoService
        let task = Task<BiliVideoDetail?, Never> { @MainActor [weak self] in
            defer { self?.detailInFlight.removeValue(forKey: bvid) }
            guard let detail = try? await videoService.fetchVideoDetail(bvid: bvid) else { return nil }
            self?.storeDetail(detail, for: bvid)

            BiliDecodedImageStore.shared.prefetch(url: detail.view.owner.avatarURL, preset: .avatar)
            for item in detail.related.prefix(8) {
                BiliDecodedImageStore.shared.prefetch(url: item.coverURL, preset: .card)
            }
            return detail
        }
        detailInFlight[bvid] = task
        return task
    }

    public func commentsFetchTask(aid: Int64, appStore: AppStore) -> Task<CommentsPage?, Never> {
        guard aid > 0 else { return Task { nil } }
        if let cached = cachedComments(for: aid) {
            return Task { cached }
        }
        if let existing = commentsInFlight[aid] {
            return existing
        }

        let commentService = appStore.commentService
        let task = Task<CommentsPage?, Never> { @MainActor [weak self] in
            defer { self?.commentsInFlight.removeValue(forKey: aid) }
            guard let page = try? await commentService.fetchComments(
                oid: aid,
                type: 1,
                sortMode: .hot,
                nextCursor: 0
            ) else { return nil }
            self?.storeComments(page, for: aid)
            return page
        }
        commentsInFlight[aid] = task
        return task
    }

    private func storeDetail(_ detail: BiliVideoDetail, for bvid: String) {
        if detailCache.count >= maxCacheCount,
           let oldestKey = detailCache.min(by: { $0.value.fetchedAt < $1.value.fetchedAt })?.key {
            detailCache.removeValue(forKey: oldestKey)
        }
        detailCache[bvid] = CachedDetail(detail: detail, fetchedAt: Date())
    }

    private func storeComments(_ page: CommentsPage, for aid: Int64) {
        if commentsCache.count >= maxCacheCount,
           let oldestKey = commentsCache.min(by: { $0.value.fetchedAt < $1.value.fetchedAt })?.key {
            commentsCache.removeValue(forKey: oldestKey)
        }
        commentsCache[aid] = CachedComments(page: page, fetchedAt: Date())
    }
}



struct WatchLayout {
    let width: CGFloat
    let sidebar: CGFloat
    static let margin: CGFloat = 16
    static let gap: CGFloat = 16
    static let top: CGFloat = 8
    init(_ size: CGSize) {
        let available = max(1, size.width - Self.margin * 2 - Self.gap)
        let ideal = min(available * 0.69, max(500, (size.height - 211) * 16 / 9))
        width = max(1, min(available - 274, ideal)).rounded()
        sidebar = max(1, available - width)
    }
    var stage: CGRect { CGRect(x: Self.margin, y: Self.top, width: width, height: width * 9 / 16) }
}

/// All the coordinates for a flight are in one flipped, screen-aligned canvas.
struct WatchFlight {
    let canvas: CGRect
    let cover: CGRect
    let goal: CGRect
    let content: CGRect
    let stage: CGRect

    @MainActor init?(source: HeroCardSource, videoID: String, owner: NSWindow, target: NSWindow,
                     contentView: NSView, inline: NSView?) {
        guard source.mounted, source.representedID == videoID,
              let probe = source.cover, probe.window === owner, !probe.isHiddenOrHasHiddenAncestor,
              owner.isVisible, !owner.isMiniaturized, probe.bounds.width > 1, probe.bounds.height > 1,
              let screen = owner.screen, screen === target.screen else { return nil }
        // Recompute on the way back. Grid row, column, scroll position and
        // even the main window frame may have changed during playback.
        let image = owner.convertToScreen(probe.convert(probe.bounds, to: nil))
        let visible = owner.convertToScreen(probe.convert(probe.visibleRect, to: nil))
            .intersection(owner.convertToScreen(owner.contentLayoutRect)).intersection(screen.frame)
        guard visible.width > image.width * 0.5, visible.height > image.height * 0.45 else { return nil }
        let end = target.frame
        let body = target.convertToScreen(contentView.convert(contentView.bounds, to: nil))
        guard body.width > 1, body.height > 1 else { return nil }
        let region = image.union(end).insetBy(dx: -56, dy: -72).integral
        func flipped(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX - region.minX, y: region.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
        canvas = region
        cover = flipped(image)
        goal = flipped(end)
        content = flipped(body)
        if let inline, inline.window === target, inline.bounds.width > 1, inline.bounds.height > 1 {
            // The user can move and resize the independent window while it
            // plays. Sample the live layer before detaching the hosting view.
            stage = flipped(target.convertToScreen(inline.convert(inline.bounds, to: nil)))
        } else {
            var layout = WatchLayout(body.size).stage
            // Match NSHostingView's backing-pixel alignment at fractional
            // 16:9 heights, including non-Retina external displays.
            let scale = max(1, target.backingScaleFactor)
            layout.size.height = (layout.height * scale).rounded() / scale
            stage = layout.offsetBy(dx: content.minX, dy: content.minY)
        }
    }
}

@MainActor @Observable
final class HeroPlaybackSession {
    @ObservationIgnored var source: HeroCardSource?
    @ObservationIgnored var sourceTab: RootTabView.TabID?
    let original: BiliVideoCard
    let originalCover: CGImage?
    let rankBadge: Int?
    let player: BiliPlayerController
    @ObservationIgnored var launchedCID: Int64?
    @ObservationIgnored var detailTask: Task<Void, Never>?
    func cancelLoad() {
        detailTask?.cancel()
        detailTask = nil
    }
    let preparing: Bool
    var revision = 0
    struct Visit {
        let card: BiliVideoCard
        let position: Double
        let playing: Bool
    }
    var previous: [Visit] = []
    @ObservationIgnored var restoring: Visit?
    var current: BiliVideoCard
    var space: (mid: Int64, name: String?)?
    init(source: HeroCardSource?, video: BiliVideoCard, rankBadge: Int?, player: BiliPlayerController, preparing: Bool = false) {
        self.preparing = preparing
        self.player = player
        self.source = source
        original = video
        current = video
        self.rankBadge = rankBadge
        originalCover = BiliDecodedImageStore.shared.cgImage(forOriginalURL: video.coverURL)
        player.ownsWindowShortcuts = true
        player.setPresentationReady(false)
    }
}

/// A real document window owns playback. During a zoom the same NSHostingView
/// visits a borderless, noninteractive canvas so it can cross window edges.
@MainActor @Observable
public final class BiliHeroPresentationController: NSObject, NSWindowDelegate, NSToolbarDelegate {
    enum Phase { case idle, staging, opening, expanded, closing }
    private(set) var phase: Phase = .idle
    private(set) var session: HeroPlaybackSession?
    @ObservationIgnored weak var host: NSView?
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var preparedWindow: NSWindow?
    @ObservationIgnored var warmCandidate: BiliVideoCard?
    @ObservationIgnored private var preparedPage: NSHostingView<HeroWindowSurface>?
    @ObservationIgnored private var preparedPlayer: BiliPlayerController?
    @ObservationIgnored private var transit: WatchTransitionWindow?
    @ObservationIgnored private var page: NSView?
    @ObservationIgnored private var displayLink: CADisplayLink?
    @ObservationIgnored private var escapeMonitor: Any?
    @ObservationIgnored private var firstFrameLogged = false
    @ObservationIgnored private var pendingFlight = false
    @ObservationIgnored private weak var appStore: AppStore?
#if BILI_TEST
    var measurement: ((String, Double) -> Void)?
#endif
    private func mark(_ event: String) {
        let elapsed = (CACurrentMediaTime() - clickTime) * 1000
        logger.notice("\(event, privacy: .public) +\(elapsed, format: .fixed(precision: 1), privacy: .public) ms")
#if BILI_TEST
        measurement?(event, elapsed)
#endif
    }
    func frameReady(in session: HeroPlaybackSession) {
        guard self.session === session, !firstFrameLogged, phase == .expanded,
              session.player.isVideoFrameReady else { return }
        firstFrameLogged = true
        mark("firstVideoFrame")
    }
    @ObservationIgnored private var needsLift = false
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var clickTime = 0.0
    private let logger = Logger(subsystem: "com.biliswift.app", category: "WatchWindow")
    @ObservationIgnored private var closeAfterSpace = false
    @ObservationIgnored private var recordedMove = false
    @ObservationIgnored private var lastFrame: CGRect?
    @ObservationIgnored private weak var backItem: NSToolbarItem?
    private static let back = NSToolbarItem.Identifier("WatchBack")
    private static let browser = NSToolbarItem.Identifier("WatchSafari")
    private static let copyLink = NSToolbarItem.Identifier("WatchCopyURL")

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1100, height: 690),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.delegate = self
        window.animationBehavior = .none
        window.collectionBehavior = [.fullScreenPrimary, .managed]
        window.contentMinSize = CGSize(width: 840, height: 515)
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        let bar = NSToolbar(identifier: "WatchToolbar")
        bar.delegate = self
        bar.displayMode = .iconOnly
        window.toolbar = bar
        return window
    }

    /// After the home feed's first reveal, let AppKit and AVFoundation resolve
    /// the native toolbar, video layer and glass controls. No item or media URL
    /// is attached until a user actually chooses a video.
    func prepareWindow(appStore: AppStore) {
        guard phase == .idle, preparedWindow == nil, host?.window != nil else { return }
        let window = makeWindow()
        window.isExcludedFromWindowsMenu = true
        window.appearance = appStore.videoColorScheme.flatMap { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) }
        preparedWindow = window
        let player = BiliPlayerController()
        preparedPlayer = player
        // Lay out the same view hierarchy at the final size in the idle
        // window. It owns no stream and runs no detail task until selection.
        // Replacing the root value reuses the native scroll views and glass.
        guard let candidate = warmCandidate else { return }
        sizeWindow(window)
        let preview = HeroPlaybackSession(source: nil, video: candidate, rankBadge: nil, player: player, preparing: true)
        let hosting = makePage(HeroWindowSurface(appStore: appStore, session: preview, hero: self))
        hosting.frame = window.contentView?.bounds ?? .zero
        window.contentView?.addSubview(hosting)
        hosting.layoutSubtreeIfNeeded()
        hosting.removeFromSuperview()
        preparedPage = hosting
    }

    private func makePage(_ surface: HeroWindowSurface) -> NSHostingView<HeroWindowSurface> {
        let hosting = NSHostingView(rootView: surface)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.autoresizingMask = [.width, .height]
        return hosting
    }

    private func sizeWindow(_ window: NSWindow) {
        let main = host?.window
        let screen = main?.screen ?? NSScreen.main
        if let area = screen?.visibleFrame {
            let anchor = main?.frame ?? area
            let width = min(area.width, max(900, min(1320, anchor.width * 0.91)))
            let height = min(area.height, max(590, min(900, anchor.height * 0.93)))
            let centered = CGRect(x: anchor.midX - width / 2, y: anchor.midY - height / 2, width: width, height: height)
            let target = lastFrame.flatMap { area.contains($0) ? $0 : nil } ?? centered
            window.setFrame(window.constrainFrameRect(target.integral, to: screen), display: false)
        }
        if window.contentView == nil { window.contentView = NSView(frame: window.contentLayoutRect) }
        window.contentView?.superview?.layoutSubtreeIfNeeded()
    }

    // A lazy grid may remount the same video after scrolling. Match its
    // original tab and identity, never its former row or array index.
    func reconnect(_ candidate: HeroCardSource, for video: BiliVideoCard, tab: RootTabView.TabID) {
        guard let session, let previous = session.source, phase == .expanded,
              session.sourceTab == tab, video.id == session.original.id else { return }
        if candidate !== previous {
            guard !previous.mounted || previous.representedID != session.original.id else { return }
            previous.tracking = false
            session.source = candidate
        }
        candidate.tracking = true
    }

    func open(_ video: BiliVideoCard, from source: HeroCardSource? = nil, rankBadge: Int? = nil, appStore: AppStore) {
        let received = CACurrentMediaTime()
        guard !video.bvid.isEmpty else { appStore.showToast("未找到这个视频"); return }
        if let session, let window, phase == .expanded {
            if source == nil || session.space != nil || window.styleMask.contains(.fullScreen) ||
                session.current.bvid == video.bvid || session.player.isFullscreen {
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(nil)
                select(video, in: session, appStore: appStore)
                return
            }
        }
        if session != nil { dismissImmediately() }
        recordedMove = false
        self.appStore = appStore
        clickTime = received
        firstFrameLogged = false
        mark("click")
        source?.pressFeedback()
        source?.tracking = true
        source?.launching = true
        appStore.endCardHover()
        let session = HeroPlaybackSession(source: source, video: video, rankBadge: rankBadge,
                                          player: preparedPlayer ?? BiliPlayerController())
        preparedPlayer = nil
        session.sourceTab = appStore.selectedTab
        self.session = session
        phase = .staging
        BiliVideoPrefetcher.shared.startPrefetch(video: video, appStore: appStore)
        // Begin media resolution in parallel with layout. Playback stays gated
        // until the window is interactive, including an interrupted opening.
        let cached = BiliVideoPrefetcher.shared.cachedDetail(for: video.bvid)?.view
        let cid = video.cid > 0 ? video.cid : cached?.cid ?? 0
        let aid = video.aid > 0 ? video.aid : cached?.aid ?? 0
        if cid > 0, aid > 0 {
            session.launchedCID = cid
            session.player.playVideo(bvid: video.bvid, aid: aid, cid: cid,
                quality: appStore.defaultQuality.rawValue, preferDASH: appStore.preferDASHPlayback,
                appStore: appStore)
        }
        let window = preparedWindow ?? makeWindow()
        preparedWindow = nil
        window.isExcludedFromWindowsMenu = false
        self.window = window
        updateTitle()
        applyAppearance(appStore.videoColorScheme)
        sizeWindow(window)
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 || event.keyCode == 49,
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return event }
            let handled = MainActor.assumeIsolated { () -> Bool in
                self?.handleWindowKey(code: event.keyCode, repeating: event.isARepeat, sender: event.window) == true
            }
            return handled ? nil : event
        }
        guard source != nil, let host, BiliMotion.enabled else {
            settle()
            return
        }
        attempt = 0
        pendingFlight = true
        // Commit the press to the feed before laying out the detail view.
        // The next native display callback also resolves newly inserted anchors.
        tick(on: host)
        Task { @MainActor [weak self, weak session] in
            // A delayed display callback must take the same measured path.
            // Never jump straight to the full window on a busy first frame.
            for _ in 0..<3 {
                try? await Task.sleep(for: .milliseconds(24))
                guard let self, let session, self.session === session, self.phase == .staging else { return }
                self.checkLayout()
            }
        }
    }

    func handleWindowKey(code: UInt16, repeating: Bool, sender: NSWindow?) -> Bool {
        if code == 53 && BiliFullscreenPlayerManager.shared.handleEscape(from: sender, repeating: repeating) { return true }
        guard let w = window, let sender, w.attachedSheet == nil,
              session?.player.isFullscreen != true,
              (sender === w || sender === transit || (phase != .expanded && sender === host?.window)) else { return false }
        if let editor = sender.firstResponder as? NSTextView, editor.isEditable {
            if code == 53, !editor.hasMarkedText() {
                sender.makeFirstResponder(nil)
                return true
            }
            return false
        }
        switch code {
        case 49:
            guard session?.space == nil, let player = session?.player else { return false }
            if !repeating { player.togglePlayPause() }
        case 53:
            guard !repeating else { return true }
            if w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) }
            else if session?.space != nil { navigateBack() }
            else { close() }
        default: return false
        }
        return true
    }

    fileprivate func applyAppearance(_ scheme: ColorScheme?) {
        let appearance = scheme.map { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) } ?? nil
        window?.appearance = appearance
        transit?.appearance = appearance
    }

    private func tick(on view: NSView) {
        displayLink?.invalidate()
        let link = view.displayLink(target: self, selector: #selector(checkLayout))
        let maximum = Float(min(120, view.window?.screen?.maximumFramesPerSecond ?? 60))
        link.preferredFrameRateRange = .init(minimum: min(maximum, 80), maximum: maximum, preferred: maximum)
        displayLink = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func checkLayout() {
        if phase == .opening || phase == .closing {
            guard let canvas = transit, let surface = canvas.contentView as? WatchTransitionView,
                  let progress = surface.expansion else { return }
            if phase == .closing {
                if progress < 0.15 { session?.source?.lifted = false }
                return
            }
            if needsLift {
                needsLift = false
                session?.source?.launching = false
                session?.source?.lifted = true
            }
            return
        }
        guard phase == .staging else { return }
        if pendingFlight {
            pendingFlight = false
            mark("feedbackDisplayTick")
        }
        attempt += 1
        if !presentFlight(), attempt >= 3 { settle() }
    }

    private func installPageIfNeeded() {
        guard page == nil, let appStore, let session else { return }
        let surface = HeroWindowSurface(appStore: appStore, session: session, hero: self)
        if let prepared = preparedPage {
            preparedPage = nil
            prepared.rootView = surface
            page = prepared
        } else { page = makePage(surface) }
    }

    private func presentFlight() -> Bool {
        installPageIfNeeded()
        guard let session, let source = session.source, let target = window, let owner = host?.window,
              let container = target.contentView, let page, session.sourceTab == appStore?.selectedTab else { return false }
        let opening = phase == .staging
        if opening && !target.isVisible {
            // AppKit may constrain a titled window when ordering it. Resolve
            // that frame, toolbar and content insets before measuring the flight.
            target.alphaValue = 0
            target.ignoresMouseEvents = true
            target.makeKeyAndOrderFront(nil)
        }
        target.contentView?.superview?.layoutSubtreeIfNeeded()
        owner.contentView?.layoutSubtreeIfNeeded()
        guard let flight = WatchFlight(source: source, videoID: session.original.id, owner: owner,
                                       target: target, contentView: container, inline: session.player.inlineSurface)
        else { return false }
        if phase == .staging { mark("anchorLayout") }
        let canvas = WatchTransitionWindow(contentRect: flight.canvas, styleMask: [.borderless], backing: .buffered, defer: false)
        canvas.animationBehavior = .none
        canvas.isReleasedWhenClosed = false
        canvas.isOpaque = false
        canvas.hasShadow = false
        canvas.backgroundColor = .clear
        canvas.ignoresMouseEvents = true
        canvas.appearance = target.appearance
        canvas.collectionBehavior = [.transient, .fullScreenAuxiliary]
        transit = canvas
        page.removeFromSuperview()
        if phase == .staging { mark("carrier") }
        let surface = WatchTransitionView(flight: flight, page: page, opening: phase != .closing)
        if phase == .staging { mark("pageLayout") }
        canvas.contentView = surface
        canvas.isExcludedFromWindowsMenu = true
#if BILI_TEST
        ExperienceCheck.flight(flight, opening: opening)
#endif
        if phase == .staging { mark("attach") }
        if opening { target.displayIfNeeded() }
        surface.carryTitle(from: container, opening: opening)
        canvas.orderFront(nil)
        if !opening, target.isKeyWindow, owner.isVisible { owner.makeKey() }
#if BILI_TEST
        ExperienceCheck.check(canvas.frame == flight.canvas, "canvas geometry \(canvas.frame) expected \(flight.canvas)")
#endif
        tick(on: surface)
        if phase == .closing {
            source.lifted = true
        } else {
            needsLift = true
            mark("zoomStart")
            animate(opening: true)
        }
        return true
    }

    private func settle() {
        installPageIfNeeded()
        guard let session, let window, let page, let container = window.contentView else { return }
        stopTicking()
        phase = .expanded
        // Commit both surfaces in one transaction. No placeholder, alternate
        // title or differently sized SwiftUI tree is substituted at handoff.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        page.removeFromSuperview()
        page.frame = container.bounds
        container.addSubview(page)
        page.layoutSubtreeIfNeeded()
        window.alphaValue = 1
        window.ignoresMouseEvents = false
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
        window.displayIfNeeded()
        let nativeButtons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let available = nativeButtons.filter { window.standardWindowButton($0)?.isEnabled == true }.count
        logger.notice("Native window controls enabled: \(available, privacy: .public)")
        removeCanvas()
        CATransaction.commit()
        mark("interactive")
        session.source?.launching = false
        session.source?.lifted = false
        session.player.setPresentationReady(true)
        frameReady(in: session)
    }

    private func removeCanvas() {
        transit?.orderOut(nil)
        transit?.contentView = nil
        transit?.close()
        transit = nil
    }
    private func stopTicking() {
        displayLink?.invalidate()
        displayLink = nil
    }

    func select(_ next: BiliVideoCard, in session: HeroPlaybackSession, appStore: AppStore, remember: Bool = true) {
        guard self.session === session, phase == .expanded else { return }
        if remember && session.current.bvid == next.bvid && (next.cid <= 0 || session.current.cid == next.cid) {
            if session.space != nil { navigateBack() }
            return
        }
        guard !next.bvid.isEmpty, !session.player.isFullscreen else { return }
        if remember {
            let clock = session.player.clock
            let stamp = clock.seekTarget ?? clock.currentTime
            session.previous.append(.init(card: session.current,
                position: stamp.isFinite && stamp > 0 && (clock.duration <= 0 || stamp < clock.duration - 0.25) ? stamp : 0,
                playing: session.player.wantsPlayback))
            session.restoring = nil
            if session.previous.count > 100 { session.previous.removeFirst() }
        }
        session.cancelLoad()
        session.launchedCID = nil
        session.player.stopCurrentItem()
        session.player.setPresentationReady(true)
        session.space = nil
        BiliVideoPrefetcher.shared.startPrefetch(video: next, appStore: appStore)
        window?.makeFirstResponder(nil)
        session.revision &+= 1
        session.current = next
        updateTitle()
    }

    fileprivate func showSpace(_ mid: Int64, name: String?) {
        session?.player.suspendForTransition()
        session?.space = (mid, name)
        updateTitle()
    }
    @objc func navigateBack() {
        guard let session, phase == .expanded, !session.player.isFullscreen else { return }
        if session.space != nil {
            session.space = nil
            session.player.setPresentationReady(true)
            updateTitle()
        } else if let store = appStore, let previous = session.previous.popLast() {
            session.restoring = previous
            select(previous.card, in: session, appStore: store, remember: false)
        }
    }
    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        close()
        return false
    }
    public func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === window { dismissImmediately() }
    }
    public func windowDidExitFullScreen(_ notification: Notification) {
        if closeAfterSpace { closeAfterSpace = false; close() }
    }
    public func windowWillStartLiveResize(_ notification: Notification) { session?.player.liveResize = true }
    public func windowDidEndLiveResize(_ notification: Notification) {
        session?.player.liveResize = false
        if let window { logger.notice("Resized to \(Int(window.frame.width), privacy: .public) × \(Int(window.frame.height), privacy: .public)") }
    }
    public func windowDidMove(_ notification: Notification) {
        if phase == .expanded, !recordedMove, let window, let main = host?.window, !main.frame.contains(window.frame) {
            recordedMove = true
            logger.notice("Independent window moved past main window")
        }
    }

    func close() {
        guard phase != .idle, phase != .closing, let window, let session else { return }
        if session.player.isFullscreen { BiliFullscreenPlayerManager.shared.exitFullscreen(); return }
        if window.styleMask.contains(.fullScreen) {
            closeAfterSpace = true
            window.toggleFullScreen(nil)
            return
        }
        session.player.suspendForTransition()
        session.source?.launching = false
        let wasOpen = phase == .expanded
        if phase == .opening, let surface = transit?.contentView as? WatchTransitionView,
           (surface.expansion ?? 0) < 0.04 {
            // No visible motion to reverse. Using the model layer here would
            // first reveal the full-size window for a frame.
            dismissImmediately()
            return
        }
        phase = .closing
        if !wasOpen, window.isVisible {
            window.orderOut(nil)
        }
        if !wasOpen && (transit == nil || !BiliMotion.enabled) { dismissImmediately(); return }
        if wasOpen {
            lastFrame = window.frame
            guard BiliMotion.enabled,
                  !window.isMiniaturized, presentFlight() else { dismissImmediately(); return }
            window.orderOut(nil)
        }
        if transit != nil { animate(opening: false) } else { dismissImmediately() }
    }

    private func animate(opening: Bool) {
        if opening {
            phase = .opening
        }
        guard let surface = transit?.contentView as? WatchTransitionView else {
            if opening { settle() } else { dismissImmediately() }
            return
        }
        let duration = BiliMotion.duration(opening ? 0.32 : 0.30)
        if !opening, let session { surface.returnLabels(for: session, duration: duration) }
        surface.run(opening: opening, duration: duration) { [weak self, weak session] in
            guard let self, let session, self.session === session else { return }
            if opening, self.phase == .opening { self.settle() }
            else if !opening, self.phase == .closing {
                self.dismissImmediately()
            }
        }
    }

    private func dismissImmediately() {
        stopTicking()
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        session?.cancelLoad()
        session?.player.teardown()
        session?.source?.launching = false
        session?.source?.lifted = false
        session?.source?.tracking = false
        page?.removeFromSuperview()
        page = nil
        removeCanvas()
        if let preparedPage, session != nil {
            preparedPage.removeFromSuperview()
            self.preparedPage = nil
        }
        if let old = window {
            window = nil
            old.delegate = nil
            old.toolbar?.delegate = nil
            old.close()
        }
        closeAfterSpace = false
        session = nil
        phase = .idle
        Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard let self, let store = self.appStore else { return }
            self.prepareWindow(appStore: store)
        }
    }

    func updateTitle(detail: VideoViewInfo? = nil) {
        guard let session else { return }
        let video = session.current
        window?.title = session.space?.name ?? detail?.title ?? video.title
        window?.subtitle = session.space == nil
            ? [detail?.owner.name ?? video.ownerName, video.bvid].filter { !$0.isEmpty }.joined(separator: " · ") : "UP 主空间"
        backItem?.isEnabled = session.space != nil || !session.previous.isEmpty
        backItem?.toolTip = session.space != nil ? "返回视频" : "上一个视频"
    }
    @objc private func openInBrowser() { if let url = webURL { NSWorkspace.shared.open(url) } }
    @objc private func copyURL() {
        guard let url = webURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([url as NSURL])
    }
    private var webURL: URL? {
        guard let session else { return nil }
        if let space = session.space { return URL(string: "https://space.bilibili.com/\(space.mid)") }
        return URL(string: "https://www.bilibili.com/video/\(session.current.bvid)/")
    }
    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.back, .flexibleSpace, Self.copyLink, Self.browser]
    }
    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.back, .flexibleSpace, Self.copyLink, Self.browser]
    }
    public func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                        willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        let symbol: String
        item.target = self
        switch id {
        case Self.back:
            symbol = "chevron.backward"
            item.label = "返回"
            item.action = #selector(navigateBack)
            item.isNavigational = true
            item.autovalidates = false
            item.isEnabled = session?.space != nil || session?.previous.isEmpty == false
            backItem = item
        case Self.browser:
            symbol = "safari"
            item.label = "在浏览器中打开"
            item.action = #selector(openInBrowser)
        case Self.copyLink:
            symbol = "link"
            item.label = "复制链接"
            item.action = #selector(copyURL)
        default: return nil
        }
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: item.label)
        item.toolTip = item.label
        return item
    }
}

private struct HeroWindowSurface: View {
    let appStore: AppStore
    let session: HeroPlaybackSession
    let hero: BiliHeroPresentationController

    var body: some View {
        watchPage
            .environment(appStore)
            .biliFont(.body)
            .tint(BiliTheme.pink)
            .coordinateSpace(name: "biliHeroHost")
            .onChange(of: appStore.videoColorScheme) { _, scheme in
                if !session.preparing { hero.applyAppearance(scheme) }
            }
    }

    private var watchPage: some View {
        let video = session.current
        let bundle = session.preparing ? nil : BiliVideoPrefetcher.shared.cachedBundle(for: video.bvid, aid: video.aid)
        return VideoDetailView(
            bvid: video.bvid, initialCID: video.cid > 0 ? video.cid : nil, initialTitle: video.title,
            initialVideoCard: video, preloadedDetail: bundle?.detail, preloadedComments: bundle?.comments,
            heroSession: session, onSelectRelatedVideo: { hero.select($0, in: session, appStore: appStore) },
            onOpenUserSpace: { mid, name in hero.showSpace(mid, name: name) }
        )
        .id(session.revision)
        .overlay {
            if let space = session.space {
                UserSpaceView(mid: space.mid, initialName: space.name)
                    .background(BiliTheme.ambientCanvas)
            }
        }
        .overlay(alignment: .top) {
            if let toast = appStore.toastMessage {
                Text(toast).biliFont(.callout).padding(12).glassEffect(in: Capsule()).allowsHitTesting(false)
            }
        }
        .background(BiliTheme.ambientCanvas)
    }
}

/// List and activity rows use the same watch window, without inventing a grid origin.
struct WatchLink<Label: View>: View {
    @Environment(AppStore.self) private var store
    let video: BiliVideoCard
    @ViewBuilder var label: () -> Label
    init(_ video: BiliVideoCard, @ViewBuilder label: @escaping () -> Label) {
        self.video = video
        self.label = label
    }
    init(bvid: String, cid: Int64 = 0, title: String? = nil, cover: URL? = nil,
         @ViewBuilder label: @escaping () -> Label) {
        self.init(BiliVideoCard(aid: 0, bvid: bvid, cid: cid, title: title ?? bvid, coverURL: cover,
                                duration: 0, ownerMid: 0, ownerName: ""), label: label)
    }
    var body: some View {
        Button { store.hero.open(video, appStore: store) } label: {
            label().frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(video.bvid.isEmpty)
    }
}
