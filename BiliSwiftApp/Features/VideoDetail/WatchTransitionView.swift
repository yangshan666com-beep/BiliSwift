import AppKit
import QuartzCore
import SwiftUI

/// A temporary, noninteractive carrier for the actual watch view. Everything
/// is laid out at its final size once. The render server interpolates the
/// transform and mask even while SwiftUI applies an arriving page of data.
@MainActor final class WatchTransitionView: NSView {
    private let sheet = NSView()
    private let clip = CALayer()
    private let shadowLayer = CALayer()
    private let rim = CALayer()
    private var activeShadow: Float = 0
    private let carrier = NSView()
    private let surround = CAShapeLayer()
    private let title = CALayer()
    private let titleMaterial = CALayer()
    private let start: CGRect
    private let end: CGRect
    private let shrink: CATransform3D
    private let stageInCarrier: CGRect

    init(flight: WatchFlight, page: NSView, opening: Bool) {
        // The hosting page is flipped. The native carrier uses a bottom-left
        // origin, including when the source is on a secondary display.
        let h = flight.canvas.height
        func local(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: h - rect.maxY, width: rect.width, height: rect.height)
        }
        let content = local(flight.content)
        let stage = local(flight.stage)
        let cover = local(flight.cover)
        stageInCarrier = stage.offsetBy(dx: -content.minX, dy: -content.minY)
        start = cover
        end = local(flight.goal)
        let scale = cover.width / max(1, stage.width)
        // AppKit puts the backing layer’s anchor at the lower-left corner.
        let dx = cover.midX - content.minX - (stage.midX - content.minX) * scale
        let dy = cover.midY - content.minY - (stage.midY - content.minY) * scale
        shrink = CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), scale, scale, 1)
        super.init(frame: CGRect(origin: .zero, size: flight.canvas.size))
        wantsLayer = true
        clip.backgroundColor = NSColor.black.cgColor
        clip.cornerCurve = .continuous
        // Keep the shadow outside the content mask. An explicit shadow path
        // follows the same spring as the clip without rasterizing the page.
        shadowLayer.frame = bounds
        shadowLayer.shadowColor = NSColor.black.cgColor
        layer?.addSublayer(shadowLayer)
        sheet.frame = bounds
        sheet.wantsLayer = true
        sheet.layer?.mask = clip
        addSubview(sheet)
        rim.zPosition = 3
        rim.cornerCurve = .continuous
        layer?.addSublayer(rim)
        carrier.frame = content
        carrier.wantsLayer = true
        sheet.addSubview(carrier)
        page.frame = carrier.bounds
        carrier.addSubview(page)
        page.layoutSubtreeIfNeeded()
        // The poster remains pixel-for-pixel opaque. Soften the first few
        // visible pixels of controls and sidebar as the clip uncovers them.
        // This layer inherits the stage transform, including on interruption.
        let path = CGMutablePath()
        path.addRect(carrier.bounds)
        path.addRoundedRect(in: stage.offsetBy(dx: -content.minX, dy: -content.minY),
                            cornerWidth: 16, cornerHeight: 16)
        surround.frame = carrier.bounds
        surround.path = path
        surround.fillRule = .evenOdd
        surround.zPosition = 1
        title.zPosition = 2
        title.addSublayer(titleMaterial)
        carrier.layer?.masksToBounds = false
        carrier.layer?.addSublayer(title)
        carrier.layer?.addSublayer(surround)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        setPose(open: !opening)
        CATransaction.commit()
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        let dark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            let background = NSColor.controlBackgroundColor.cgColor
            sheet.layer?.backgroundColor = background
            surround.fillColor = background
            title.backgroundColor = background
            // cacheDisplay captures the controls without the system's raised
            // titlebar material. Restore its dark-mode luminance in transit.
            titleMaterial.backgroundColor = NSColor.white.withAlphaComponent(dark ? 0.043 : 0).cgColor
            rim.borderColor = (dark ? NSColor.white : .black).withAlphaComponent(dark ? 0.11 : 0.08).cgColor
        }
        rim.borderWidth = 1 / max(1, window.backingScaleFactor)
        activeShadow = NSApp.isActive ? (dark ? 0.675 : 0.41) : (dark ? 0.29 : 0.15)
        setPose(open: clip.bounds.width == end.width)
        CATransaction.commit()
    }

    /// Read the geometry being drawn, even if a frame was skipped while
    /// decoding thumbnails. Never schedule the handoff from a second timer.
    var expansion: CGFloat? {
        guard let visible = clip.presentation(), end.width > start.width else { return nil }
        return min(1, max(0, (visible.bounds.width - start.width) / (end.width - start.width)))
    }

    // Only cache the native title strip, never the SwiftUI page or the video.
    // It travels inside the same carrier as the content, in both directions.
    func carryTitle(from container: NSView, opening: Bool) {
        let height = end.maxY - carrier.frame.maxY
        guard height > 0, height < 120, let frame = container.superview,
              let host = carrier.layer else { return }
        var strip = frame.bounds
        strip.origin.y = frame.isFlipped ? frame.bounds.minY : frame.bounds.maxY - height
        strip.size.height = height
        guard let bitmap = frame.bitmapImageRepForCachingDisplay(in: strip) else { return }
        frame.cacheDisplay(in: strip, to: bitmap)
        guard let image = bitmap.cgImage else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        title.contents = image
        title.frame = CGRect(x: 0, y: carrier.bounds.height, width: carrier.bounds.width, height: height)
        titleMaterial.frame = title.bounds
        if !opening { title.opacity = 1 }
        host.masksToBounds = false
        CATransaction.commit()
    }

    // The native carrier covers the underlying card until the last frame.
    // Draw just the card's original labels in the video plane for the last
    // part of the return, leaving the cover and the playing layer untouched.
    func returnLabels(for session: HeroPlaybackSession, duration: TimeInterval) {
        guard duration > 0, let host = carrier.layer, start.width > 0, stageInCarrier.width > 0 else { return }
        let renderer = ImageRenderer(content: CardBadges(video: session.original, rankBadge: session.rankBadge)
            .frame(width: start.width, height: start.height))
        renderer.scale = window?.backingScaleFactor ?? 2
        guard let image = renderer.cgImage else { return }
        let labels = CALayer()
        labels.frame = stageInCarrier
        labels.contents = image
        labels.contentsGravity = .resize
        labels.zPosition = 1.5
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        let settle = CABasicAnimation(keyPath: "transform.translation.y")
        settle.fromValue = -3 * stageInCarrier.width / start.width
        settle.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [fade, settle]
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        group.duration = duration * 0.43
        fade.duration = group.duration
        settle.duration = group.duration
        group.beginTime = host.convertTime(CACurrentMediaTime(), from: nil) + duration * 0.54
        group.fillMode = .backwards
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.addSublayer(labels)
        labels.add(group, forKey: "returnLabels")
        CATransaction.commit()
    }

    // NSView manages the carrier's own layer. sublayerTransform leaves that
    // frame and the NSHostingView's layout proposals completely untouched.
    private func setPose(open: Bool) {
        let rect = open ? end : start
        clip.bounds = CGRect(origin: .zero, size: rect.size)
        clip.position = CGPoint(x: rect.midX, y: rect.midY)
        // AppKit's normal unified, titled window has a much tighter
        // continuous corner than the 24pt card sheet used previously.
        clip.cornerRadius = open ? 16 : 11
        rim.bounds = clip.bounds
        rim.position = clip.position
        rim.cornerRadius = clip.cornerRadius
        rim.opacity = open ? 1 : 0
        shadowLayer.shadowPath = CGPath(roundedRect: rect, cornerWidth: clip.cornerRadius,
                                   cornerHeight: clip.cornerRadius, transform: nil)
        shadowLayer.shadowOpacity = open ? activeShadow : 0
        shadowLayer.shadowRadius = open ? 18 : 4
        shadowLayer.shadowOffset = CGSize(width: 0, height: open ? -17 : -2)
        surround.opacity = open ? 0 : 0.94
        title.opacity = open ? 1 : 0
        carrier.layer?.sublayerTransform = open ? CATransform3DIdentity : shrink
    }

    func run(opening: Bool, duration: TimeInterval, completion: @escaping @MainActor () -> Void) {
        guard duration > 0, let body = carrier.layer else { completion(); return }
        let layers: [(CALayer, String)] = [
            (body, "sublayerTransform"), (clip, "position"), (clip, "bounds"), (clip, "cornerRadius"),
            (rim, "position"), (rim, "bounds"), (rim, "cornerRadius"), (rim, "opacity"),
            (shadowLayer, "shadowPath"), (shadowLayer, "shadowOffset"), (shadowLayer, "shadowRadius"), (shadowLayer, "shadowOpacity"),
            (surround, "opacity"), (title, "opacity")
        ]
        let previous = layers.map { layer, key in
            (layer.animation(forKey: key) == nil ? layer : (layer.presentation() ?? layer)).value(forKeyPath: key)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { Task { @MainActor in completion() } }
        setPose(open: opening)
        let maximum = Float(min(120, window?.screen?.maximumFramesPerSecond ?? 60))
        for (i, entry) in layers.enumerated() {
            let (layer, key) = entry
            // One native spring for position, scale, material and clipping.
            // These pairs reach the endpoint within a fraction of a pixel at
            // the existing handoff deadline, without a long oscillating tail.
            let animation = CASpringAnimation(perceptualDuration: opening ? duration : duration * 0.95,
                                              bounce: opening ? 0.097 : 0.08)
            animation.keyPath = key
            animation.fromValue = previous[i]
            animation.toValue = layer.value(forKeyPath: key)
            animation.duration = duration
            animation.preferredFrameRateRange = .init(minimum: min(80, maximum), maximum: maximum, preferred: maximum)
            layer.add(animation, forKey: key)
        }
        CATransaction.commit()
    }
}

/// Only the actual document or the feed can become key. The temporary
/// carrier never competes for the traffic lights, text input or shortcuts.
final class WatchTransitionWindow: NSWindow {
    // Transparent padding for the shadow is allowed to extend under the
    // menu bar. AppKit must not shift the whole transition to fit that padding.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
