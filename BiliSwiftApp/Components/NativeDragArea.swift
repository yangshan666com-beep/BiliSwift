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
            if config?.kind == .track { deliver(event, final: false) }
        }
        override func mouseDragged(with event: NSEvent) { deliver(event, final: false) }
        override func mouseUp(with event: NSEvent) {
            deliver(event, final: true)
            downPoint = nil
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
