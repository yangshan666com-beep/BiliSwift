import AppKit
import AVFoundation
import BiliCore
import SwiftUI

/// Use the same media timebase as the picture. SwiftUI only supplies the
/// next batch of labels. Core Animation interpolates them between updates.
struct DanmakuOverlayView: View {
    let controller: BiliPlayerController
    let settings: DanmakuSettings
    @State private var schedule = BulletSchedule(entries: [])

    var body: some View {
        if settings.isEnabled, !controller.danmakus.isEmpty, let item = controller.player.currentItem {
            GeometryReader { proxy in
                let config = BulletLayout(size: controller.liveResize ? .zero : proxy.size,
                                          settings: settings, revision: controller.danmakuRevision)
                ScheduledBullets(item: item, clock: controller.clock, schedule: schedule, opacity: settings.opacity)
                    .task(id: config) {
                        guard config.size.width > 0 else { return }
                        let items = controller.danmakus
                        let work = Task.detached(priority: .userInitiated) { config.schedule(items) }
                        let result = await withTaskCancellationHandler {
                            await work.value
                        } onCancel: { work.cancel() }
                        if !Task.isCancelled { schedule = result }
                    }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private final class BulletSchedule: Sendable {
    struct Entry: Sendable {
        let item: DanmakuItem
        let y: CGFloat
        let font: CGFloat
        let width: CGFloat
        let duration: Double
        var start: Double { item.timeSeconds }
    }

    let entries: [Entry]
    init(entries: [Entry]) { self.entries = entries }
}

private struct BulletLayout: Equatable, Sendable {
    let size: CGSize
    let scale: Double
    let speed: Double
    let area: Double
    let scrolling: Bool
    let top: Bool
    let bottom: Bool
    let revision: Int

    @MainActor init(size: CGSize, settings: DanmakuSettings, revision: Int) {
        self.size = size
        self.revision = revision
        scale = settings.fontScale
        speed = settings.speedMultiplier
        area = settings.displayAreaFraction
        scrolling = settings.showScrolling
        top = settings.showTop
        bottom = settings.showBottom
    }

    func schedule(_ items: [DanmakuItem]) -> BulletSchedule {
        let rowHeight = ceil(26 * scale)
        let rows = max(1, Int(max(1, size.height - 40) * area / rowHeight))
        let scrollDuration = max(4.2, 8.5 / speed)
        var fixedUntil = Array(repeating: -100.0, count: rows)
        var lanes = Array(repeating: (entry: -100.0, exit: -100.0, reverse: false), count: rows)
        var output: [BulletSchedule.Entry] = []
        output.reserveCapacity(items.count)
        for item in items {
            if Task.isCancelled { break }
            let movable = item.mode != .top && item.mode != .bottom
            guard (movable && scrolling) || (item.mode == .top && top) || (item.mode == .bottom && bottom) else { continue }
            let font = min(rowHeight - 5, max(12, item.fontSize * 0.68 * scale))
            let width = ceil(item.content.unicodeScalars.reduce(0.0) {
                $0 + ( $1.isASCII ? font * 0.65 : font * 1.04 )
            }) + 12
            let t = item.timeSeconds
            let reverse = item.mode == .reverse
            let duration = movable ? scrollDuration : 4
            let velocity = (size.width + width) / duration
            let available = (0..<rows).first { row in
                if fixedUntil[row] > t { return false }
                let previous = lanes[row]
                if !movable || previous.reverse != reverse { return previous.exit <= t }
                // Test both ends of the path so a wide, faster label cannot
                // overtake a short one already travelling in the same lane.
                return previous.entry <= t && previous.exit <= t + size.width / max(1, velocity)
            }
            guard let row = available ?? (item.isSelfSent ? 0 : nil) else { continue }
            let y: CGFloat
            if movable {
                lanes[row] = (t + (width + 20) / max(1, velocity), t + duration, reverse)
                y = 10 + CGFloat(row) * rowHeight
            } else {
                fixedUntil[row] = t + duration
                y = item.mode == .bottom ? max(0, size.height - 44 - CGFloat(row + 1) * rowHeight) : 10 + CGFloat(row) * rowHeight
            }
            output.append(.init(item: item, y: y, font: font, width: width, duration: duration))
        }
        return BulletSchedule(entries: output)
    }
}

private struct ScheduledBullets: NSViewRepresentable {
    let item: AVPlayerItem
    let clock: BiliPlaybackClock
    let schedule: BulletSchedule
    let opacity: Double

    func makeNSView(context: Context) -> BulletView { BulletView() }
    func updateNSView(_ view: BulletView, context: Context) {
        view.update(item: item, schedule: schedule, opacity: opacity, time: clock.currentTime)
    }
}

private final class BulletView: NSView {
    private var timeline: AVSynchronizedLayer?
    private var schedule: BulletSchedule?
    private var visible: [Int: CATextLayer] = [:]
    private var lastTime = 0.0
    private var lastSize = CGSize.zero
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(item: AVPlayerItem, schedule: BulletSchedule, opacity: Double, time: Double) {
        wantsLayer = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if timeline?.playerItem !== item {
            timeline?.removeFromSuperlayer()
            let timeline = AVSynchronizedLayer(playerItem: item)
            self.timeline = timeline
            layer?.masksToBounds = true
            layer?.addSublayer(timeline)
            visible.removeAll()
        }
        if self.schedule !== schedule {
            self.schedule = schedule
            removeLabels()
        }
        timeline?.opacity = Float(opacity)
        lastTime = time
        refresh()
    }

    override func layout() {
        super.layout()
        if lastSize != bounds.size {
            if inLiveResize, let timeline, lastSize.width > 0, lastSize.height > 0 {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                timeline.frame = bounds
                CATransaction.commit()
                return
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            removeLabels()
            refresh()
            CATransaction.commit()
        }
    }

    private func removeLabels() {
        for text in visible.values { text.removeFromSuperlayer() }
        visible.removeAll(keepingCapacity: true)
    }

    private func refresh() {
        guard let timeline, let entries = schedule?.entries, bounds.width > 1 else { return }
        lastSize = bounds.size
        timeline.frame = bounds
        for index in visible.keys {
            let bullet = entries[index]
            if lastTime >= bullet.start + bullet.duration || bullet.start > lastTime + 1 {
                visible.removeValue(forKey: index)?.removeFromSuperlayer()
            }
        }
        var lo = 0, hi = entries.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if entries[mid].start < lastTime - 15 { lo = mid + 1 } else { hi = mid }
        }
        for index in lo..<entries.count {
            let e = entries[index]
            if e.start > lastTime + 1 { break }
            guard lastTime < e.start + e.duration, visible[index] == nil else { continue }
            let label = CATextLayer()
            label.contentsScale = window?.backingScaleFactor ?? 2
            label.font = NSFont.systemFont(ofSize: e.font, weight: .semibold)
            label.fontSize = e.font
            label.string = e.item.content
            label.foregroundColor = NSColor(srgbRed: e.item.red, green: e.item.green, blue: e.item.blue, alpha: 1).cgColor
            label.shadowColor = NSColor.black.cgColor
            label.shadowOpacity = 0.95
            label.shadowOffset = CGSize(width: 0.5, height: -1)
            label.shadowRadius = 1
            label.alignmentMode = .center
            label.shouldRasterize = true
            label.rasterizationScale = label.contentsScale
            let h = ceil(e.font * 1.4)
            label.frame = CGRect(x: (bounds.width - e.width) / 2, y: bounds.height - e.y - h, width: e.width, height: h)
            if e.item.isSelfSent {
                label.borderColor = NSColor(srgbRed: 251/255, green: 114/255, blue: 153/255, alpha: 1).cgColor
                label.borderWidth = 1
                label.cornerRadius = 5
            }
            label.opacity = 0
            timeline.addSublayer(label)
            let show = CABasicAnimation(keyPath: "opacity")
            show.fromValue = 1
            show.toValue = 1
            show.beginTime = max(AVCoreAnimationBeginTimeAtZero, e.start)
            show.duration = e.duration
            show.isRemovedOnCompletion = false
            label.add(show, forKey: "lifetime")
            if e.item.mode != .top && e.item.mode != .bottom {
                let x = CABasicAnimation(keyPath: "position.x")
                let left = -e.width / 2, right = bounds.width + e.width / 2
                x.fromValue = e.item.mode == .reverse ? left : right
                x.toValue = e.item.mode == .reverse ? right : left
                x.duration = e.duration
                x.beginTime = show.beginTime
                x.isRemovedOnCompletion = false
                x.timingFunction = CAMediaTimingFunction(name: .linear)
                x.preferredFrameRateRange = .biliMotion
                label.add(x, forKey: "travel")
            }
            visible[index] = label
        }
    }
}

extension CAFrameRateRange {
    static var biliMotion: Self { .init(minimum: 60, maximum: 120, preferred: 120) }
}
