import BiliCore
import SwiftUI

/// The same capsule stays mounted for the entire search transition.
public struct MorphingGlassSearchOverlay: View {
    @Environment(AppStore.self) private var appStore

    public let onCommitSearch: (String) -> Void

    @Namespace private var searchGlassNS
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let ui = InterfacePreferences.shared
    private var isExpanded: Bool { appStore.searchPresented }
    @State private var query = ""
    @State private var suggestions: [String] = []
    @State private var hotItems: [HotSearchItem] = []
    @FocusState private var isInputFocused: Bool

    public init(onCommitSearch: @escaping (String) -> Void) {
        self.onCommitSearch = onCommitSearch
    }

    public var body: some View {
        GeometryReader { proxy in
            let width = min(510, max(48, proxy.size.width - 150))
            let midX = proxy.size.width / 2
            let side = CGFloat(ui.buttonSize)
            let inset = side / 2 + 22
            let x = ui.corner.leftAligned ? inset : max(inset, proxy.size.width - inset)
            let step = side + 10
            let base = ui.corner.topAligned ? inset + step * (ui.searchVisible ? 2 : 1) : max(inset, proxy.size.height - inset)
            let bottomTool = base - (ui.searchVisible ? step : 0)
            ZStack(alignment: .topLeading) {
                if !isExpanded {
                    tool("arrow.up.to.line", "回到顶部", side: side) {
                        appStore.pageActions.toTop(in: appStore.hero.host?.window)
                    }.position(x: x, y: bottomTool - step)
                    tool("arrow.clockwise", "刷新当前页面", side: side,
                         busy: appStore.pageActions.refreshingID != nil) {
                        appStore.pageActions.toTop(in: appStore.hero.host?.window)
                        appStore.pageActions.refresh()
                    }.position(x: x, y: bottomTool)
                }
                if isExpanded {
                    // Crossfade the native material with the unfiltered view.
                    // Dimming stays independent, even with blur turned off.
                    Color.black.opacity(scheme == .dark ? 0.43 : 0.30)
                        .background { Rectangle().fill(.ultraThinMaterial).opacity(ui.blur) }
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onHover { if $0 { appStore.endCardHover() } }
                        .onTapGesture { collapse() }
                        .transition(.opacity)
                    dropdownPanel
                        .frame(width: width)
                        .offset(x: midX - width / 2, y: 76)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                }
                GlassEffectContainer(spacing: 8) {
                    ZStack(alignment: .topLeading) {
                        HStack(spacing: 10) {
                            Button {
                                if isExpanded { isInputFocused = true } else { expand() }
                            } label: {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: isExpanded ? 17 : side * 0.36, weight: .semibold))
                                    .foregroundStyle(isExpanded ? BiliTheme.pink : ui.actionColor)
                                    .frame(width: isExpanded ? 24 : side, height: isExpanded ? 48 : side)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .focusable(false)
                            .accessibilityLabel("搜索")
                            .help("搜索 (⌘K)")
                            if isExpanded {
                                TextField("搜索视频、BV 号、UP 主、番剧或直播", text: $query)
                                    .textFieldStyle(.plain)
                                    .focusEffectDisabled()
                                    .focused($isInputFocused)
                                    .onSubmit { submit(query) }
                                    .onAppear { isInputFocused = true }
                                    .transition(.opacity)
                                if !query.isEmpty {
                                    Button { query = ""; isInputFocused = true } label: {
                                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.horizontal, isExpanded ? 16 : 0)
                        .frame(width: isExpanded ? width : side, height: isExpanded ? 48 : side)
                        .background {
                            // Keep a single material and animate the pigment
                            // with the same geometry transaction as the field.
                            Capsule().fill(ui.accent.color)
                                .opacity(!isExpanded && ui.actionStyle == .tinted ? 0.96 : 0)
                            Capsule().fill(BiliTheme.groupedBackground).opacity(isExpanded ? 0.56 : 0)
                        }
                        .clipShape(Capsule())
                        .glassEffect(.regular, in: Capsule())
                        .glassEffectID("searchMorph", in: searchGlassNS)
                        .shadow(color: floatingShadow.opacity(isExpanded ? 0 : 1), radius: 7, y: 3)
                        .modifier(FloatingButtonHover(symbol: "magnifyingglass", disabled: isExpanded || !ui.searchVisible))
                        .position(x: isExpanded ? midX : x, y: isExpanded ? 40 : base)
                        .opacity(isExpanded ? 1 : (ui.searchVisible ? ui.actionOpacity : 0))
                        .allowsHitTesting(ui.searchVisible || isExpanded)
                        .accessibilityHidden(!ui.searchVisible && !isExpanded)
                        if isExpanded {
                            Button(action: collapse) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 13, weight: .bold))
                                    .frame(width: 42, height: 42).contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .glassEffect(.regular.interactive(), in: Circle())
                            .glassEffectID("searchClose", in: searchGlassNS)
                            .keyboardShortcut(.escape, modifiers: [])
                            .position(x: midX + width / 2 + 34, y: 40)
                            .transition(.opacity)
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .task(id: isExpanded) {
            if isExpanded && hotItems.isEmpty {
                hotItems = (try? await appStore.searchService.fetchHotSearch()) ?? []
            }
        }
        .task(id: isExpanded ? query : "") {
            let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isExpanded, !text.isEmpty else { suggestions = []; return }
            do {
                try await Task.sleep(for: .milliseconds(150))
                let values = try await appStore.searchService.fetchSuggestions(term: text)
                if !Task.isCancelled { suggestions = values }
            } catch {
                if !Task.isCancelled { suggestions = [] }
            }
        }
    }

    private var floatingShadow: Color { .black.opacity(scheme == .dark ? 0.36 : 0.16) }

    private func tool(_ symbol: String, _ label: String, side: CGFloat, busy: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                if busy { ProgressView().controlSize(.small) }
                else { Image(systemName: symbol).font(.system(size: side * 0.36, weight: .semibold)) }
            }
            .foregroundStyle(ui.actionColor)
            .frame(width: side, height: side)
            .contentShape(Circle())
        }
        .disabled(busy)
        .buttonStyle(.plain)
        .focusable(false)
        .glassEffect(ui.actionGlass.interactive(), in: Circle())
        .shadow(color: floatingShadow, radius: 7, y: 3)
        .opacity(ui.actionOpacity)
        .modifier(FloatingButtonHover(symbol: symbol, disabled: busy))
        .accessibilityLabel(label)
        .help(label)
    }

    private var dropdownPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("搜索联想")
                        .biliFont(.caption.bold())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)

                    ForEach(suggestions.prefix(7), id: \.self) { tip in
                        Button {
                            submit(tip)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .biliFont(.caption)
                                    .foregroundStyle(BiliTheme.pink)
                                Text(tip)
                                    .biliFont(.subheadline)
                                    .foregroundStyle(.primary)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                if !appStore.searchHistory.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("最近搜索")
                                .biliFont(.caption.bold())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("清空") {
                                appStore.clearSearchHistory()
                            }
                            .biliFont(.caption2)
                            .foregroundStyle(BiliTheme.pink)
                            .buttonStyle(.plain)
                        }

                        FlowLayout(spacing: 6) {
                            ForEach(appStore.searchHistory.prefix(8), id: \.self) { item in
                                Button {
                                    submit(item)
                                } label: {
                                    Text(item)
                                        .biliFont(.caption)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                }
                                .buttonStyle(BiliPillChipStyle(isSelected: false))
                            }
                        }
                    }
                }

                if !hotItems.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Bilibili 热搜", systemImage: "flame.fill")
                            .biliFont(.caption.bold())
                            .foregroundStyle(BiliTheme.pink)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                            ForEach(hotItems.prefix(10)) { item in
                                Button {
                                    submit(item.keyword)
                                } label: {
                                    HStack(spacing: 6) {
                                        Text("\(item.position)")
                                            .biliFont(.caption2.bold().monospacedDigit())
                                            .foregroundStyle(item.position <= 3 ? BiliTheme.pink : .secondary)
                                            .frame(width: 18)
                                        Text(item.showName)
                                            .biliFont(.caption)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(.vertical, 4)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .glassEffect(.regular.tint(BiliTheme.groupedBackground.opacity(0.38)), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func expand() {
        guard appStore.hero.phase == .idle || appStore.hero.phase == .expanded else { return }
        appStore.endCardHover()
        withAnimation(BiliMotion.curve(reduceMotion ? nil : .spring(duration: 0.46, bounce: 0.045))) {
            appStore.searchPresented = true
        }
    }

    private func collapse() {
        isInputFocused = false
        withAnimation(BiliMotion.curve(reduceMotion ? nil : .spring(duration: 0.38, bounce: 0.02))) {
            appStore.searchPresented = false
        }
    }

    private func submit(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        appStore.addSearchHistory(trimmed)
        collapse()
        onCommitSearch(trimmed)
    }
}

private struct FloatingButtonHover: ViewModifier {
    @Environment(AppStore.self) private var store
    let symbol: String
    let disabled: Bool
    @State private var inside = false

    func body(content: Content) -> some View {
        let expanded = inside && !disabled && BiliMotion.enabled
        content
            .scaleEffect(expanded ? 1.105 : 1)
            .animation(BiliMotion.curve(.interactiveSpring(response: 0.23, dampingFraction: 0.83,
                                                          blendDuration: 0.08)), value: expanded)
            .onHover { inside = $0 }
            .onChange(of: inside) { _, hovered in store.hoverFloatingControl(symbol, inside: hovered) }
#if BILI_TEST
            .onAppear { ExperienceCheck.hoverControls[symbol] = $inside }
#endif
            .onDisappear {
                store.hoverFloatingControl(symbol, inside: false)
                inside = false
            }
    }
}
