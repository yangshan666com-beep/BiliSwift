import AppKit
import AVFoundation
import BiliCore
import SwiftUI

/// One AVPlayerLayer follows one AVPlayer between the two native hosts.
/// Transferring the live layer preserves the decoded frame, even when paused.
private struct NativeAVPlayerSurface: NSViewRepresentable {
    let controller: BiliPlayerController
    let version: Int
    let fullscreen: Bool
    let returnCover: CGImage?

    final class Surface: NSView {
        weak var picture: AVPlayerLayer?
        weak var owner: BiliPlayerController?
        var generation = -1
        var fullscreen = false
        var observation: NSKeyValueObservation?
        func bind() {
            guard let owner, owner.isFullscreen == fullscreen, owner.currentSurface === self,
                  generation == owner.surfaceVersion, let layer, owner.picture.player === owner.player else { return }
            let next = owner.picture
            if next.superlayer !== layer {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.insertSublayer(next, at: 0)
                next.frame = bounds
                CATransaction.commit()
            }
            if picture !== next || observation == nil {
                picture = next
                observation = next.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
                    Task { @MainActor in self?.report() }
                }
            }
        }
        private func report() {
            guard let owner, owner.currentSurface === self, let picture,
                  owner.picture === picture, picture.superlayer === layer, window != nil else { return }
            owner.setSurfaceReady(picture.isReadyForDisplay, version: generation, fullscreen: fullscreen)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                bind()
                Task { @MainActor [weak self] in self?.report() }
            }
        }
        var poster: CALayer?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            bind()
            guard let picture, picture.superlayer === layer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.frame = bounds
            poster?.frame = bounds
            CATransaction.commit()
            if picture.isReadyForDisplay, owner?.isVideoFrameReady == false {
                Task { @MainActor [weak self] in self?.report() }
            }
        }

        // SwiftUI resets implicit animations when its hosting view changes
        // windows. Blend in the original cover directly above the paused
        // player layer so both travel under the same transform and clip.
        func returnToCard(_ image: CGImage?, in host: CALayer) {
            guard let image else {
                poster?.removeFromSuperlayer()
                poster = nil
                return
            }
            guard poster == nil else { return }
            let overlay = CALayer()
            overlay.frame = bounds
            overlay.contents = image
            overlay.contentsGravity = .resizeAspectFill
            overlay.masksToBounds = true
            host.addSublayer(overlay)
            poster = overlay
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = BiliMotion.duration(0.16)
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            overlay.add(fade, forKey: "returnToCard")
        }
    }

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.wantsLayer = true
        view.owner = controller
        view.fullscreen = fullscreen
        if fullscreen { controller.cinemaSurface = view } else { controller.inlineSurface = view }
        return view
    }

    func updateNSView(_ view: Surface, context: Context) {
        view.generation = version
        guard controller.isFullscreen == fullscreen, controller.currentSurface === view,
              let host = view.layer else { return }
        view.bind()
        if (view.poster == nil) != (returnCover == nil) {
            view.returnToCard(returnCover, in: host)
        }
    }

    static func dismantleNSView(_ view: Surface, coordinator: ()) {
        view.observation = nil
        if let owner = view.owner {
            if owner.inlineSurface === view { owner.inlineSurface = nil }
            if owner.cinemaSurface === view { owner.cinemaSurface = nil }
        }
        view.owner = nil
        if view.picture?.superlayer === view.layer { view.picture?.removeFromSuperlayer() }
    }
}

/// AppKit supplies the click count on mouse-up. A single click should not
/// wait through the system's double-click interval.
private struct PlaybackClickArea: NSViewRepresentable {
    let controller: BiliPlayerController
    let toggleFullscreen: () -> Void
    let canMoveWindow: Bool
    final class HitView: NSView {
        var handler: ((Int) -> Void)?
        var canMove = false
        private var down: CGPoint?
        private var moved = false
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) {
            moved = false
            down = event.locationInWindow
        }
        override func mouseDragged(with event: NSEvent) {
            guard canMove, let window, let down, !window.styleMask.contains(.fullScreen) else { return }
            let point = event.locationInWindow
            let dx = point.x - down.x, dy = point.y - down.y
            guard moved || hypot(dx, dy) > 4 else { return }
            moved = true
            // The pointer is reported relative to the now-moving window.
            // Moving its origin alone leaves the video layout and clock alone.
            let frame = window.frame.offsetBy(dx: dx, dy: dy)
            let screenPoint = window.convertPoint(toScreen: point)
            let screen = NSScreen.screens.first { $0.frame.contains(screenPoint) } ?? window.screen
            window.setFrameOrigin(window.constrainFrameRect(frame, to: screen).origin)
        }
        override func mouseUp(with event: NSEvent) {
            defer { down = nil; moved = false }
            guard !moved, down != nil else { return }
            if bounds.contains(convert(event.locationInWindow, from: nil)) { handler?(event.clickCount) }
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    func makeNSView(context: Context) -> HitView { HitView() }
    func updateNSView(_ view: HitView, context: Context) {
        view.canMove = canMoveWindow
        view.handler = { count in
            controller.togglePlayPause()
            if count == 2 { toggleFullscreen() }
        }
    }
}

/// Native Apple tactile spring press style for player buttons (no nested glass-in-glass artifacts).
private struct BiliTactilePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1.0)
            .opacity(configuration.isPressed ? 0.82 : 1.0)
            .animation(BiliMotion.curve(.spring(response: 0.22, dampingFraction: 0.68)), value: configuration.isPressed)
    }
}

/// Subtle hover pill background for controls sitting inside a Liquid Glass container (follows macOS 26 HIG: never nest glass inside glass).
private struct GlassControlHoverBackground: ViewModifier {
    let cornerRadius: CGFloat
    let isDarkBackdrop: Bool
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(isHovered ? (isDarkBackdrop ? Color.white.opacity(0.14) : Color.primary.opacity(0.08)) : Color.clear)
            )
            .onHover { isHovered = $0 }
            .animation(BiliMotion.curve(.easeOut(duration: 0.14)), value: isHovered)
    }
}

struct BiliVideoPlayerView: View {
    @Environment(AppStore.self) private var appStore
    @Bindable var controller: BiliPlayerController
    let isLive: Bool
    let coverURL: URL?
    let heroSession: HeroPlaybackSession?
    let onSelectQuality: ((Int, Bool) -> Void)?
    let onSendDanmaku: ((String, UInt32, DanmakuMode) -> Void)?

    @State private var showDanmakuSettings = false
    @State private var danmakuInput = ""
    @State private var danmakuColor: UInt32 = 0xFFFFFF
    @State private var danmakuMode: DanmakuMode = .scrolling

    init(controller: BiliPlayerController, isLive: Bool = false, coverURL: URL? = nil,
         heroSession: HeroPlaybackSession? = nil, onSelectQuality: ((Int, Bool) -> Void)? = nil,
         onSendDanmaku: ((String, UInt32, DanmakuMode) -> Void)? = nil) {
        self.controller = controller
        self.isLive = isLive
        self.coverURL = coverURL
        self.heroSession = heroSession
        self.onSelectQuality = onSelectQuality
        self.onSendDanmaku = onSendDanmaku
    }

    var body: some View {
        VStack(spacing: 9) {
            Color.black
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    // Retain the inline host so returning never builds a
                    // new video surface, even after a Space or display change.
                    BiliPlayerStageView(
                        controller: controller, isLive: isLive, coverURL: coverURL, heroSession: heroSession,
                        isFullscreenPresentation: false, onSelectQuality: onSelectQuality, onToggleFullscreen: enterFullscreen
                    )
                    .allowsHitTesting(!controller.isFullscreen)
                    .accessibilityHidden(controller.isFullscreen)
                    .overlay {
                        if controller.isFullscreen {
                            ZStack {
                                Color.black
                                if let still = controller.transitionStill {
                                    Image(decorative: still, scale: 1).resizable().scaledToFit()
                                } else {
                                    BiliAsyncImage(url: coverURL, contentMode: .fit)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { BiliFullscreenPlayerManager.shared.exitFullscreen() }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: .black.opacity(0.16), radius: 6, y: 3)


            BiliPlayerControlDock(
                controller: controller, isLive: isLive, isFullscreenPresentation: false,
                onSelectQuality: onSelectQuality, onToggleFullscreen: enterFullscreen
            )
            .disabled(controller.isFullscreen)

            if !isLive {
                danmakuToolbar
            }
        }
    }

    private func enterFullscreen() {
        guard heroSession == nil || appStore.hero.phase == .expanded else { return }
        BiliFullscreenPlayerManager.shared.enterFullscreen(
            controller: controller, coverURL: coverURL, isLive: isLive, appStore: appStore,
            onSelectQuality: onSelectQuality)
    }

    private var danmakuToolbar: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Text("\(controller.danmakus.count) 条弹幕")
                    .videoFont(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                Toggle(isOn: Bindable(appStore.danmakuSettings).isEnabled) {
                    Text("弹幕")
                        .videoFont(.caption.weight(.medium))
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(BiliTheme.pink)
                .fixedSize()

                Button {
                    showDanmakuSettings.toggle()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .videoFont(.subheadline)
                        .foregroundStyle(BiliTheme.pink)
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(BiliTactilePressStyle())
                .glassEffect(.regular.interactive(), in: Circle())
                .popover(isPresented: $showDanmakuSettings) {
                    danmakuSettingsPopover
                }

                HStack(spacing: 8) {
                    Menu {
                        Section("弹幕位置") {
                            Button("滚动弹幕") { danmakuMode = .scrolling }
                            Button("顶部弹幕") { danmakuMode = .top }
                            Button("底部弹幕") { danmakuMode = .bottom }
                        }
                        Section("弹幕颜色") {
                            Button("纯白") { danmakuColor = 0xFFFFFF }
                            Button("B站粉") { danmakuColor = 0xFB7299 }
                            Button("樱花粉") { danmakuColor = 0xFF8EB0 }
                            Button("柠檬黄") { danmakuColor = 0xFFE135 }
                            Button("翡翠绿") { danmakuColor = 0x4EE44E }
                            Button("烈焰红") { danmakuColor = 0xFE0302 }
                        }
                    } label: {
                        Circle()
                            .fill(
                                Color(
                                    red: Double((danmakuColor >> 16) & 0xFF) / 255,
                                    green: Double((danmakuColor >> 8) & 0xFF) / 255,
                                    blue: Double(danmakuColor & 0xFF) / 255
                                )
                            )
                            .frame(width: 14, height: 14)
                            .overlay(Circle().stroke(.secondary.opacity(0.5), lineWidth: 1))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    TextField("发个友善的弹幕见证当下", text: $danmakuInput)
                        .textFieldStyle(.plain)
                        .videoFont(.subheadline)
                        .onSubmit { submitDanmaku() }

                    Button("发送") {
                        submitDanmaku()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(BiliTheme.pink)
                    .controlSize(.small)
                    .disabled(danmakuInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.quaternary.opacity(0.55), in: Capsule())
                .disabled(onSendDanmaku == nil)
            }
        }
    }

    private var danmakuSettingsPopover: some View {
        @Bindable var settings = appStore.danmakuSettings
        return VStack(alignment: .leading, spacing: 12) {
            Text("弹幕显示设置")
                .videoFont(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text("不透明度 \(Int(settings.opacity * 100))%")
                    .videoFont(.caption)
                Slider(value: $settings.opacity, in: 0.2...1.0)
                    .tint(BiliTheme.pink)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("字体缩放 \(String(format: "%.1fx", settings.fontScale))")
                    .videoFont(.caption)
                Slider(value: $settings.fontScale, in: 0.7...1.5)
                    .tint(BiliTheme.pink)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("弹幕速度 \(String(format: "%.1fx", settings.speedMultiplier))")
                    .videoFont(.caption)
                Slider(value: $settings.speedMultiplier, in: 0.6...1.6)
                    .tint(BiliTheme.pink)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("显示区域 \(Int(settings.displayAreaFraction * 100))%")
                    .videoFont(.caption)
                Slider(value: $settings.displayAreaFraction, in: 0.25...1.0)
                    .tint(BiliTheme.pink)
            }

            Divider()
            Toggle("滚动弹幕", isOn: $settings.showScrolling)
            Toggle("顶部弹幕", isOn: $settings.showTop)
            Toggle("底部弹幕", isOn: $settings.showBottom)
        }
        .padding(16)
        .frame(width: 260)
    }

    private func submitDanmaku() {
        let trimmed = danmakuInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, onSendDanmaku != nil else { return }
        onSendDanmaku?(trimmed, danmakuColor, danmakuMode)
        danmakuInput = ""
    }
}

struct BiliPlayerStageView: View {
    @Environment(AppStore.self) private var appStore
    @Bindable var controller: BiliPlayerController
    let isLive: Bool
    let coverURL: URL?
    var heroSession: HeroPlaybackSession? = nil
    let isFullscreenPresentation: Bool
    let onSelectQuality: ((Int, Bool) -> Void)?
    let onToggleFullscreen: () -> Void

    @State private var showWait = false
    @State private var resuming = false

    private var presenting: Bool {
        heroSession == nil || appStore.hero.phase == .expanded
    }

    @ViewBuilder private var poster: some View {
        if presenting, let still = controller.qualityStill {
            Image(decorative: still, scale: 1).resizable().scaledToFit()
        } else if let session = heroSession, (!presenting || session.current.bvid == session.original.bvid),
           let image = session.originalCover {
            Image(decorative: image, scale: 1.0).resizable().scaledToFill()
        } else if let url = (!presenting ? heroSession?.original.coverURL : coverURL) {
            BiliAsyncImage(url: url, preset: .card, contentMode: .fill)
        }
    }

    var body: some View {
        let ready = controller.isVideoFrameReady
        let returning = heroSession != nil && appStore.hero.phase == .closing
        let returnCover = returning && ready ? heroSession?.originalCover : nil
        let showsSurface = (presenting && ready) || returnCover != nil
        let waiting = presenting && controller.isBuffering && controller.streamError == nil
        let paused = presenting && ready && !controller.showsPause && controller.streamError == nil
        VStack(spacing: 0) {
            ZStack {
                Color.black
                NativeAVPlayerSurface(controller: controller, version: controller.surfaceVersion,
                                      fullscreen: isFullscreenPresentation, returnCover: returnCover)
                    .allowsHitTesting(false)

                Color.clear.overlay { poster }
                    .clipped()
                    .opacity(showsSurface ? 0 : 1)
                    .animation(BiliMotion.curve(ready && presenting ? .easeInOut(duration: BiliMotion.posterFade) : nil), value: showsSurface)
                    .allowsHitTesting(false)

                if presenting && ready && controller.isFullscreen == isFullscreenPresentation {
                    DanmakuOverlayView(controller: controller, settings: appStore.danmakuSettings)
                    ClockDrivenSubtitleBanner(controller: controller, clock: controller.clock, bottomPadding: 18)
                }

                if (paused || (resuming && controller.showsPause && presenting && ready)) && controller.isFullscreen == isFullscreenPresentation {
                    let ui = InterfacePreferences.shared
                    Group {
                        if ui.playShape == .television {
                            GeometryReader { geo in
                                let content = controller.videoSize
                                let ratio = content.width > 0 && content.height > 0 ? content.width / content.height : 16/9
                                let h = min(geo.size.height, geo.size.width / ratio)
                                let w = min(geo.size.width, geo.size.height * ratio)
                                let scale = ui.previewIconScale
                                let size = min(isFullscreenPresentation ? 66 : 84, max(36, h * (isFullscreenPresentation ? 0.066 : 0.13)) * scale, w * 0.24)
                                MiniTelevision(pause: !paused, glass: ui.playTint)
                                    .frame(width: size, height: size * 105/110)
                                    .shadow(color: .black.opacity(0.12), radius: 1.4, y: 1)
                                    .position(x: (geo.size.width + w) / 2 - size * 0.93,
                                              y: (geo.size.height + h) / 2 - size * 0.79)
                            }
                        } else {
                            Image(systemName: paused ? "play.fill" : "pause.fill")
                                .font(.system(size: isFullscreenPresentation ? 18 : 22, weight: .semibold))
                                .foregroundStyle(.white).offset(x: 2)
                                .frame(width: isFullscreenPresentation ? 46 : 56, height: isFullscreenPresentation ? 46 : 56)
                                .glassEffect(.regular.tint(ui.playTint.glassTint(false)), in: Circle())
                        }
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity.animation(BiliMotion.curve(.smooth(duration: 0.14))))
                }

                if isLive {
                    VStack {
                        HStack {
                            Text("LIVE")
                                .videoFont(.caption2.bold())
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .glassEffect(.regular, in: Capsule())
                            Spacer()
                        }
                        Spacer()
                    }
                    .padding(14)
                    .allowsHitTesting(false)
                }

                PlaybackClickArea(controller: controller, toggleFullscreen: onToggleFullscreen,
                                  canMoveWindow: heroSession != nil && !isFullscreenPresentation)
                    .accessibilityHidden(true)
                if waiting && showWait {
                    ProgressView().tint(BiliTheme.pink)
                        .controlSize(.regular)
                        .padding(12)
                        .glassEffect(.regular, in: Circle())
                        .allowsHitTesting(false)
                        .transition(.opacity.animation(BiliMotion.curve(.smooth(duration: 0.14))))
                } else if presenting, let err = controller.streamError {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .videoFont(.title2).foregroundStyle(BiliTheme.pink)
                        Text(err).videoFont(.caption).multilineTextAlignment(.center)
                        if controller.canRetry {
                            Button("重试") { controller.retryPlayback() }
                                .buttonStyle(.plain).foregroundStyle(BiliTheme.pink)
                        }
                    }
                    .padding(16)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14))
                    .padding()
                }

            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if !isLive, InterfacePreferences.shared.timelineMode == .picture, presenting,
                   controller.isFullscreen == isFullscreenPresentation {
                    PictureTimeline(controller: controller, fullscreen: isFullscreenPresentation)
                }
            }
            .task(id: resuming) {
                guard resuming else { return }
                do { try await Task.sleep(for: .milliseconds(430)) } catch { return }
                resuming = false
            }
            .task(id: waiting) {
                // A brief wait for the first decoded frame must not flash a
                // glass spinner between the cover and the video.
                showWait = false
                guard waiting else { return }
                do { try await Task.sleep(for: .milliseconds(210)) } catch { return }
                if !Task.isCancelled { showWait = true }
            }

            if isFullscreenPresentation && controller.fullscreenDockVisible {
                BiliPlayerControlDock(
                    controller: controller, isLive: isLive, isFullscreenPresentation: true,
                    onSelectQuality: onSelectQuality, onToggleFullscreen: onToggleFullscreen)
                    .frame(maxWidth: 1050)
                    .padding(.horizontal, 28)
                    .frame(height: controller.fullscreenDockHeight)
                    .opacity(controller.fullScreenSettled ? 1 : 0)
                    .allowsHitTesting(controller.fullScreenSettled)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(.black)
        .onChange(of: controller.wantsPlayback) { wasPlaying, playing in
            resuming = !wasPlaying && playing && ready && presenting && controller.isFullscreen == isFullscreenPresentation
            if isFullscreenPresentation {
                BiliFullscreenPlayerManager.shared.revealDock(for: controller)
            }
        }
    }
}

/// The bar and the fullscreen button are sibling glass surfaces.
public struct BiliPlayerControlDock: View {
    @Environment(AppStore.self) private var appStore

    @Bindable public var controller: BiliPlayerController
    public let isLive: Bool
    public let isFullscreenPresentation: Bool
    public let onSelectQuality: ((Int, Bool) -> Void)?
    public let onToggleFullscreen: () -> Void

    private var iconTint: Color {
        isFullscreenPresentation ? .white : .primary
    }

    public var body: some View {
        GlassEffectContainer(spacing: 5) {
            HStack(alignment: .center, spacing: 12) {
                VStack(spacing: isLive ? 0 : 4) {
                    if !isLive && InterfacePreferences.shared.timelineMode == .controls {
                        HStack(spacing: 10) {
                            ClockDrivenTimeText(
                                clock: controller.clock,
                                showDuration: false,
                                color: iconTint.opacity(0.82)
                            )
                            .frame(minWidth: 38, alignment: .leading)

                            ClockDrivenScrubberBar(
                                controller: controller,
                                clock: controller.clock,
                                isDarkBackdrop: isFullscreenPresentation,
                                onSeek: { sec in
                                    controller.seek(to: sec)
                                }
                            )
                            .frame(maxWidth: .infinity)

                            ClockDrivenTimeText(
                                clock: controller.clock,
                                showDuration: true,
                                color: iconTint.opacity(0.55)
                            )
                            .frame(minWidth: 38, alignment: .trailing)
                        }
                        .padding(.horizontal, 4)
                    }

                    // Row 2: Transport Controls (left) + Uniform Speed / Quality / Subtitles / Mute (right)
                    HStack(spacing: 6) {
                        Button {
                            controller.togglePlayPause()
                        } label: {
                            let ui = InterfacePreferences.shared
                            Group {
                                if ui.transportShape == .television {
                                    MiniTelevision(pause: controller.showsPause)
                                        .frame(width: 24, height: 23)
                                        .foregroundStyle(iconTint)
                                } else {
                                    Image(systemName: controller.showsPause ? "pause.fill" : "play.fill")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(iconTint)
                                        .frame(width: 30, height: 30)
                                        .background(iconTint.opacity(0.10), in: Circle())
                                }
                            }
                            .frame(width: 32, height: 32)
                            .contentTransition(.identity)
                            .transaction { $0.animation = nil }
                            .contentShape(Rectangle())
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(controller.showsPause ? "暂停" : "播放")
                        }
                        .buttonStyle(BiliTactilePressStyle())
                        .keyboardShortcut(controller.ownsWindowShortcuts ? nil : KeyboardShortcut(.space, modifiers: []))
                        .help(controller.showsPause ? "暂停 (Space)" : "播放 (Space)")

                        if !isLive {
                            Button {
                                controller.skip(by: -5)
                            } label: {
                                Image(systemName: "gobackward.5")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(iconTint.opacity(0.85))
                                    .frame(width: 28, height: 28)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(BiliTactilePressStyle())
                            .modifier(GlassControlHoverBackground(cornerRadius: 14, isDarkBackdrop: isFullscreenPresentation))
                            .keyboardShortcut(.leftArrow, modifiers: [])
                            .help("快退 5 秒 (←)")

                            Button {
                                controller.skip(by: 5)
                            } label: {
                                Image(systemName: "goforward.5")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(iconTint.opacity(0.85))
                                    .frame(width: 28, height: 28)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(BiliTactilePressStyle())
                            .modifier(GlassControlHoverBackground(cornerRadius: 14, isDarkBackdrop: isFullscreenPresentation))
                            .keyboardShortcut(.rightArrow, modifiers: [])
                            .help("快进 5 秒 (→)")
                        }

                        Spacer(minLength: 12)

                        if isFullscreenPresentation && !isLive {
                            let enabled = appStore.danmakuSettings.isEnabled
                            let toggle = { appStore.danmakuSettings.isEnabled.toggle() }
                            Button(action: toggle) {
                                Image(systemName: enabled ? "text.bubble.fill" : "text.bubble")
                                    .foregroundStyle(enabled ? BiliTheme.pink : iconTint)
                                    .font(.system(size: 15, weight: .semibold))
                                    .frame(width: 30, height: 30).contentShape(Circle())
                            }
#if BILI_TEST
                            .onAppear { ExperienceCheck.toggleOverlay = toggle }
                            .onDisappear { ExperienceCheck.toggleOverlay = nil }
#endif
                            .help(enabled ? "关闭弹幕" : "开启弹幕")
                            .accessibilityLabel("弹幕").accessibilityValue(enabled ? "已开启" : "已关闭")
                            .buttonStyle(BiliTactilePressStyle())
                            .modifier(GlassControlHoverBackground(cornerRadius: 15, isDarkBackdrop: true))
                        }
                        TransportOptions(controller: controller, isLive: isLive, fullscreen: isFullscreenPresentation,
                                         onSelectQuality: onSelectQuality)
                        Button {
                            withAnimation(BiliMotion.curve(.spring(response: 0.25, dampingFraction: 0.72))) {
                                controller.toggleMute()
                            }
                        } label: {
                            Image(systemName: controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(controller.isMuted ? BiliTheme.pink : iconTint.opacity(0.85))
                                .contentTransition(BiliMotion.enabled ? .symbolEffect(.replace, options: .speed(BiliMotion.speed)) : .identity)
                                .frame(width: 28, height: 28)
                                .contentShape(Circle())
                        }
                        .buttonStyle(BiliTactilePressStyle())
                        .modifier(GlassControlHoverBackground(cornerRadius: 14, isDarkBackdrop: isFullscreenPresentation))
                        .help(controller.isMuted ? "取消静音" : "静音")

                        Slider(value: Binding(get: { controller.isMuted ? 0 : controller.volume },
                                              set: { controller.setVolume($0) }), in: 0...1)
                            .controlSize(.small)
                            .tint(BiliTheme.pink)
                            .frame(minWidth: 44, idealWidth: 66, maxWidth: 84)
                            .accessibilityLabel("音量")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, isLive ? 9 : 6)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: isLive ? 24 : 22, style: .continuous))

                // RIGHT: Separate Circular Liquid Glass Fullscreen Button
                Button {
                    onToggleFullscreen()
                } label: {
                    Image(systemName: isFullscreenPresentation
                          ? "arrow.down.right.and.arrow.up.left"
                          : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(isFullscreenPresentation ? .white : BiliTheme.pink)
                        .contentTransition(BiliMotion.enabled ? .symbolEffect(.replace, options: .speed(BiliMotion.speed)) : .identity)
                        .frame(width: isLive ? 48 : 56, height: isLive ? 48 : 56)
                        .contentShape(Circle())
                }
                .buttonStyle(BiliTactilePressStyle())
                .glassEffect(.regular.interactive(), in: Circle())
                .help(isFullscreenPresentation ? "退出视频全屏 (Esc / F)" : "进入视频全屏 (F)")
                .keyboardShortcut("f", modifiers: [])
            }
        }
    }

}

private struct TransportOptions: View {
    enum Panel { case speed, quality, subtitles }
    @Environment(AppStore.self) private var store
    let controller: BiliPlayerController
    let isLive: Bool
    let fullscreen: Bool
    let onSelectQuality: ((Int, Bool) -> Void)?
    @State private var panel: Panel?

    private var qualityTitle: String {
        if controller.qualityChanging { return "切换中…" }
        let q = controller.currentQuality
        if let label = VideoQuality(rawValue: q)?.label { return String(label.prefix(while: { $0 != " " })) }
        return controller.availableQualities.first(where: { $0.quality == q })?.display_desc ?? "画质"
    }

    var body: some View {
        let ink: Color = fullscreen ? .white : .primary
        HStack(spacing: 6) {
            if !isLive {
                option(.speed, name: "播放速度") {
                    Text(controller.playbackRate == 1 ? "倍速" : String(format: "%.3g×", controller.playbackRate))
                        .videoFont(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(controller.playbackRate == 1 ? ink.opacity(0.86) : BiliTheme.pink)
                        .padding(.horizontal, 9)
                }
            }
            if onSelectQuality != nil {
                option(.quality, name: "清晰度与播放协议") {
                    Text(qualityTitle).videoFont(.system(size: 12, weight: .semibold))
                        .foregroundStyle(BiliTheme.pink).padding(.horizontal, 10).frame(minHeight: 26)
                        .background(BiliTheme.pink.opacity(0.12), in: Capsule())
                }.disabled(controller.availableQualities.isEmpty || controller.qualityChanging)
            }
            if !isLive {
                option(.subtitles, name: controller.availableSubtitleTracks.isEmpty ? "暂无字幕" : "字幕") {
                    Image(systemName: controller.activeSubtitleTrackID == nil ? "captions.bubble" : "captions.bubble.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(controller.activeSubtitleTrackID == nil ? ink.opacity(0.85) : BiliTheme.pink)
                        .frame(width: 28)
                }.disabled(controller.availableSubtitleTracks.isEmpty)
            }
        }
#if BILI_TEST
        .onAppear {
            if !fullscreen {
                let binding = $panel
                ExperienceCheck.showOptions = { option in
                    binding.wrappedValue = option == "quality" ? .quality : (option == "speed" ? .speed : nil)
                }
            }
        }
#endif
        .onChange(of: panel) { _, value in
            if fullscreen {
                controller.optionsVisible = value != nil
                if value == nil { BiliFullscreenPlayerManager.shared.revealDock(for: controller) }
            }
        }
        .onDisappear { if fullscreen { controller.optionsVisible = false } }
    }

    private func option<Label: View>(_ key: Panel, name: String, @ViewBuilder label: () -> Label) -> some View {
        Button { panel = key } label: {
            label().frame(minHeight: 28).contentShape(Capsule())
        }
        .fixedSize().buttonStyle(BiliTactilePressStyle())
        .modifier(GlassControlHoverBackground(cornerRadius: 14, isDarkBackdrop: fullscreen))
        .accessibilityLabel(name).help(name)
        .popover(isPresented: Binding(get: { panel == key }, set: { value in
            if value { panel = key } else if panel == key { panel = nil }
        }), arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 12) {
                Text(name).videoFont(.headline)
                switch key {
                case .speed:
                    Picker("播放速度", selection: Binding(get: { controller.playbackRate }, set: { rate in
                        controller.setRate(rate)
                        panel = nil
                    })) {
                        ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) {
                            Text(String(format: "%.3g×", $0)).tag($0)
                        }
                    }.labelsHidden().pickerStyle(.radioGroup)
                case .quality:
                    if controller.videoSize.width > 0 {
                        Text("\(controller.usingDASH ? "DASH" : "MP4") · \(Int(controller.videoSize.width)) × \(Int(controller.videoSize.height))")
                            .videoFont(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    ScrollView {
                        Picker("画质", selection: Binding(get: { controller.currentQuality }, set: { q in
                            panel = nil
                            onSelectQuality?(q, controller.usingDASH || store.preferDASHPlayback)
                        })) {
                            ForEach(controller.availableQualities) { format in Text(format.title).tag(format.quality) }
                        }.labelsHidden().pickerStyle(.radioGroup).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 230).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Button(controller.usingDASH ? "切换为 MP4 兼容流" : "启用 DASH 高清流") {
                        store.preferDASHPlayback = !controller.usingDASH
                        panel = nil
                        onSelectQuality?(controller.currentQuality, store.preferDASHPlayback)
                    }.buttonStyle(.glass)
                case .subtitles:
                    ScrollView {
                        Picker("字幕", selection: Binding(get: { controller.activeSubtitleTrackID }, set: { id in
                            let track = controller.availableSubtitleTracks.first { $0.id == id }
                            panel = nil
                            Task { await controller.selectSubtitleTrack(track, appStore: store) }
                        })) {
                            Text("关闭字幕").tag(Int64?.none)
                            ForEach(controller.availableSubtitleTracks) { track in
                                Text(track.lan_doc).tag(Optional(track.id))
                            }
                        }.labelsHidden().pickerStyle(.radioGroup).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 230).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16).frame(width: key == .speed ? 148 : 226, alignment: .leading)
            .tint(BiliTheme.pink)
        }
    }
}

// MARK: - Clock-Isolated Leaf Views

private struct ClockDrivenSubtitleBanner: View {
    let controller: BiliPlayerController
    let clock: BiliPlaybackClock
    let bottomPadding: CGFloat

    var body: some View {
        if let subtitle = controller.activeSubtitleText(at: clock.currentTime) {
            VStack {
                Spacer()
                Text(subtitle)
                    .videoFont(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.bottom, bottomPadding)
            }
            .allowsHitTesting(false)
        }
    }
}

private struct ClockDrivenTimeText: View {
    let clock: BiliPlaybackClock
    let showDuration: Bool
    let color: Color

    var body: some View {
        Text(BiliFormatters.duration(Int(showDuration ? clock.duration : clock.currentTime)))
            .videoFont(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(color)
            .fixedSize()
    }
}

struct PictureEdgeTracker: NSViewRepresentable {
    var changed: (Bool) -> Void
    final class Edge: NSView {
        var onChange: ((Bool) -> Void)?
        private var tracking: NSTrackingArea?
        private var inside = false
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let next = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow,
                .mouseEnteredAndExited, .mouseMoved, .enabledDuringMouseDrag], owner: self)
            tracking = next
            addTrackingArea(next)
        }
        func sample(_ point: CGPoint?) {
            let next = point.map { bounds.contains($0) && $0.y < min(105, bounds.height * 0.24) } ?? false
            guard next != inside else { return }
            inside = next
            onChange?(next)
        }
        override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
        override func mouseMoved(with event: NSEvent) { sample(convert(event.locationInWindow, from: nil)) }
        override func mouseExited(with event: NSEvent) { sample(nil) }
    }
    func makeNSView(context: Context) -> Edge { Edge() }
    func updateNSView(_ view: Edge, context: Context) { view.onChange = changed }
}

private struct PictureTimeline: View {
    let controller: BiliPlayerController
    let fullscreen: Bool
    @State private var nearBottom = false

    var body: some View {
        GeometryReader { geo in
            let reveal = (nearBottom || controller.scrubbing) && (!fullscreen || controller.fullScreenSettled)
            ZStack(alignment: .bottom) {
                Color.clear.allowsHitTesting(false)
                if reveal {
                    LinearGradient(colors: [.clear, .black.opacity(0.71)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 78).allowsHitTesting(false)
                    HStack(spacing: 10) {
                        ClockDrivenTimeText(clock: controller.clock, showDuration: false, color: .white)
                        ClockDrivenScrubberBar(controller: controller, clock: controller.clock,
                                              isDarkBackdrop: fullscreen, picture: true) {
                            controller.seek(to: $0)
                        }
                        ClockDrivenTimeText(clock: controller.clock, showDuration: true, color: .white.opacity(0.9))
                    }
                    .padding(.horizontal, 16).padding(.bottom, 7)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
            .background {
                PictureEdgeTracker { inside in
                    if inside != nearBottom { nearBottom = inside }
                }
            }
            .animation(BiliMotion.curve(.smooth(duration: 0.18)), value: reveal)
        }
    }
}

private enum ScrubMetrics {
    static let hitHeight: CGFloat = 26
    static func thickness(_ active: Bool) -> CGFloat { active ? 8 : 5.5 }
    static func diameter(_ active: Bool) -> CGFloat { active ? 15 : 11 }
}

private struct ClockDrivenScrubberBar: View {
    @Environment(AppStore.self) private var appStore
    let controller: BiliPlayerController
    let clock: BiliPlaybackClock
    let isDarkBackdrop: Bool
    var picture = false
    let onSeek: (Double) -> Void

    @State private var isDragging = false
    @State private var isHovering = false
    @State private var dragRatio: Double = 0
    @State private var hoverX: CGFloat = 0
    @AppStorage("BiliSwift.seekPreviews") private var previews = true

    // AppKit can send a fresh mouseEntered when the real controls are
    // reparented into a temporary window, even with a stationary cursor.
    private var acceptsInput: Bool {
        guard controller.isFullscreen == isDarkBackdrop else { return false }
        if isDarkBackdrop { return controller.fullScreenSettled }
        return !controller.ownsWindowShortcuts || appStore.hero.phase == .expanded
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let active = acceptsInput && (isHovering || isDragging)
            ZStack {
                Capsule()
                    .fill((isDarkBackdrop || picture) ? Color.white.opacity(0.28) : Color.primary.opacity(0.14))
                    .frame(height: ScrubMetrics.thickness(active))
                MediaProgress(
                    player: controller.player, version: controller.surfaceVersion,
                    duration: clock.duration, active: active, preview: active && isDragging ? dragRatio : clock.pinnedRatio
                )
                .allowsHitTesting(false)
            }
            .frame(width: width, height: ScrubMetrics.hitHeight)
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel("播放进度")
            .accessibilityValue(BiliFormatters.duration(Int(clock.currentTime)))
            .accessibilityAdjustableAction { direction in onSeek(clock.currentTime + (direction == .increment ? 5 : -5)) }
            .overlay {
                NativeDragArea(kind: .track) { point, _, final in
                    guard acceptsInput else { return }
                    let ratio = min(max(point.x / width, 0), 1)
                    dragRatio = ratio
                    if final && clock.duration > 0 { onSeek(ratio * clock.duration) }
                    isDragging = !final
                    controller.scrubbing = !final
                    if final && isDarkBackdrop { BiliFullscreenPlayerManager.shared.revealDock(for: controller) }
                } hover: { point in
                    isHovering = point != nil && acceptsInput
                    if let point { hoverX = point.x }
                }
            }
            .onDisappear { if isDragging { controller.scrubbing = false } }
            .onChange(of: width) { isHovering = false }
            .onChange(of: acceptsInput) { _, accepts in
                if !accepts {
                    isHovering = false
                    if isDragging { controller.scrubbing = false }
                    isDragging = false
                }
            }
            .overlay(alignment: .bottomLeading) {
                if active && clock.duration > 0 {
                    let x = isDragging ? dragRatio * width : min(width, max(0, hoverX))
                    let sec = Int((x / width) * clock.duration)
                    Group {
                        if previews {
                            SeekPreview(controller: controller, seconds: sec)
                                    } else {
                            Text(BiliFormatters.duration(sec)).monospacedDigit()
                                .padding(6).glassEffect(in: Capsule())
                        }
                    }
                    .frame(width: 176)
                    .transition(.identity)
                    .offset(x: min(max(0, x - 88), max(0, width - 176)), y: -32)
                    .allowsHitTesting(false)
                }
            }
        }
        .frame(height: ScrubMetrics.hitHeight)
    }
}

/// Native Core Animation follows item time through seeks, pauses and rate
/// changes. While dragging we temporarily show the pointer's exact position.
private struct MediaProgress: NSViewRepresentable {
    let player: AVPlayer
    private let accent = BiliTheme.pink
    let version: Int
    let duration: Double
    let active: Bool
    let preview: Double?

    func makeNSView(context: Context) -> TrackView { TrackView() }
    func updateNSView(_ view: TrackView, context: Context) {
        view.configure(accent: accent, item: player.currentItem, duration: duration, active: active, preview: preview)
    }

    final class TrackView: NSView {
        private let fill = CALayer()
        private let thumb = CALayer()
        private let timeline = AVSynchronizedLayer()
        private var duration: Double = 0
        private var active = false
        private var preview: Double?
        private var installed = false
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func configure(accent: Color, item: AVPlayerItem?, duration: Double, active: Bool, preview: Double?) {
            if !installed {
                wantsLayer = true
                fill.anchorPoint = CGPoint(x: 0, y: 0.5)
                thumb.backgroundColor = NSColor.white.cgColor
                thumb.borderWidth = 2
                layer?.addSublayer(timeline)
                timeline.addSublayer(fill)
                timeline.addSublayer(thumb)
                installed = true
            }
            let tint = NSColor(accent).cgColor
            fill.backgroundColor = tint
            thumb.borderColor = tint
            guard timeline.playerItem !== item || self.duration != duration ||
                    self.active != active || self.preview != preview else { return }
            if timeline.playerItem !== item { timeline.playerItem = item }
            self.duration = duration
            self.active = active
            self.preview = preview
            needsLayout = true
        }

        override func layout() {
            super.layout()
            guard installed else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            timeline.frame = bounds
            let height = ScrubMetrics.thickness(active)
            let diameter = ScrubMetrics.diameter(active)
            let travel = max(0, bounds.width - diameter)
            let inset = diameter / 2
            let position = inset + travel * (preview ?? 0)
            fill.bounds = CGRect(x: 0, y: 0, width: position, height: height)
            fill.cornerRadius = height / 2
            fill.position = CGPoint(x: 0, y: bounds.midY)
            thumb.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            thumb.position = CGPoint(x: position, y: bounds.midY)
            thumb.cornerRadius = diameter / 2
            for (layer, key) in [(fill, "bounds.size.width"), (thumb, "position.x")] {
                layer.removeAnimation(forKey: "progress")
                guard preview == nil, duration > 0, timeline.playerItem != nil else { continue }
                let progress = CABasicAnimation(keyPath: key)
                progress.beginTime = AVCoreAnimationBeginTimeAtZero
                progress.duration = duration
                progress.fromValue = inset
                progress.toValue = inset + travel
                progress.isRemovedOnCompletion = false
                progress.fillMode = .both
                progress.timingFunction = CAMediaTimingFunction(name: .linear)
                progress.preferredFrameRateRange = .biliMotion
                layer.add(progress, forKey: "progress")
            }
        }
    }
}
