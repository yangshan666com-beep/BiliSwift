import AVFoundation
import CoreImage
import BiliCore
import Observation
import SwiftUI

@MainActor @Observable
public final class BiliPlaybackClock {
    public var currentTime: Double = 0
    public var duration: Double = 0
    // Keep the scrubber detached from the previous AVSynchronizedLayer time
    // until the current item's seek and its presentation clock agree.
    var seekTarget: Double?
    var pinnedRatio: Double? {
        guard let seekTarget, duration > 0 else { return nil }
        return min(1, max(0, seekTarget / duration))
    }
}

/// One owner across video, live, and PGC. Reserve the item synchronously in
/// the click handler: a late network reply can never acquire audio ownership.
@MainActor @Observable
public final class BiliPlayerController {
    private static weak var active: BiliPlayerController?
    static var hasActiveItem: Bool { active?.player.currentItem != nil }
    @ObservationIgnored public private(set) lazy var player = AVPlayer()
    public let clock = BiliPlaybackClock()
    private let assetFactory = BiliMediaAssetFactory()
    private(set) var previewSource: SeekPreviewSource?
    private(set) var qualityChanging = false
    private(set) var videoSize: CGSize = .zero
    @ObservationIgnored private var qualityTask: Task<Void, Never>?
    @ObservationIgnored private var sizeObserver: NSKeyValueObservation?
    @ObservationIgnored private var pendingSeek: Double?
    @ObservationIgnored private var seekID = 0
    @ObservationIgnored private var seekLanding: Task<Void, Never>?
    var scrubbing = false
    var optionsVisible = false
    @ObservationIgnored var ownsWindowShortcuts = false
    @ObservationIgnored weak var inlineSurface: NSView?
    var showsPause: Bool { wantsPlayback && streamError == nil }

    public private(set) var isPlaying = false
    public private(set) var isBuffering = false
    public private(set) var wantsPlayback = false
    public private(set) var isVideoFrameReady = false
    public private(set) var surfaceVersion = 0
    public var isFullscreen = false
    var liveResize = false
    var fullScreenSettled = false
    var fullscreenDockVisible = false
    var fullscreenDockHeight: CGFloat { fullscreenDockVisible ? 90 : 0 }
    // A layer belongs to one item generation. A departed SwiftUI host must
    // never take the new item's layer when its old update runs late.
    @ObservationIgnored private(set) var picture = AVPlayerLayer()
    @ObservationIgnored weak var cinemaSurface: NSView?
    @ObservationIgnored private var pictureCheck: Task<Void, Never>?
    var currentSurface: NSView? { isFullscreen ? cinemaSurface : inlineSurface }
    var attachedPicture: Bool {
        guard let view = currentSurface, view.window != nil, let host = view.layer,
              view.bounds.width > 1, view.bounds.height > 1 else { return false }
        return picture.superlayer === host && picture.player === player && !picture.isHidden
    }

    private func renewPicture() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.player = nil
        picture.removeFromSuperlayer()
        picture = AVPlayerLayer(player: player)
        picture.videoGravity = .resizeAspect
        isVideoFrameReady = false
        surfaceVersion &+= 1
        CATransaction.commit()
    }

    private func watchPicture(_ token: Int) {
        pictureCheck?.cancel()
        pictureCheck = Task { @MainActor [weak self] in
            // Match AVPlayerLayer readiness to a visible, mounted surface.
            // Retry once on a stalled video output even if audio is advancing.
            for pass in 0..<12 {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                guard let self, self.isCurrent(token), let item = self.player.currentItem,
                      self.ownsWindowShortcuts else { return }
                guard self.presentationReady, item.status == .readyToPlay, !self.seekingToResume,
                      let view = self.currentSurface, view.window != nil else { continue }
                if self.attachedPicture && self.picture.isReadyForDisplay {
                    self.setSurfaceReady(true, version: self.surfaceVersion, fullscreen: self.isFullscreen)
                    return
                }
                if !self.attachedPicture { view.needsLayout = true }
                if pass == 5 && (!self.attachedPicture || self.player.currentTime().seconds > 0.1) {
                    self.renewPicture()
                }
            }
        }
    }
    @ObservationIgnored private var frameOutput: AVPlayerItemVideoOutput?
    private static let renderContext = CIContext(options: [.cacheIntermediates: false])
    private(set) var transitionStill: CGImage?

    private(set) var qualityStill: CGImage?

    func holdFrame() { transitionStill = currentFrame() ?? transitionStill }

    private func currentFrame() -> CGImage? {
        guard let frameOutput else { return nil }
        // The display time can trail AVPlayer's clock by a frame. On a paused
        // stream either time may be the last sample available from the output.
        let displayTime = frameOutput.itemTime(forHostTime: CACurrentMediaTime())
        guard let frame = frameOutput.pixelBufferAndDisplayTime(forItemTime: displayTime).pixelBuffer
                ?? frameOutput.pixelBufferAndDisplayTime(forItemTime: player.currentTime()).pixelBuffer else { return nil }
        return frame.withUnsafeBuffer { buffer -> CGImage? in
            let input = CIImage(cvPixelBuffer: buffer)
            return Self.renderContext.createCGImage(input, from: input.extent)
        }
    }

    func releaseFrame() { transitionStill = nil }
    public private(set) var playbackRate: Float = 1
    public private(set) var volume: Float = 1
    public private(set) var isMuted = false
    public private(set) var availableQualities: [PlayURLResult.SupportFormat] = []
    public private(set) var currentQuality = VideoQuality.q1080p.rawValue
    public private(set) var usingDASH = false
    public private(set) var streamError: String?
    public private(set) var subtitles: [SubtitleCue] = []
    public private(set) var availableSubtitleTracks: [PlayerV2Info.SubtitleContainer.Track] = []
    public private(set) var activeSubtitleTrackID: Int64?
    @ObservationIgnored private var subtitleRevision = 0
    public private(set) var viewPoints: [PlayerV2Info.ViewPoint] = []
    var danmakuRevision = 0
    public private(set) var danmakus: [DanmakuItem] = [] {
        didSet { danmakuRevision &+= 1 }
    }

    @ObservationIgnored private var dashLoader: BiliDASHResourceLoader?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var itemStatus: NSKeyValueObservation?
    @ObservationIgnored private var transportStatus: NSKeyValueObservation?
    @ObservationIgnored private var ended: NSObjectProtocol?
    @ObservationIgnored private var startupTask: Task<Void, Never>?
    @ObservationIgnored private var standbyTask: Task<Void, Never>?
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var extrasTask: Task<Void, Never>?
    @ObservationIgnored private var heartbeatTask: Task<Void, Never>?
    @ObservationIgnored private var danmakuTask: Task<Void, Never>?
    @ObservationIgnored private var requestedSegment = 0
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var contentGeneration = 0
    @ObservationIgnored private var presentationReady = true
    @ObservationIgnored private var seekingToResume = false
    @ObservationIgnored private var deferredSurfaceReady = false
    @ObservationIgnored private var activeCID: Int64?
    @ObservationIgnored private weak var store: AppStore?
    @ObservationIgnored private var fallback: (() -> Void)?
    @ObservationIgnored private var retry: (() -> Void)?

    public init() {}

    public func activeSubtitleText(at time: Double) -> String? {
        guard !subtitles.isEmpty else { return nil }
        return subtitles.first(where: { time >= $0.from && time <= $0.to })?.content
    }

    func setPresentationReady(_ ready: Bool) {
        presentationReady = ready
        if ready { startIfPossible() }
    }

    /// Pause synchronously but keep the item and its last frame through the
    /// reverse transition. Late completions still need presentationReady.
    func suspendForTransition() {
        presentationReady = false
        player.pause()
        isPlaying = false
    }

    func setSurfaceReady(_ ready: Bool, version: Int, fullscreen: Bool) {
        guard surfaceVersion == version, fullscreen == isFullscreen, player.currentItem != nil,
              !ready || attachedPicture else { return }
        // A replacement item can become displayable at time zero *before*
        // its seek finishes. Keep the last rendered frame over the new layer.
        deferredSurfaceReady = ready && seekingToResume && !isVideoFrameReady
        guard !deferredSurfaceReady else { return }
        isVideoFrameReady = ready
        if ready {
            startupTask?.cancel()
            standbyTask?.cancel()
        }
        if ready, qualityStill != nil {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(BiliMotion.duration(BiliMotion.posterFade) + 0.06))
                guard let self, self.surfaceVersion == version, self.isVideoFrameReady else { return }
                self.qualityStill = nil
            }
        }
    }

    private func startIfPossible() {
        guard presentationReady, wantsPlayback, Self.active === self,
              !seekingToResume, player.currentItem != nil, streamError == nil else { return }
        player.defaultRate = playbackRate
        player.playImmediately(atRate: playbackRate)
    }

    private func reserve(appStore: AppStore, cid: Int64?, preservingContent: Bool = false) -> Int {
        if let active = Self.active, active !== self { active.stopCurrentItem() }
        Self.active = self
        retry = nil
        let priorIntent = wantsPlayback
        detachItem()
        if !preservingContent {
            clearContent()
            clock.duration = 0
            clock.currentTime = 0
        }
        wantsPlayback = preservingContent ? priorIntent : true
        activeCID = cid
        store = appStore
        isBuffering = true
        streamError = nil
        return loadGeneration
    }

    func playVideo(bvid: String, aid: Int64, cid: Int64, quality: Int, preferDASH: Bool,
                   appStore: AppStore, resumeTime: Double? = nil, autoplay: Bool = true) {
        if resumeTime != nil && activeCID == cid && player.currentItem != nil {
            changeQuality(bvid: bvid, aid: aid, cid: cid, quality: quality, dash: preferDASH, appStore: appStore)
            return
        }
        let changingQuality = resumeTime != nil && activeCID == cid
        let token = reserve(appStore: appStore, cid: cid, preservingContent: changingQuality)
        if !changingQuality { wantsPlayback = autoplay }
        retry = { [weak self, weak appStore] in
            guard let self, let appStore else { return }
            self.playVideo(bvid: bvid, aid: aid, cid: cid, quality: quality,
                           preferDASH: preferDASH, appStore: appStore)
        }
        currentQuality = quality
        if !changingQuality {
            previewSource = SeekPreviewSource(client: appStore.apiClient, bvid: bvid, cid: cid)
            loadExtras(bvid: bvid, cid: cid, appStore: appStore)
            loadDanmaku(segment: 1)
        }
        loadStream(bvid: bvid, aid: aid, cid: cid, quality: quality, dash: preferDASH,
                   appStore: appStore, resumeTime: resumeTime, token: token)
    }

    private func loadStream(bvid: String, aid: Int64, cid: Int64, quality: Int, dash: Bool,
                            appStore: AppStore, resumeTime: Double?, token: Int) {
        guard token == loadGeneration else { return }
        if dash {
            fallback = { [weak self, weak appStore] in
                guard let self, let appStore, token == self.loadGeneration else { return }
                let position = max(resumeTime ?? 0, self.clock.currentTime)
                self.detachItem()
                self.isBuffering = true
                self.loadStream(bvid: bvid, aid: aid, cid: cid, quality: quality, dash: false,
                                appStore: appStore, resumeTime: position, token: self.loadGeneration)
            }
        }
        if dash, resumeTime == nil {
            // Include the playlist and segment-index round trips in the
            // startup budget. A slow index can precede AVPlayerItem by seconds.
            prepareSlowStartBackup(bvid: bvid, aid: aid, cid: cid, quality: quality, token: token, appStore: appStore)
        }
        streamTask = Task { [weak self] in
            do {
                let result = try await appStore.videoService.fetchPlayURL(
                    bvid: bvid, cid: cid, quality: quality, preferDASH: dash)
                let headers = await appStore.apiClient.mediaHTTPHeaders(referer: "https://www.bilibili.com/video/\(bvid)/")
                guard let self, self.isCurrent(token) else { return }
                let built: (item: AVPlayerItem, loader: BiliDASHResourceLoader?, resolvedQuality: Int)
                if !dash, let segments = result.durl, segments.count == 1, let segment = segments.first,
                   let asset = await self.assetFactory.prepareProgressiveAsset(from: segment, headers: headers) {
                    built = (AVPlayerItem(asset: asset), nil, result.quality)
                } else {
                    built = try await self.assetFactory.makePlayerItem(
                        from: result, preferredQuality: quality, preferDASH: dash, headers: headers)
                }
                guard self.isCurrent(token), !Task.isCancelled else { return }
                self.dashLoader = built.loader
                self.availableQualities = result.playableFormats
                self.currentQuality = built.resolvedQuality
                self.usingDASH = built.loader != nil
                if !self.usingDASH {
                    let selected = (built.item.asset as? AVURLAsset)?.url
                    let remaining = Array((result.durl?.first?.sources ?? []).filter { $0 != selected }.prefix(2))
                    self.installBackup(remaining, headers: headers, token: token, aid: aid, cid: cid)
                }
                if let ms = result.timelength, ms > 0 { self.clock.duration = Double(ms) / 1_000 }
                self.install(built.item, token: token, resumeTime: resumeTime)
                self.startHeartbeat(aid: aid, cid: cid, appStore: appStore)

            } catch {
                self?.fail(error.localizedDescription, token: token)
            }
        }
    }

    private func stillStarting(_ token: Int) -> Bool {
        guard isCurrent(token), presentationReady, wantsPlayback, streamError == nil,
              !qualityChanging, !seekingToResume, !isVideoFrameReady else { return false }
        guard let item = player.currentItem else { return isBuffering }
        guard usingDASH, item.status != .failed else { return false }
        let seconds = player.currentTime().seconds
        return !seconds.isFinite || seconds < 0.05
    }

    /// Stall recovery overlaps a slow DASH connection with a metadata-only
    /// MP4 lookup. Healthy streams never reach this request. The existing
    /// timeout is still the last resort if all metadata requests fail.
    private func prepareSlowStartBackup(bvid: String, aid: Int64, cid: Int64, quality: Int,
                                        token: Int, appStore: AppStore) {
        let start = ContinuousClock.now
        standbyTask = Task { [weak self, weak appStore] in
            do {
                try await Task.sleep(for: .milliseconds(1250))
                guard let self, let appStore, self.stillStarting(token) else { return }
                let alternate = try await appStore.videoService.fetchPlayURL(
                    bvid: bvid, cid: cid, quality: quality, preferDASH: false)
                let headers = await appStore.apiClient.mediaHTTPHeaders(referer: "https://www.bilibili.com/video/\(bvid)/")
                guard !Task.isCancelled, self.stillStarting(token),
                      let segments = alternate.durl, segments.count == 1, let segment = segments.first,
                      let asset = await self.assetFactory.prepareProgressiveAsset(from: segment, headers: headers)
                else { return }
                let delay: Duration = alternate.quality < self.currentQuality ? .milliseconds(3600) : .milliseconds(2100)
                try await Task.sleep(until: start.advanced(by: delay), clock: .continuous)
                guard !Task.isCancelled, self.stillStarting(token) else { return }
                let remaining = Array(segment.sources.filter { $0 != asset.url }.prefix(2))
                self.standbyTask = nil
                self.detachItem()
                let next = self.loadGeneration
                self.currentQuality = alternate.quality
                if let ms = alternate.timelength, ms > 0 { self.clock.duration = Double(ms) / 1_000 }
                self.availableQualities = alternate.playableFormats
                self.isBuffering = true
                self.installBackup(remaining, headers: headers, token: next, aid: aid, cid: cid)
                self.install(AVPlayerItem(asset: asset), token: next)
                self.startHeartbeat(aid: aid, cid: cid, appStore: appStore)
            } catch {
                // A failed speculative lookup must not interrupt the original stream.
            }
        }
    }

    // Candidate items remain unattached. Only the winning, verified
    // rendition is installed into the single player, on the main actor.
    @MainActor private struct Rendition {
        let item: AVPlayerItem
        let loader: BiliDASHResourceLoader?
        let formats: [PlayURLResult.SupportFormat]
    }

    private func prepareRendition(bvid: String, cid: Int64, quality: Int, dash: Bool,
                                  episode: BangumiEpisode?, appStore: AppStore) async throws -> Rendition {
        let result: PlayURLResult
        let referer: String
        if let episode {
            result = try await appStore.pgcService.fetchPGCPlayURL(
                epID: episode.epID, cid: cid, quality: quality, preferDASH: dash)
            referer = "https://www.bilibili.com/bangumi/play/ep\(episode.epID)"
        } else {
            result = try await appStore.videoService.fetchPlayURL(
                bvid: bvid, cid: cid, quality: quality, preferDASH: dash)
            referer = "https://www.bilibili.com/video/\(bvid)/"
        }
        let headers = await appStore.apiClient.mediaHTTPHeaders(referer: referer)
        try Task.checkCancellation()
        let unavailable = BiliError.unsupportedStream("当前视频或账号不支持所选画质，已保留原画质")
        if !dash, let segments = result.durl, let segment = segments.first {
            guard segments.count == 1, result.quality == quality,
                  let asset = await assetFactory.prepareProgressiveAsset(from: segment, headers: headers)
            else { throw unavailable }
            return Rendition(item: AVPlayerItem(asset: asset), loader: nil, formats: result.playableFormats)
        }
        let prepared = try await assetFactory.makePlayerItem(
            from: result, preferredQuality: quality, preferDASH: dash, headers: headers)
        guard prepared.resolvedQuality == quality else { throw unavailable }
        let asset = prepared.item.asset
        let playable = try await withTaskCancellationHandler {
            try await asset.load(.isPlayable)
        } onCancel: { asset.cancelLoading() }
        guard playable else { throw unavailable }
        return Rendition(item: prepared.item, loader: prepared.loader, formats: result.playableFormats)
    }

    private func verifiedRendition(bvid: String, cid: Int64, quality: Int, dash: Bool,
                                   episode: BangumiEpisode?, appStore: AppStore) async throws -> Rendition {
        // Give the preferred protocol a head start. A failed or slow CDN
        // may be replaced only by the exact requested quality.
        try await withThrowingTaskGroup(of: Rendition.self) { group in
            for preferred in [true, false] {
                group.addTask { [self] in
                    if !preferred { try await Task.sleep(for: .milliseconds(820)) }
                    try Task.checkCancellation()
                    return try await prepareRendition(bvid: bvid, cid: cid, quality: quality,
                        dash: preferred ? dash : !dash, episode: episode, appStore: appStore)
                }
            }
            defer { group.cancelAll() }
            var lastError: Error = BiliError.unsupportedStream("暂时无法切换画质")
            while let result = await group.nextResult() {
                try Task.checkCancellation()
                switch result {
                case .success(let candidate): return candidate
                case .failure(let error): lastError = error
                }
            }
            throw lastError
        }
    }

    /// Prepare first, then atomically exchange the item at the current media
    /// time. A denied variant or a stale request leaves the old item untouched.
    func changeQuality(bvid: String, aid: Int64, cid: Int64, quality: Int, dash: Bool,
                       appStore: AppStore, episode: BangumiEpisode? = nil) {
        guard activeCID == cid, Self.active === self, player.currentItem != nil else { return }
        standbyTask?.cancel()
        qualityTask?.cancel()
        qualityChanging = true
        let token = loadGeneration
        qualityTask = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled && self.isCurrent(token) { self.qualityChanging = false } }
            do {
                let prepared = try await self.verifiedRendition(
                    bvid: bvid, cid: cid, quality: quality, dash: dash, episode: episode, appStore: appStore)
                guard !Task.isCancelled, self.isCurrent(token) else { return }
                var still = self.currentFrame() ?? self.qualityStill
                if still == nil, let previews = self.previewSource {
                    // Never wait on another CDN request to switch streams.
                    still = await previews.cachedImage(at: Int(self.clock.currentTime))
                    guard !Task.isCancelled, self.isCurrent(token) else { return }
                }
                let now = self.player.currentTime().seconds
                let position = self.seekingToResume || !now.isFinite ? self.clock.currentTime : now
                self.qualityTask = nil
                self.detachItem()
                self.qualityStill = still
                self.dashLoader = prepared.loader
                self.usingDASH = prepared.loader != nil
                self.currentQuality = quality
                self.availableQualities = prepared.formats
                self.isBuffering = true
                let next = self.loadGeneration
                self.install(prepared.item, token: next, resumeTime: position)
                if episode == nil { self.startHeartbeat(aid: aid, cid: cid, appStore: appStore) }
            } catch {
                guard !Task.isCancelled, self.isCurrent(token) else { return }
                appStore.showToast(error.localizedDescription)
            }
        }
    }

    private func installBackup(_ urls: [URL], headers: [String: String], token: Int, aid: Int64, cid: Int64) {
        guard let next = urls.first else { fallback = nil; return }
        fallback = { [weak self] in
            guard let self, token == self.loadGeneration, let store = self.store else { return }
            let position = self.clock.currentTime
            self.detachItem()
            self.isBuffering = true
            let newToken = self.loadGeneration
            self.installBackup(Array(urls.dropFirst()), headers: headers, token: newToken, aid: aid, cid: cid)
            let item = AVPlayerItem(asset: self.assetFactory.makeAsset(url: next, headers: headers))
            self.install(item, token: newToken, resumeTime: position)
            self.startHeartbeat(aid: aid, cid: cid, appStore: store)
        }
    }

    var canRetry: Bool { retry != nil }
    func retryPlayback() { retry?() }

    func playEpisode(_ ep: BangumiEpisode, appStore: AppStore) {
        let token = reserve(appStore: appStore, cid: ep.cid)
        previewSource = SeekPreviewSource(client: appStore.apiClient, bvid: ep.bvid, cid: ep.cid)
        retry = { [weak self, weak appStore] in
            guard let appStore else { return }
            self?.playEpisode(ep, appStore: appStore)
        }
        loadDanmaku(segment: 1)
        loadEpisode(ep, appStore: appStore, dash: appStore.preferDASHPlayback, token: token)
    }

    private func loadEpisode(_ ep: BangumiEpisode, appStore: AppStore, dash: Bool, token: Int) {
        if dash {
            fallback = { [weak self, weak appStore] in
                guard let self, let appStore, self.isCurrent(token) else { return }
                self.detachItem()
                self.isBuffering = true
                self.loadEpisode(ep, appStore: appStore, dash: false, token: self.loadGeneration)
            }
        }
        streamTask = Task { [weak self] in
            do {
                let result = try await appStore.pgcService.fetchPGCPlayURL(epID: ep.epID, cid: ep.cid, quality: appStore.defaultQuality.rawValue, preferDASH: dash)
                let headers = await appStore.apiClient.mediaHTTPHeaders(
                    referer: "https://www.bilibili.com/bangumi/play/ep\(ep.epID)")
                guard let self, self.isCurrent(token) else { return }
                let built = try await self.assetFactory.makePlayerItem(from: result, preferredQuality: appStore.defaultQuality.rawValue,
                                                                preferDASH: result.durl?.isEmpty != false, headers: headers)
                guard self.isCurrent(token) else { return }
                self.dashLoader = built.loader
                self.availableQualities = result.playableFormats
                self.currentQuality = built.resolvedQuality
                self.usingDASH = built.loader != nil
                self.install(built.item, token: token)
            } catch {
                self?.fail(error.localizedDescription, token: token)
            }
        }
    }

    func playLive(url: URL, roomID: Int64, appStore: AppStore) {
        let token = reserve(appStore: appStore, cid: nil)
        streamTask = Task { [weak self] in
            let headers = await appStore.apiClient.mediaHTTPHeaders(referer: "https://live.bilibili.com/\(roomID)")
            guard let self, self.isCurrent(token) else { return }
            let asset = self.assetFactory.makeAsset(url: url, headers: headers)
            self.install(AVPlayerItem(asset: asset), token: token)
        }
    }

    private func isCurrent(_ token: Int) -> Bool {
        token == loadGeneration && Self.active === self
    }

    private func fail(_ message: String, token: Int) {
        guard isCurrent(token) else { return }
        if let fallback { fallback(); return }
        detachItem()
        wantsPlayback = false
        streamError = message
    }

    private func install(_ item: AVPlayerItem, token: Int, resumeTime: Double? = nil) {
        guard isCurrent(token) else { return }
        item.preferredForwardBufferDuration = 3
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        item.add(output)
        frameOutput = output
        player.replaceCurrentItem(with: item)
        renewPicture()
        if ownsWindowShortcuts { watchPicture(token) }
        // Some CDN connections neither send bytes nor report an error. A slow
        // initial connection may be replaced, never raced by another player.
        startupTask = Task { [weak self, weak item] in
            let budget = self?.fallback == nil ? 14 : 5
            do { try await Task.sleep(for: .seconds(budget)) } catch { return }
            guard let self, let item, self.isCurrent(token), self.player.currentItem === item,
                  self.presentationReady, self.wantsPlayback, !self.isVideoFrameReady else { return }
            let seconds = self.player.currentTime().seconds
            guard item.status == .unknown || !seconds.isFinite || seconds <= (resumeTime ?? 0) + 0.05 else { return }
            self.fail("视频连接超时，请重试", token: token)
        }
        sizeObserver = item.observe(\.presentationSize, options: [.new, .initial]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.isCurrent(token), let size = self.player.currentItem?.presentationSize, size.width > 0 else { return }
                self.videoSize = size
            }
        }
        itemStatus = item.observe(\.status, options: [.new, .initial]) { [weak self] _, _ in
            Task { @MainActor in self?.syncStatus(token: token) }
        }
        transportStatus = player.observe(\.timeControlStatus, options: [.new, .initial]) { [weak self] _, _ in
            Task { @MainActor in self?.syncStatus(token: token) }
        }
        ended = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                        object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isCurrent(token) else { return }
                self.wantsPlayback = false
                self.isPlaying = false
                self.isBuffering = false
            }
        }
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isCurrent(token), !self.seekingToResume else { return }
                // A queued periodic callback may describe the old timeline.
                let time = self.player.currentTime()
                guard time.seconds.isFinite, time.seconds >= 0 else { return }
                if time.seconds > (resumeTime ?? 0) + 0.05 && self.startupTask != nil {
                    self.startupTask?.cancel()
                    self.startupTask = nil
                    self.standbyTask?.cancel()
                    self.standbyTask = nil
                }
                self.clock.currentTime = time.seconds
                self.loadDanmaku(segment: Int(time.seconds / 360) + 1)
                if self.clock.duration == 0 { self.updateDuration() }
            }
        }
        if let resumeTime = pendingSeek ?? resumeTime, resumeTime > 0 || pendingSeek != nil {
            clock.seekTarget = resumeTime
            clock.currentTime = resumeTime
            pendingSeek = resumeTime
            seekingToResume = true
            if item.status == .readyToPlay { seek(to: resumeTime) }
        } else {
            startIfPossible()
        }
    }

    private func syncStatus(token: Int) {
        guard isCurrent(token), let item = player.currentItem else { return }
        if item.status == .failed {
            fail(item.error?.localizedDescription ?? "视频播放失败", token: token)
            return
        }
        let status = player.timeControlStatus
        // Resolve unsolicited transport changes (for example a system pause)
        // without treating the temporary pause during a seek as user input.
        if status == .paused, isPlaying, presentationReady, !seekingToResume, player.rate == 0 {
            wantsPlayback = false
        } else if status == .playing, presentationReady, !seekingToResume {
            wantsPlayback = true
        }
        // AVFoundation may report .playing for an unknown item stuck
        // at zero. Only an actual frame or advancing media clock proves it
        // started, so keep the timeout armed until one of those is observed.
        isPlaying = status == .playing && item.status == .readyToPlay && player.rate > 0
        isBuffering = item.status == .unknown || status == .waitingToPlayAtSpecifiedRate
        if item.status == .readyToPlay {
            updateDuration()
            if let pendingSeek { seek(to: pendingSeek) }
        }
    }

    private func updateDuration() {
        if let duration = player.currentItem?.duration.seconds, duration.isFinite, duration > 0,
           clock.duration != duration { clock.duration = duration }
    }

    private func loadExtras(bvid: String, cid: Int64, appStore: AppStore) {
        let token = contentGeneration
        extrasTask = Task { [weak self] in
            guard let info = try? await appStore.videoService.fetchPlayerV2Info(bvid: bvid, cid: cid),
                  let self, self.contentGeneration == token, !Task.isCancelled else { return }
            self.viewPoints = info.view_points ?? []
            await self.configureSubtitles(info.subtitle?.subtitles ?? [],
                autoplay: InterfacePreferences.shared.subtitlesOn, appStore: appStore)
        }
    }

    func configureSubtitles(_ tracks: [PlayerV2Info.SubtitleContainer.Track], autoplay: Bool, appStore: AppStore) async {
        availableSubtitleTracks = tracks.filter { $0.resolvedURL != nil }
        await selectSubtitleTrack(autoplay ? availableSubtitleTracks.first : nil, appStore: appStore)
    }

    public func selectSubtitleTrack(_ track: PlayerV2Info.SubtitleContainer.Track?, appStore: AppStore) async {
        let token = contentGeneration
        subtitleRevision &+= 1
        let ticket = subtitleRevision
        activeSubtitleTrackID = nil
        subtitles = []
        guard let track, let url = track.resolvedURL else { return }
        activeSubtitleTrackID = track.id
        let cues = (try? await appStore.videoService.fetchSubtitles(url: url)) ?? []
        guard token == contentGeneration, ticket == subtitleRevision, activeSubtitleTrackID == track.id else { return }
        guard !Task.isCancelled, !cues.isEmpty else {
            activeSubtitleTrackID = nil
            if !Task.isCancelled { appStore.showToast("这条字幕暂时不可用") }
            return
        }
        subtitles = cues
    }

    private func loadDanmaku(segment: Int) {
        guard segment != requestedSegment, let cid = activeCID, let store else { return }
        requestedSegment = segment
        danmakuTask?.cancel()
        let generation = contentGeneration
        danmakuTask = Task { [weak self] in
            guard let page = try? await store.danmakuService.fetchDanmaku(cid: cid, segmentIndex: segment),
                  !Task.isCancelled, let self, self.contentGeneration == generation else { return }
            let start = Double(segment - 1) * 360
            let keep = self.danmakus.filter {
                $0.isSelfSent || ($0.timeSeconds >= start - 16 && $0.timeSeconds < start)
            }
            self.danmakus = (keep + page.filter { $0.timeSeconds >= start && $0.timeSeconds < start + 360 })
                .sorted { $0.timeSeconds < $1.timeSeconds }
        }
    }

    func appendSentDanmaku(_ item: DanmakuItem, cid: Int64) {
        guard activeCID == cid else { return }
        danmakus.append(item)
        danmakus.sort { $0.timeSeconds < $1.timeSeconds }
    }

    public func togglePlayPause() {
        guard Self.active === self, streamError == nil else { return }
        if wantsPlayback {
            wantsPlayback = false
            standbyTask?.cancel()
            player.pause()
            isPlaying = false
            isBuffering = false
        } else {
            if clock.duration > 0 && clock.currentTime >= clock.duration - 0.15 { seek(to: 0) }
            wantsPlayback = true
            startIfPossible()
        }
    }

    public func seek(to seconds: Double) {
        guard seconds.isFinite, clock.duration > 0 else { return }
        movePlayhead(to: min(clock.duration, max(0, seconds)), retry: true)
    }

    private func movePlayhead(to target: Double, retry: Bool) {
        seekID &+= 1
        seekLanding?.cancel()
        let id = seekID, token = loadGeneration
        clock.seekTarget = target
        clock.currentTime = target
        seekingToResume = true
        guard let item = player.currentItem, item.status == .readyToPlay else {
            pendingSeek = target
            return
        }
        pendingSeek = nil
        let tolerance = wantsPlayback ? CMTime(value: 1, timescale: 12) : .zero
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: tolerance) { [weak self, weak item] finished in
            Task { @MainActor in
                guard let self, let item, self.isCurrent(token), self.seekID == id,
                      self.player.currentItem === item else { return }
                self.seekLanding = Task { @MainActor [weak self, weak item] in
                    // An AVPlayer seek completion can precede the CA commit.
                    // Keep the fixed thumb through at least two display ticks.
                    for tick in 0..<90 {
                        do { try await Task.sleep(for: .milliseconds(17)) } catch { return }
                        guard let self, let item, self.isCurrent(token), self.seekID == id,
                              self.player.currentItem === item else { return }
                        let now = item.currentTime().seconds
                        let tolerance = self.wantsPlayback ? 0.22 + Double(tick) * 0.017 * Double(self.playbackRate) : 0.10
                        if finished, now.isFinite, now >= target - 0.10, now <= target + tolerance {
                            if tick < 1 { continue }
                            self.clock.currentTime = max(0, now)
                            self.seekingToResume = false
                            self.clock.seekTarget = nil
                            if self.deferredSurfaceReady {
                                self.setSurfaceReady(self.picture.isReadyForDisplay, version: self.surfaceVersion, fullscreen: self.isFullscreen)
                            }
                            if self.wantsPlayback { self.startIfPossible() }
                            return
                        }
                        if finished && tick < 89 { continue }
                        if retry && item.status != .failed {
                            self.movePlayhead(to: target, retry: false)
                        } else {
                            self.seekingToResume = false
                            self.clock.seekTarget = nil
                            if now.isFinite { self.clock.currentTime = max(0, now) }
                            self.store?.showToast("未能跳到该位置，请重试")
                            if self.wantsPlayback { self.startIfPossible() }
                        }
                        return
                    }
                }
            }
        }
    }

    public func skip(by delta: Double) { seek(to: clock.currentTime + delta) }

    public func setRate(_ rate: Float) {
        playbackRate = rate
        player.defaultRate = rate
        if isPlaying { player.rate = rate }
    }

    public func setVolume(_ value: Float) {
        volume = min(1, max(0, value))
        player.volume = volume
        if volume > 0 && isMuted { toggleMute() }
    }

    public func toggleMute() {
        isMuted.toggle()
        player.isMuted = isMuted
    }

    private func detachItem() {
        loadGeneration &+= 1
        seekID &+= 1
        seekLanding?.cancel()
        seekLanding = nil
        clock.seekTarget = nil
        scrubbing = false
        qualityTask?.cancel()
        qualityTask = nil
        qualityChanging = false
        pendingSeek = nil
        sizeObserver = nil
        videoSize = .zero
        startupTask?.cancel()
        startupTask = nil
        standbyTask?.cancel()
        standbyTask = nil
        streamTask?.cancel()
        streamTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        fallback = nil
        itemStatus = nil
        transportStatus = nil
        if let ended { NotificationCenter.default.removeObserver(ended) }
        ended = nil
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player.pause()
        player.currentItem?.cancelPendingSeeks()
        pictureCheck?.cancel()
        pictureCheck = nil
        picture.player = nil
        picture.removeFromSuperlayer()
        player.replaceCurrentItem(with: nil)
        dashLoader = nil
        frameOutput = nil
        transitionStill = nil
        qualityStill = nil
        seekingToResume = false
        deferredSurfaceReady = false
        isPlaying = false
        isBuffering = false
        isVideoFrameReady = false
        usingDASH = false
    }

    private func clearContent() {
        contentGeneration &+= 1
        extrasTask?.cancel()
        extrasTask = nil
        danmakuTask?.cancel()
        danmakuTask = nil
        requestedSegment = 0
        activeCID = nil
        previewSource = nil
        activeSubtitleTrackID = nil
        availableSubtitleTracks = []
        subtitles = []
        danmakus = []
        availableQualities = []
        viewPoints = []
    }

    public func stopCurrentItem() {
        detachItem()
        retry = nil
        clearContent()
        wantsPlayback = false
        streamError = nil
        clock.currentTime = 0
        clock.duration = 0
        if Self.active === self { Self.active = nil }
    }

    public func teardown() {
        if isFullscreen { BiliFullscreenPlayerManager.shared.exitFullscreen() }
        stopCurrentItem()
    }

    private func startHeartbeat(aid: Int64, cid: Int64, appStore: AppStore) {
        heartbeatTask = Task { [weak self, weak appStore] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                guard let self, let appStore, self.isPlaying, appStore.isLoggedIn else { continue }
                await appStore.videoService.reportHeartbeat(aid: aid, cid: cid, playedSeconds: Int(self.clock.currentTime))
            }
        }
    }
}
