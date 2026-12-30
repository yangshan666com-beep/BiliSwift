import AppKit
import SwiftUI

@MainActor @Observable
final class PageActions {
    var activeID: UUID?
    var refreshingID: UUID?
    var request = 0

    func refresh() {
        guard let activeID, refreshingID != activeID else { return }
        refreshingID = activeID
        request &+= 1
    }

    /// A List and a ScrollView can occupy the same navigation stack. Pick the
    /// largest visible vertical document, excluding the sidebar and carousels.
    func toTop(in window: NSWindow?) {
        guard let root = window?.contentView else { return }
        var best: NSScrollView?
        var area: CGFloat = 0
        func visit(_ view: NSView) {
            guard !view.isHidden, view.alphaValue > 0 else { return }
            if let scroll = view as? NSScrollView, let document = scroll.documentView {
                let visible = scroll.visibleRect
                guard visible.width > 260, visible.height > 120,
                      document.frame.height + scroll.contentInsets.top + scroll.contentInsets.bottom > visible.height else { return }
                let size = visible.width * visible.height
                if size > area { best = scroll; area = size }
                return
            }
            for child in view.subviews { visit(child) }
        }
        visit(root)
        guard let scroll = best, let document = scroll.documentView else { return }
        let clip = scroll.contentView
        var origin = clip.bounds.origin
        origin.y = document.isFlipped ? -scroll.contentInsets.top : document.frame.maxY - clip.bounds.height + scroll.contentInsets.top
        if !BiliMotion.enabled {
            clip.scroll(to: origin)
            scroll.reflectScrolledClipView(clip)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = BiliMotion.duration(0.38)
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.83, 0.26, 1)
            clip.animator().setBoundsOrigin(origin)
        }
    }
}

private struct PageRefresh: ViewModifier {
    @Environment(AppStore.self) private var store
    @State private var id = UUID()
    let reload: @MainActor @Sendable () async -> Void

    func body(content: Content) -> some View {
        let actions = store.pageActions
        content
            .refreshable(action: reload)
            .onAppear { actions.activeID = id }
            .onDisappear {
                if actions.activeID == id { actions.activeID = nil }
                if actions.refreshingID == id { actions.refreshingID = nil }
            }
            .onChange(of: actions.request) {
                guard actions.activeID == id, actions.refreshingID == id else { return }
                Task {
                    await reload()
                    if actions.refreshingID == id { actions.refreshingID = nil }
                }
            }
    }
}

extension View {
    func pageRefresh(_ reload: @escaping @MainActor @Sendable () async -> Void) -> some View {
        modifier(PageRefresh(reload: reload))
    }
}
