import AppKit
import SwiftUI

@MainActor @Observable
final class PageActions {
    var activeID: UUID?
    var refreshingID: UUID?
    var request = 0
    var scope: String?
    var term = ""
    @ObservationIgnored private var depth = 0
    @ObservationIgnored private var lastTab: RootTabView.TabID?
    @ObservationIgnored private var mounted: [(id: UUID, tab: RootTabView.TabID, depth: Int, scope: String?)] = []
    var returningTo: UUID?

    // An AppKit NavigationStack can retain the parent without sending it
    // another onAppear when popping. Restore its owner and original scope.
    func remove(_ id: UUID, selected: RootTabView.TabID) {
        mounted.removeAll { $0.id == id }
        if refreshingID == id { refreshingID = nil }
        guard activeID == id else { return }
        if let page = mounted.last(where: { $0.tab == selected && $0.depth < depth }) {
            _ = activate(page.id, tab: page.tab, depth: page.depth, scope: page.scope)
            returningTo = page.id
        } else {
            activeID = nil
            scope = nil
            term = ""
        }
    }

    func activate(_ id: UUID, tab: RootTabView.TabID, depth: Int, scope: String?) -> Bool {
        mounted.removeAll { $0.id == id }
        mounted.append((id, tab, depth, scope))
        returningTo = nil
        let back = tab == lastTab && depth < self.depth
        if activeID != id || self.scope != scope {
            term = ""
            refreshingID = nil
            activeID = id
            self.scope = scope
        }
        lastTab = tab
        self.depth = depth
        return back
    }

    func matches<T>(_ items: [T], _ text: (T) -> String) -> [T] {
        let q = term
        return q.isEmpty ? items : items.filter { text($0).localizedStandardContains(q) }
    }


    func refresh() {
        guard let activeID, refreshingID != activeID else { return }
        refreshingID = activeID
        request &+= 1
    }

    /// A List and a ScrollView can occupy the same navigation stack. Pick the
    /// largest visible vertical document, excluding the sidebar and carousels.
    func toTop(in window: NSWindow?, animated: Bool = true) {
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
        if !animated || !BiliMotion.enabled {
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

extension EnvironmentValues {
    @Entry var browsingTab: RootTabView.TabID? = nil
    @Entry var browsingDepth = 0
}

private struct PageRefresh: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(\.browsingTab) private var tab
    @Environment(\.browsingDepth) private var depth
    @State private var id = UUID()
    @State private var distance: CGFloat = 0
    @State private var alpha: CGFloat = 1
    let scope: String?
    let remote: Bool
    let reload: @MainActor @Sendable () async -> Void

    private func activate(entering: Bool) {
#if BILI_TEST
        if CommandLine.arguments.contains("lookups") {
            ExperienceCheck.note("activate scope \(scope ?? "-") tab \(tab?.rawValue ?? "-") selected \(store.selectedTab.rawValue) depth \(depth)")
        }
#endif
        guard let tab, tab == store.selectedTab else { return }
        let actions = store.pageActions
        let first = actions.activeID != id
        if first && store.searchPresented { store.searchPresented = false }
        let back = actions.activate(id, tab: tab, depth: depth, scope: scope)
        if entering && first && (depth > 0 || back || tab != .home) { slide(back: back) }
    }

    private func slide(back: Bool) {
        if BiliMotion.enabled {
            var tx = Transaction(animation: nil)
            tx.disablesAnimations = true
            withTransaction(tx) {
                distance = back ? -17 : 17
                alpha = 0.64
            }
            Task { @MainActor in
                await Task.yield()
                withAnimation(BiliMotion.curve(.spring(duration: 0.245, bounce: 0.025))) {
                    distance = 0
                    alpha = 1
                }
            }
        }
    }

    func body(content: Content) -> some View {
        let actions = store.pageActions
        content
            .refreshable(action: reload)
            .safeAreaInset(edge: .top, spacing: 0) {
                if actions.activeID == id, scope != nil && store.searchPresented {
                    Color.clear.frame(height: 74).allowsHitTesting(false)
                } else if actions.activeID == id, let scope, !actions.term.isEmpty {
                    HStack {
                        Label("\(scope) · \(actions.term)", systemImage: "line.3.horizontal.decrease")
                            .biliFont(.body.weight(.medium)).lineLimit(1)
                        if !remote {
                            Text("已载入的内容").biliFont(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("清除筛选", systemImage: "xmark.circle.fill") {
                            actions.term = ""
                        }.buttonStyle(.plain).help("清除筛选")
                    }
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .glassEffect(.regular, in: Capsule()).padding(.horizontal, 20).padding(.vertical, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .offset(x: distance).opacity(alpha)
            .onAppear { activate(entering: true) }
            .onChange(of: scope) {
                if actions.activeID == id {
                    store.searchPresented = false
                    activate(entering: false)
                }
            }
            .onDisappear {
#if BILI_TEST
                if CommandLine.arguments.contains("lookups") { ExperienceCheck.note("leaving \(scope ?? "-")") }
#endif
                if actions.activeID == id { store.searchPresented = false }
                actions.remove(id, selected: store.selectedTab)
            }
            .onChange(of: actions.returningTo) {
                if actions.returningTo == id { slide(back: true) }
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
    func pageRefresh(_ scope: String? = nil, remote: Bool = false, _ reload: @escaping @MainActor @Sendable () async -> Void) -> some View {
        modifier(PageRefresh(scope: scope, remote: remote, reload: reload))
    }
}

/// Only the leading cells take part. The grid keeps its final dimensions,
/// and long lists do not enqueue animations or delayed tasks as they scroll.
private struct PreviewArrival: ViewModifier {
    let index: Int
    @State private var visible = false
    func body(content: Content) -> some View {
        let enabled = BiliMotion.enabled
        let presented = visible || !enabled
        content
            .opacity(presented ? 1 : 0.21)
            .offset(y: presented ? 0 : 7)
            .onAppear {
                guard !visible else { return }
                guard enabled else { visible = true; return }
                let delay = Double(index) * 0.011
                withAnimation(BiliMotion.curve(.timingCurve(0.2, 0.84, 0.28, 1, duration: 0.19).delay(delay))) {
                    visible = true
                }
            }
    }
}

extension View {
    @ViewBuilder func previewArrival(_ index: Int) -> some View {
        if (0..<12).contains(index) { modifier(PreviewArrival(index: index)) }
        else { self }
    }
}
