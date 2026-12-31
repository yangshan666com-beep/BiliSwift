import AppKit
import SwiftUI

/// Receives the full mouse sequence even if focus changes or the pointer
/// leaves the original hit rectangle. Coordinates are in points, y down.
struct NativeDragArea: NSViewRepresentable {
    enum Kind { case track, move, resize }
    let kind: Kind
    let update: (CGPoint, CGSize, Bool) -> Void
    var hover: ((CGPoint?) -> Void)?
    var doubleClick: (() -> Void)?

    final class MouseArea: NSView {
        var config: NativeDragArea?
        var downPoint: NSPoint?
        private var tracking: NSTrackingArea?
        private var feedback = StepFeedback()
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            guard config?.hover != nil else { return }
            let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited,
                                                           .mouseMoved, .enabledDuringMouseDrag], owner: self, userInfo: nil)
            tracking = area
            addTrackingArea(area)
        }
        override func resetCursorRects() {
            super.resetCursorRects()
            if config?.kind == .move { addCursorRect(bounds, cursor: .openHand) }
            if config?.kind == .resize { addCursorRect(bounds, cursor: .crosshair) }
            if config?.kind == .track { addCursorRect(bounds, cursor: .pointingHand) }
        }
        override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
        override func mouseMoved(with event: NSEvent) { config?.hover?(convert(event.locationInWindow, from: nil)) }
        override func mouseExited(with event: NSEvent) { config?.hover?(nil) }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2, let action = config?.doubleClick { action(); return }
            downPoint = event.locationInWindow
            if config?.kind == .track {
                let x = convert(event.locationInWindow, from: nil).x
                feedback.begin(value: x, step: feedbackStep)
                deliver(event, final: false)
            }
        }
        private var feedbackStep: Double { max(12, bounds.width / 48) }
        override func mouseDragged(with event: NSEvent) {
            if config?.kind == .track, downPoint != nil {
                feedback.move(value: min(bounds.width, max(0, convert(event.locationInWindow, from: nil).x)), step: feedbackStep)
            }
            deliver(event, final: false)
        }
        override func mouseUp(with event: NSEvent) {
            deliver(event, final: true)
            downPoint = nil
            feedback.end()
        }
        private func deliver(_ event: NSEvent, final: Bool) {
            guard let downPoint else { return }
            let at = event.locationInWindow
            let p = convert(at, from: nil)
            config?.update(p, CGSize(width: at.x - downPoint.x, height: downPoint.y - at.y), final)
            if final { config?.hover?(nil) }
        }
    }

    func makeNSView(context: Context) -> MouseArea {
        let view = MouseArea()
        view.config = self
        return view
    }
    func updateNSView(_ view: MouseArea, context: Context) { view.config = self }
    static func dismantleNSView(_ view: MouseArea, coordinator: ()) { view.config = nil }
}


/// One alignment pulse per new detent, at most once every 55 ms.
/// No trigger from playback, preference initialization or ordinary clicks.
@MainActor final class StepFeedback {
    private var bucket: Int?
    private var last = -Double.infinity
    func begin(value: Double, step: Double) {
        bucket = Int((value / step).rounded())
        last = -Double.infinity
    }
    @discardableResult
    func move(value: Double, step: Double, now: TimeInterval = CACurrentMediaTime()) -> Bool {
        guard let old = bucket else { return false }
        let next = Int((value / step).rounded())
        guard old != next else { return false }
        bucket = next
        guard InterfacePreferences.shared.haptics, now - last >= 0.055 else { return false }
        last = now
#if !BILI_TEST
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
#endif
        return true
    }
    func end() { bucket = nil }
}

/// Only the paused, inline left column consumes wheel input. A single
/// geometry transform retains the original player, timeline and controls.
struct PauseScrollArea: NSViewRepresentable {
    let enabled: Bool
    @Binding var progress: CGFloat
    let height: CGFloat
    final class Area: NSView {
        var config: PauseScrollArea?
        var monitor: Any?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        func setTracking(_ enabled: Bool) {
            if !enabled {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            } else if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    let consumed = MainActor.assumeIsolated {
                        guard let self, let window = self.window, window === event.window,
                              !self.isHiddenOrHasHiddenAncestor, window.attachedSheet == nil,
                              event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                              abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else { return false }
                        let point = self.convert(event.locationInWindow, from: nil)
                        guard self.bounds.contains(point) else { return false }
                        let distance = -event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 26)
                        return self.scroll(by: distance, y: point.y)
                    }
                    return consumed ? nil : event
                }
            }
        }
        func scroll(by distance: CGFloat, y: CGFloat) -> Bool {
            guard let config, config.enabled, distance != 0,
                  y <= config.height || config.progress > 0 && distance < 0 else { return false }
            let amount = min(1, max(0, config.progress + distance / max(180, config.height * 0.43)))
            guard amount != config.progress else { return false }
            withAnimation(BiliMotion.curve(.interactiveSpring(response: 0.17, dampingFraction: 0.96, blendDuration: 0.055))) {
                config.progress = amount
            }
            return true
        }
    }
    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ view: Area, context: Context) {
        view.config = self
        view.setTracking(enabled)
    }
    static func dismantleNSView(_ view: Area, coordinator: ()) {
        view.setTracking(false)
        view.config = nil
    }
}
