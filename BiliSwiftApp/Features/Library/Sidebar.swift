import BiliCore
import SwiftUI

extension RootTabView {
    public enum TabID: String, CaseIterable, Hashable, Identifiable {
        case home, dynamics, bangumi, live, library, search, popular, ranking, partitions
        case history, favorites, watchLater, following, submissions, messages, series, screenings
        public var id: Self { self }
        var item: (title: String, icon: String) {
            switch self {
            case .home: ("首页推荐", "house")
            case .dynamics: ("动态", "rectangle.stack")
            case .bangumi: ("番剧", "film.stack")
            case .live: ("直播", "dot.radiowaves.left.and.right")
            case .library: ("我的", "person.crop.circle")
            case .search: ("搜索", "magnifyingglass")
            case .popular: ("热门", "flame")
            case .ranking: ("排行榜", "chart.bar")
            case .partitions: ("分区频道", "square.grid.2x2")
            case .history: ("观看历史", "clock.arrow.circlepath")
            case .favorites: ("收藏夹", "star")
            case .series: ("我的追番", "play.tv")
            case .screenings: ("点映会", "ticket")
            case .watchLater: ("稍后再看", "clock")
            case .following: ("我的关注", "person.2")
            case .submissions: ("我的投稿", "play.rectangle.on.rectangle")
            case .messages: ("消息中心", "envelope")
            }
        }
    }
}

@MainActor @Observable
final class SidebarLayout {
    typealias Item = RootTabView.TabID
    static let shared = SidebarLayout()
    static let initialHidden: Set<Item> = [.watchLater, .messages, .following, .series, .screenings]
    private static let key = "ui.sidebar.v1"
    @ObservationIgnored private let defaults: UserDefaults
    private(set) var items: [Item]
    private(set) var hidden: Set<Item>
    var visible: [Item] { items.filter { !hidden.contains($0) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.dictionary(forKey: Self.key)
        let names = (saved?["order"] as? [String] ?? []).compactMap(Item.init(rawValue:))
        var seen = Set<Item>()
        items = (names + Item.allCases).filter { seen.insert($0).inserted }
        hidden = (saved?["hidden"] as? [String]).map { Set($0.compactMap(Item.init(rawValue:))) } ?? Self.initialHidden
        if !names.contains(.series) { hidden.insert(.series) }
        if !names.contains(.screenings) { hidden.insert(.screenings) }
        if hidden.count == items.count { hidden.remove(.home) }
    }
    private func save() {
        defaults.set(["order": items.map(\.rawValue), "hidden": hidden.map(\.rawValue).sorted()], forKey: Self.key)
    }
    struct Draft {
        var items: [Item]
        var hidden: Set<Item>
        var visible: [Item] { items.filter { !hidden.contains($0) } }

        mutating func show(_ item: Item, _ visible: Bool) {
            if visible { hidden.remove(item) }
            else if self.visible.count > 1 { hidden.insert(item) }
        }

        mutating func move(_ offsets: IndexSet, to destination: Int) {
            guard (0...items.count).contains(destination) else { return }
            items.move(fromOffsets: offsets, toOffset: destination)
        }

        @MainActor mutating func reset() {
            items = Item.allCases
            hidden = SidebarLayout.initialHidden
        }
    }

    var draft: Draft { Draft(items: items, hidden: hidden) }

    func apply(_ draft: Draft) {
        guard !draft.visible.isEmpty, Set(draft.items) == Set(Item.allCases),
              draft.items.count == Item.allCases.count else { return }
        items = draft.items
        hidden = draft.hidden
        save()
    }
}

struct SidebarEditor: View {
    @Bindable private var ui = InterfacePreferences.shared
    private let sidebar: SidebarLayout
    @State private var layout: SidebarLayout.Draft
    init(layout: SidebarLayout) {
        sidebar = layout
        _layout = State(initialValue: layout.draft)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("在头像上方显示四个快捷按钮", isOn: $ui.showShortcuts).toggleStyle(.switch)
            Text("快捷按钮竖排在账户上方。关闭后仍可从菜单及相应页面访问这些功能。")
                .font(.callout).foregroundStyle(.secondary)
            Text("勾选要显示的栏目。拖动行或用箭头调整顺序。").biliFont(.subheadline).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("侧栏预览").font(.headline)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(layout.visible) { tab in
                                Label(tab.item.title, systemImage: tab.item.icon)
                                    .foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if ui.showShortcuts {
                        ShortcutLabels()
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    Label("我的", systemImage: "person.crop.circle")
                }
                .frame(width: 132)
                .padding(14)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
                List {
                ForEach(layout.items) { tab in
                    let index = layout.items.firstIndex(of: tab) ?? 0
                    HStack(spacing: 10) {
                        Toggle(isOn: Binding(get: { !layout.hidden.contains(tab) }, set: { layout.show(tab, $0) })) {
                            Label(tab.item.title, systemImage: tab.item.icon)
                        }
                        .toggleStyle(.checkbox)
                        .disabled(layout.visible == [tab])
                        Spacer()
                        Button { layout.move(IndexSet(integer: index), to: index - 1) } label: {
                            Image(systemName: "chevron.up")
                        }.disabled(index == 0).help("上移")
                        Button { layout.move(IndexSet(integer: index), to: index + 2) } label: {
                            Image(systemName: "chevron.down")
                        }.disabled(index + 1 == layout.items.count).help("下移")
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.borderless)
                    .padding(.vertical, 4)
                }
                .onMove { layout.move($0, to: $1) }
            }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 10))
            }
            HStack {
                Button("恢复默认") { layout.reset(); ui.showShortcuts = true }
                Spacer()
                Text("更改自动保存").foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .animation(BiliMotion.arrival, value: ui.showShortcuts)
        .onChange(of: sidebar.hidden) { if layout.hidden != sidebar.hidden { layout = sidebar.draft } }
        .onChange(of: layout.items) { sidebar.apply(layout) }
        .onChange(of: layout.hidden) { sidebar.apply(layout) }
        .tint(BiliTheme.pink)
    }
}

/// Vector assets keep the original Bilibili level colors in an inactive sidebar.
struct LevelBadge: View {
    let level: Int
    var senior = false
    var body: some View {
        let scale = InterfacePreferences.shared.fontScale
        let index = level == 6 && senior ? 7 : min(max(level, 0), 7)
        Group {
            if let asset = NSImage(named: "BiliLevel\(index)") {
                Image(nsImage: asset).renderingMode(.original).resizable().scaledToFit()
            } else {
                // The portable build also runs without local third-party art.
                HStack(spacing: 1) {
                    Text("LV\(min(index, 6))")
                    if index == 7 { Image(systemName: "bolt.fill") }
                }
                .font(.system(size: 9 * scale, weight: .bold, design: .rounded))
                .foregroundStyle(.white).padding(.horizontal, 3).padding(.vertical, 1)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 4))
            }
        }
            .frame(width: (index == 7 ? 36 : 26) * scale, height: 14 * scale)
            .accessibilityLabel(index == 7 ? "等级 6，硬核会员" : "等级 \(level)")
#if BILI_ACCOUNT_TEST
            .onAppear {
                AccountSmoke.seen.insert("badge")
            }
#endif
    }
}

struct SidebarAccount: View {
    @Environment(AppStore.self) private var store
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if let user = store.currentUser, user.isLogin {
                    BiliAsyncImage(url: user.avatarURL, preset: .avatar, fadeOnLoad: true)
                        .frame(width: 34, height: 34).clipShape(Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text("我的").biliFont(.headline).lineLimit(1)
                        if let level = user.level_info?.current_level, (0...7).contains(level) { LevelBadge(level: level, senior: user.is_senior_member?.value == 1) }
#if BILI_ACCOUNT_TEST
                        Color.clear.frame(height: 0).onAppear { AccountSmoke.seen.insert("sidebar") }
#endif
                    }.frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
                } else if store.isCheckingAuth {
                    ProgressView().controlSize(.small)
                    Text("正在登录…").foregroundStyle(.secondary)
                } else {
                    Image(systemName: "person.crop.circle").biliFont(.title3)
                    Text(store.accountError == nil ? "登录" : "重试登录").biliFont(.headline)
                }
            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

private enum SidebarShortcut: String, CaseIterable {
    case submit = "投稿", inbox = "私信", theme = "夜间模式", settings = "设置"
    var icon: String {
        switch self {
        case .submit: "square.and.arrow.up"
        case .inbox: "envelope"
        case .theme: "moon"
        case .settings: "gearshape"
        }
    }
}

private struct ShortcutLabels: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(SidebarShortcut.allCases, id: \.self) { action in
                Label(action.rawValue, systemImage: action.icon)
            }
        }
    }
}

struct SidebarShortcuts: View {
    @Environment(AppStore.self) private var store
    @Environment(\.controlActiveState) private var activity
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openSettings) private var openSettings
    @State private var previous = "system"
    @State private var hovered: SidebarShortcut?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(SidebarShortcut.allCases, id: \.self) { action in
                let night = action == .theme && scheme == .dark
                let title = night ? "浅色模式" : action.rawValue
                Button { perform(action) } label: {
                    HStack(spacing: 9) {
                        Image(systemName: night ? "sun.max" : action.icon)
                            .font(.system(size: 14, weight: .regular)).frame(width: 16).foregroundStyle(activity == .inactive ? Color.secondary : BiliTheme.pink)
                        Text(title).biliFont(.body).lineLimit(1).minimumScaleFactor(0.84)
                    }
                    .padding(.horizontal, 7)
                    .frame(maxWidth: .infinity, minHeight: 31, alignment: .leading)
                    .background(hovered == action ? Color.primary.opacity(0.075) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(activity == .inactive ? Color.secondary : Color.primary)
                .help(title)
                .onHover { inside in
                    if inside { hovered = action } else if hovered == action { hovered = nil }
                }
            }
        }
        .padding(.horizontal, 6)
        .animation(BiliMotion.curve(.easeOut(duration: 0.12)), value: hovered)
    }

    private func perform(_ action: SidebarShortcut) {
        switch action {
        case .settings: openSettings()
        case .inbox: store.openMessages()
        case .submit:
            NSWorkspace.shared.open(URL(string: "https://member.bilibili.com/platform/upload/video/frame")!)
        case .theme:
            if scheme == .dark {
                let lightSystem = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua,.aqua]) == .aqua
                store.appearance = previous == "system" && lightSystem ? "system" : "light"
            } else {
                previous = store.appearance
                store.appearance = "dark"
            }
        }
    }
}

/// The pinned tab bar can draw its own one-point rule independently
/// of the List scroll-edge effect. Leave its material, insets and hit
/// testing to the system. Only match a plain, top-edge drawing layer
/// directly enclosing this footer. Never alter a view-backed layer.
struct SidebarEdge: NSViewRepresentable {
    final class Probe: NSView {
        private weak var rule: CALayer?
        private weak var scrollRule: CALayer?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { restore(); return }
            DispatchQueue.main.async { [weak self] in self?.updateEdge() }
        }
        override func layout() {
            super.layout()
            updateEdge()
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func restore() {
            rule?.isHidden = false
            scrollRule?.isHidden = false
            rule = nil
            scrollRule = nil
        }
        func updateEdge() {
            guard window != nil, bounds.width > 40, bounds.height > 32 else { return }
            var node = superview
            while let container = node, container.bounds.height <= bounds.height + 28 {
                defer { node = container.superview }
                guard let layer = container.layer, layer.bounds.width >= bounds.width + 4,
                      layer.bounds.width <= bounds.width + 44 else { continue }
                let match = layer.sublayers?.first { candidate in
                    guard type(of: candidate) == CALayer.self, !(candidate.delegate is NSView),
                          candidate.sublayers?.isEmpty != false, candidate.contents == nil else { return false }
                    let f = candidate.frame
                    return f.height > 0 && f.height <= 1 && abs(f.width - layer.bounds.width) < 0.5 &&
                        abs(f.minX - layer.bounds.minX) < 0.5 && abs(f.minY - layer.bounds.minY) < 0.5
                }
                guard let match else { continue }
                if match !== rule {
                    restore()
                    guard !match.isHidden else { return }
                    rule = match
                }
                if !match.isHidden {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    match.isHidden = true
                    CATransaction.commit()
#if BILI_TEST
                    ExperienceCheck.note("sidebar divider hidden")
#endif
                }
                if let parent = layer.superlayer {
                    hideCoincidentRule(in: parent, bar: layer)
                }
                return
            }
        }

        // Some system versions add a second hairline on the scroll view's
        // bottom edge. Match only the exact width and top of this bar.
        private func hideCoincidentRule(in parent: CALayer, bar: CALayer) {
            let top = bar.convert(CGPoint(x: 0, y: bar.bounds.minY), to: parent).y
            func inspect(_ layer: CALayer, depth: Int) {
                guard depth > 0, layer !== bar, abs(layer.bounds.width - bar.bounds.width) < 0.5 else { return }
                if layer.bounds.height > 0, layer.bounds.height <= 1, type(of: layer) == CALayer.self,
                   !(layer.delegate is NSView), layer.contents == nil, layer.sublayers?.isEmpty != false,
                   abs(layer.convert(layer.bounds, to: parent).midY - top) <= 0.6 {
                    if !layer.isHidden {
                        if scrollRule !== layer { scrollRule?.isHidden = false; scrollRule = layer }
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        layer.isHidden = true
                        CATransaction.commit()
#if BILI_TEST
                        ExperienceCheck.note("sidebar scroll edge hidden")
#endif
                    }
                } else if layer.bounds.height >= bar.bounds.height - 1 {
                    for child in layer.sublayers ?? [] { inspect(child, depth: depth - 1) }
                }
            }
            for sibling in parent.sublayers ?? [] { inspect(sibling, depth: 5) }
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ nsView: Probe, context: Context) { nsView.needsLayout = true }
    static func dismantleNSView(_ nsView: Probe, coordinator: ()) { nsView.restore() }
}
