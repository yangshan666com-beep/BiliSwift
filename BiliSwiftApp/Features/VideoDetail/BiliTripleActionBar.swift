import AppKit
import BiliCore
import SwiftUI

struct BiliTripleActionBar: View {
    let bvid: String
    let stat: VideoStat?
    var likeDelta = 0
    let status: VideoTripleStatus
    let busy: Bool
    let onLike: () -> Void
    let onCoin: () -> Void
    let onFavorite: () -> Void
    let onTriple: @MainActor () async -> Bool
    let onWatchLater: () -> Void
    @State private var pressing = false
    @State private var pending = false
    private let size: CGFloat = 40
    private let spacing: CGFloat = 20

    var body: some View {
        HStack(spacing: 16) {
            VStack(spacing: 4) {
                HStack(spacing: spacing) {
                    ReactionPress(disabled: busy || pending, liked: status.isLiked, pressing: $pressing,
                                  tap: onLike, hold: submitTriple)
                        .frame(width: size, height: size)
                        .background {
                            artwork(status.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup", active: status.isLiked)
                                .allowsHitTesting(false)
                        }
                        .accessibilityAction(named: "一键三连") { submitTriple() }
                        .help("单击点赞，长按 1.2 秒一键三连")
                    Button(action: onCoin) {
                        artwork(nil, active: status.coinCount > 0)
                    }
                    .help(status.coinCount > 0 ? "已投 \(status.coinCount) 枚" : "投币")
                    .accessibilityLabel("投币")
                    .accessibilityValue(status.coinCount > 0 ? "已投 \(status.coinCount) 枚" : "未投币")
                    Button(action: onFavorite) {
                        artwork(status.isFavoured ? "star.fill" : "star", active: status.isFavoured)
                    }
                    .help(status.isFavoured ? "管理收藏" : "收藏")
                    .accessibilityLabel(status.isFavoured ? "管理收藏" : "收藏")
                    .accessibilityValue(status.isFavoured ? "已收藏" : "未收藏")
                }
                .buttonStyle(.plain)
                .disabled(busy || pending)
                HStack(spacing: spacing) {
                    count(stat?.like.map { max(0, $0 + likeDelta) }, active: status.isLiked)
                    count(stat?.coin, active: status.coinCount > 0)
                    count(stat?.favorite, active: status.isFavoured)
                }
                .opacity(pressing || pending ? 0 : 1)
                .overlay {
                    if pressing || pending {
                        Text(pending ? "正在三连…" : "继续按住三连").videoFont(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            Button(action: submitTriple) { Label("一键三连", systemImage: "sparkles") }
                .buttonStyle(.glassProminent).tint(BiliTheme.pink)
                .disabled(busy || pending)
            Button(action: onWatchLater) { Label("稍后再看", systemImage: "clock") }
                .buttonStyle(.glass)
            if let url = URL(string: "https://www.bilibili.com/video/\(bvid)") {
                ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.glass).labelStyle(.iconOnly).help("分享")
            }
        }
        .lineLimit(1)
        .padding(.vertical, 5)
        .padding(.horizontal, 3)
    }

    private var selectionMotion: Animation? {
        BiliMotion.curve(.timingCurve(0.30, 0.06, 0.24, 1, duration: 0.37))
    }

    private func artwork(_ symbol: String?, active: Bool) -> some View {
        Group {
            if let symbol { Image(systemName: symbol).font(.system(size: 16, weight: .semibold)) }
            else { BiliCoinIcon().scaleEffect(1.12) }
        }
        .foregroundStyle(active ? Color.white : Color.primary)
        .contentTransition(.opacity)
        .modifier(SelectionScale(progress: active ? 1 : 0, depth: 0.16))
        .frame(width: size, height: size)
        .background {
            PinkFill(progress: active ? 1 : 0, radius: size / 2)
                .allowsHitTesting(false)
        }
        .glassEffect(.regular, in: Circle())
        .contentShape(Circle())
        .animation(selectionMotion, value: active)
    }

    /// The center tints first. Both stops stay inside the original glass
    /// silhouette, even if selection reverses during a network response.
    private struct PinkFill: View, Animatable {
        nonisolated var progress: CGFloat
        let radius: CGFloat
        nonisolated var animatableData: CGFloat {
            get { progress }
            set { progress = newValue }
        }
        var body: some View {
            let color = ClientAccent.sakura.color
            let t = min(1, max(0, progress))
            let reach = radius * 1.48 * t
            Circle().fill(RadialGradient(colors: [
                color.opacity(min(1, t * 3.5)), color.opacity(min(1, t * 2)), color.opacity(0)
            ], center: .center, startRadius: max(0, reach - radius * 0.46), endRadius: max(0.01, reach)))
        }
    }

    // Interpolate the same phase as the fill. Reversals start at the current
    // scale, and neither the 40 pt hit target nor the glass rim ever grows.
    private struct SelectionScale: ViewModifier, Animatable {
        nonisolated var progress: Double
        let depth: Double
        nonisolated var animatableData: Double {
            get { progress }
            set { progress = newValue }
        }
        func body(content: Content) -> some View {
            let t = min(1, max(0, progress))
            content.scaleEffect(1 - depth * 4 * t * (1 - t))
        }
    }

    private func count(_ value: Int?, active: Bool) -> some View {
        Text(stat == nil ? "–" : BiliFormatters.compactCount(value ?? 0))
            .contentTransition(.opacity)
            .videoFont(.caption.monospacedDigit()).minimumScaleFactor(0.72)
            .foregroundStyle(active ? ClientAccent.sakura.color : .secondary)
            .frame(width: size)
            .animation(selectionMotion, value: active)
    }

    private func submitTriple() {
        guard !busy, !pending else { return }
        pending = true
        Task { @MainActor in
            defer { pending = false }
            _ = await onTriple()
        }
    }
}

/// The same mouse sequence ends as a tap, a hold, or a cancellation.
/// NSButton keeps receiving mouse-up outside the original hit rectangle.
struct ReactionPress: NSViewRepresentable {
    let disabled: Bool
    let liked: Bool
    @Binding var pressing: Bool
    let tap: () -> Void
    let hold: () -> Void

    final class Area: NSButton {
        @objc func like() {
            guard let control, !control.disabled, isEnabled else { return }
            control.tap()
        }
        override var intrinsicContentSize: NSSize { NSSize(width: 40, height: 40) }
        override var alignmentRectInsets: NSEdgeInsets { .init(top: 0, left: 0, bottom: 0, right: 0) }
        var control: ReactionPress?
        var timer: Task<Void, Never>?
        private var start: CGPoint?
        private var fired = false
        private var beganAt: TimeInterval = 0
        private static let holdDuration: TimeInterval = 1.2
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) { beginPress(at: event.locationInWindow, time: event.timestamp) }
        override func mouseDragged(with event: NSEvent) { drag(to: event.locationInWindow) }
        override func mouseUp(with event: NSEvent) { endPress(at: event.locationInWindow, time: event.timestamp) }

        func beginPress(at point: NSPoint, time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
            cancel()
            guard let control, !control.disabled, isEnabled else { return }
            highlight(true)
            start = point
            beganAt = time
            fired = false
            // The animation and the action share the same press deadline.
            // A busy rendering pass must not add another timer's worth of delay.
            let down = ContinuousClock.now
            timer = Task { [weak self] in
                do {
                    try await Task.sleep(until: down + .milliseconds(130), clock: .continuous)
                    guard !Task.isCancelled else { return }
                    self?.control?.pressing = true
                    try await Task.sleep(until: down + .seconds(Area.holdDuration), clock: .continuous)
                    guard !Task.isCancelled else { return }
                    self?.completeHold()
                } catch { return }
            }
        }
        private func completeHold() {
            guard !fired, start != nil, window?.isVisible == true, isEnabled,
                  let control, !control.disabled else { return }
            fired = true
            control.hold()
            control.pressing = false
        }
        func drag(to p: NSPoint) {
            guard let start else { return }
            if hypot(p.x - start.x, p.y - start.y) > 18 { cancel() }
        }
        func endPress(at point: NSPoint, time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
            defer { cancel() }
            guard start != nil, !fired, bounds.contains(convert(point, from: nil)) else { return }
            // Use event timestamps if mouse-up beats the timer on a busy main run loop.
            if time - beganAt >= Self.holdDuration { completeHold() }
            else { like() }
        }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
            if let newWindow {
                NotificationCenter.default.addObserver(self, selector: #selector(lostFocus),
                    name: NSWindow.didResignKeyNotification, object: newWindow)
            } else { cancel() }
            super.viewWillMove(toWindow: newWindow)
        }
        @objc private func lostFocus(_ note: Notification) { cancel() }
        func cancel() {
            highlight(false)
            start = nil
            timer?.cancel()
            timer = nil
            if control?.pressing == true { control?.pressing = false }
        }
    }

    func makeNSView(context: Context) -> Area {
        let button = Area()
        button.title = ""
        button.isBordered = false
        button.setButtonType(.momentaryChange)
        button.target = button
        button.action = #selector(Area.like)
        button.identifier = .init("BiliLike")
        return button
    }
    func updateNSView(_ view: Area, context: Context) {
        view.control = self
        view.isEnabled = !disabled
        view.setAccessibilityLabel(liked ? "取消点赞" : "点赞")
        view.setAccessibilityValue(liked ? "已点赞" : "未点赞")
    }
    static func dismantleNSView(_ view: Area, coordinator: ()) {
        view.cancel()
        view.control = nil
    }
}
