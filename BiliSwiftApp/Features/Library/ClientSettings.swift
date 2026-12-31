import SwiftUI
import BiliCore

struct ClientSettings: View {
    @Environment(AppStore.self) private var store
    @AppStorage("BiliSwift.seekPreviews") private var previews = true
    @State private var cleared = false
    @State private var selectedTab = "general"

    init(initialTab: String = "general") {
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        @Bindable var ui = InterfacePreferences.shared
        @Bindable var app = store
        @Bindable var bullets = store.danmakuSettings
        TabView(selection: $selectedTab) {
            Tab("通用", systemImage: "gearshape", value: "general") {
                Form {
                    Picker("外观", selection: $app.appearance) {
                        Text("跟随系统").tag("system")
                        Text("浅色").tag("light")
                        Text("深色").tag("dark")
                    }.pickerStyle(.segmented)
                    Picker("视频窗口", selection: $ui.videoAppearance) {
                        ForEach(VideoWindowAppearance.allCases) { value in
                            Text(value.rawValue).tag(value)
                        }
                    }.pickerStyle(.segmented)
                    HStack {
                        Text("字体大小")
                        SteppedSlider(value: $ui.fontScale, in: 0.9...1.3, step: 0.05)
                            .accessibilityLabel("字体大小")
                        Text(ui.fontScale, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit().frame(minWidth: 42)
                        Button("默认") { ui.fontScale = 1 }.disabled(abs(ui.fontScale - 1) < 0.001)
                    }
                    Text("全局字号 · 可在「文字」中单独调整各区域").biliFont(.body)
                    Section("播放偏好") {
                        Picker("首选画质", selection: $app.defaultQuality) {
                            ForEach(VideoQuality.allCases) { quality in
                                Text(quality.label).tag(quality)
                            }
                        }
                        Toggle("优先播放 DASH 高清流", isOn: $app.preferDASHPlayback)
                        Toggle("在进度条上预览画面", isOn: $previews)
                        Toggle("触控板反馈", isOn: $ui.haptics)
                            .help("拖动进度条或分档滑块时，在受支持的触控板上提供轻触反馈")
                        Toggle("默认开启字幕", isOn: $ui.subtitlesOn)
                        Text("有可用字幕时默认使用第一条。播放中仍可单独选择语言或关闭。")
                            .biliFont(.caption).foregroundStyle(.secondary)
                        Text("画质和协议偏好对下次播放生效。可选画质取决于视频源和账号权限。")
                            .biliFont(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("清理图片缓存") {
                            Task {
                                BiliDecodedImageStore.shared.clear()
                                await BiliImageCache.shared.clear()
                                cleared = true
                            }
                        }
                        if cleared { Label("已清理", systemImage: "checkmark").foregroundStyle(.secondary) }
                    }
                }
            }
            Tab("界面", systemImage: "paintpalette", value: "interface") {
                Form {
                    Picker("主题色", selection: $ui.accent) {
                        ForEach(ClientAccent.allCases) { accent in
                            Label { Text(accent.rawValue) } icon: {
                                Image(systemName: "circle.fill").foregroundStyle(accent.color)
                            }.tag(accent)
                        }
                    }
                    AccentPreview()
                    Section("首页搜索栏") {
                        HStack(spacing: 14) {
                            ForEach(HomeSearchPlacement.allCases) { placement in
                                let selected = placement == ui.homeSearch
                                Button { ui.homeSearch = placement } label: {
                                    VStack {
                                        HStack(spacing: 8) {
                                            MiniTelevision().frame(width: 16,height: 16).foregroundStyle(ui.accent.color)
                                            Spacer(minLength: 0)
                                            HStack {
                                                Image(systemName: "magnifyingglass")
                                                Spacer(minLength: 0)
                                            }
                                            .padding(.horizontal, 8).frame(width: placement == .centered ? 124 : 76, height: 23)
                                            .background(.thinMaterial, in: Capsule())
                                            if placement == .centered { Spacer(minLength: 0) }
                                        }
                                        .padding(10)
                                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? ui.accent.color : .clear, lineWidth: 2))
                                        Label(placement.rawValue, systemImage: selected ? "checkmark.circle.fill" : "circle")
                                    }
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    Section("悬浮按钮") {
                        Toggle("显示搜索按钮", isOn: $ui.searchVisible)
                        ButtonPresets()
                        Picker("按钮玻璃材质", selection: $ui.floatingMaterial) {
                            ForEach(FloatingMaterial.allCases) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented)
                        Text("材质只作用于三颗悬浮按钮。下方的搜索背景模糊单独调整。")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Text("不透明度").frame(width: 125, alignment: .leading)
                            SteppedSlider(value: $ui.actionOpacity, in: 0.15...1, step: 0.05).accessibilityLabel("悬浮按钮不透明度")
                            Text(ui.actionOpacity, format: .percent.precision(.fractionLength(0)))
                                .monospacedDigit().frame(width: 50)
                        }
                        Picker("位置", selection: $ui.corner) {
                            ForEach(ActionCorner.allCases) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented)
                        HStack {
                            Text("按钮大小").frame(width: 125, alignment: .leading)
                            SteppedSlider(value: $ui.buttonSize, in: 36...64, step: 2)
                                .accessibilityLabel("按钮大小")
                            Text("\(Int(ui.buttonSize)) pt").monospacedDigit().frame(width: 50)
                        }
                        HStack {
                            Text("搜索背景模糊").frame(width: 125, alignment: .leading)
                            SteppedSlider(value: $ui.blur, in: 0...1, step: 0.05)
                                .accessibilityLabel("搜索背景模糊")
                            Text(ui.blur, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(width: 50)
                        }
                        Text("隐藏搜索按钮后仍可按 ⌘K 搜索。刷新和回到顶部会跟随位置与大小。")
                            .biliFont(.caption).foregroundStyle(.secondary)
                    }
                    Section("动画") {
                        Toggle("显示动画", isOn: $ui.animate)
                        HStack {
                            Text("动画速率").frame(width: 125, alignment: .leading)
                            SteppedSlider(value: $ui.speed, in: 0.5...2, step: 0.1).accessibilityLabel("动画速率")
                            Text(String(format: "%.1f×", ui.speed)).monospacedDigit().frame(width: 50)
                        }.disabled(!ui.animate)
                        Text("只调整应用界面动效，系统空间切换、视频和弹幕保留各自的节奏。")
                            .biliFont(.caption).foregroundStyle(.secondary)
                    }
                    Button("恢复界面默认值") { ui.restoreDefaults() }
                }
            }
            Tab("播放", systemImage: "play.rectangle", value: "player") { TransportSettings() }
            Tab("文字", systemImage: "textformat.size", value: "fonts") { FontSettings() }
            Tab("侧栏", systemImage: "sidebar.left", value: "sidebar") { SidebarEditor(layout: SidebarLayout.shared) }
            Tab("内容", systemImage: "line.3.horizontal.decrease.circle", value: "content") { ContentSettings() }
            Tab("弹幕", systemImage: "text.bubble", value: "danmaku") {
                Form {
                    Toggle("显示弹幕", isOn: $bullets.isEnabled)
                    Section {
                        Slider(value: $bullets.opacity, in: 0.2...1) { Text("不透明度") }
                        Slider(value: $bullets.fontScale, in: 0.7...1.5) { Text("字号") }
                        Slider(value: $bullets.speedMultiplier, in: 0.6...1.6) { Text("速度") }
                        Slider(value: $bullets.displayAreaFraction, in: 0.25...1) { Text("显示区域") }
                        Toggle("滚动", isOn: $bullets.showScrolling)
                        Toggle("顶部固定", isOn: $bullets.showTop)
                        Toggle("底部固定", isOn: $bullets.showBottom)
                    }.disabled(!bullets.isEnabled)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 608, height: 632)
    }
}

private struct AccentPreview: View {
    let ui = InterfacePreferences.shared
    var body: some View {
        HStack(spacing: 12) {
            ForEach(ClientAccent.allCases) { accent in
                Button { ui.accent = accent } label: {
                    Image(systemName: accent == ui.accent ? "checkmark.circle.fill" : "circle.fill")
                        .font(.title).foregroundStyle(accent.color)
                }.buttonStyle(.plain).help(accent.rawValue)
            }
            Spacer()
            Label("当前主题", systemImage: "heart.fill").foregroundStyle(ui.accent.color)
        }
    }
}

private struct ButtonPresets: View {
    let ui = InterfacePreferences.shared
    var body: some View {
        HStack(spacing: 12) {
            ForEach(ActionStyle.allCases) { option in
                let align: Alignment = ui.corner.leftAligned
                    ? (ui.corner.topAligned ? .topLeading : .bottomLeading)
                    : (ui.corner.topAligned ? .topTrailing : .bottomTrailing)
                let selected = ui.actionStyle == option
                Button { ui.actionStyle = option } label: {
                    VStack(spacing: 6) {
                        ZStack(alignment: align) {
                            RoundedRectangle(cornerRadius: 13)
                                .fill(.linearGradient(colors: [.indigo.opacity(0.26),.cyan.opacity(0.17),.pink.opacity(0.16)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                            HStack(spacing: 4) {
                                ForEach(0..<4) { _ in
                                    RoundedRectangle(cornerRadius: 5).fill(.indigo.opacity(0.16))
                                }
                            }.padding(8).allowsHitTesting(false)
                            VStack(spacing: 3) {
                                ForEach(ui.searchVisible ? ["arrow.up", "arrow.clockwise", "magnifyingglass"] : ["arrow.up","arrow.clockwise"], id: \.self) { icon in
                                    let side = ui.buttonSize * 0.49
                                    Image(systemName: icon).font(.system(size: side * 0.42, weight: .semibold))
                                        .foregroundStyle(option == .clear ? ui.accent.color : .white)
                                        .frame(width: side, height: side)
                                        .modifier(FloatingGlass(style: option))
                                }
                            }.opacity(ui.actionOpacity).padding(8)
                        }.frame(height: 118)
                        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(selected ? ui.accent.color : .clear, lineWidth: 2))
                        Label(option.rawValue, systemImage: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? ui.accent.color : .secondary)
                    }
                }.buttonStyle(.plain)
            }
        }
        .animation(BiliMotion.arrival, value: ui.corner)
        .animation(BiliMotion.arrival, value: ui.actionStyle)
    }
}

private struct TransportSettings: View {
    @Bindable var ui = InterfacePreferences.shared
    var body: some View {
        Form {
            Section("播放与暂停") {
                picker("画面与卡片提示", $ui.playShape, glass: true)
                Picker("提示颜色", selection: $ui.playTint) {
                    ForEach(CardPlayTint.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                picker("播放条按钮", $ui.transportShape, glass: false)
            }
            Section("播放进度") {
                HStack(spacing: 14) {
                    ForEach(TimelineMode.allCases) { mode in
                        Button { ui.timelineMode = mode } label: {
                            VStack {
                                VStack(spacing: 6) {
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(.linearGradient(colors: [.indigo, .cyan.opacity(0.4), .black], startPoint: .topLeading, endPoint: .bottom))
                                        .frame(height: 79).overlay(alignment: .bottom) {
                                            if mode == .picture { sampleTrack.padding(9) }
                                        }
                                    VStack(spacing: 5) {
                                        if mode == .controls { sampleTrack }
                                        HStack {
                                            Image(systemName: "play.fill")
                                            Spacer()
                                            Image(systemName: "speaker.wave.2.fill")
                                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                        }.font(.caption)
                                    }.padding(8).glassEffect(.regular, in: RoundedRectangle(cornerRadius: 11))
                                }
                                .padding(7)
                                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(ui.timelineMode == mode ? ui.accent.color : .clear, lineWidth: 2))
                                Label(mode.rawValue, systemImage: ui.timelineMode == mode ? "checkmark.circle.fill" : "circle")
                            }.frame(maxWidth: .infinity)
                        }.buttonStyle(.plain)
                    }
                }
                Text(ui.timelineMode == .picture ? "鼠标移到视频下缘时显示进度，拖动或点按可定位。" : "进度始终显示在画面下方的播放条中。")
                    .foregroundStyle(.secondary)
            }
        }
    }
    private var sampleTrack: some View {
        Capsule().fill(.secondary.opacity(0.5)).frame(height: 4).overlay(alignment: .leading) {
            Capsule().fill(ui.accent.color).frame(width: 74)
        }
    }
    private func picker(_ name: String, _ binding: Binding<CardPlayShape>, glass: Bool) -> some View {
        HStack(spacing: 16) {
            HStack(spacing: 10) {
                ForEach([false,true], id: \.self) { pause in
                    if binding.wrappedValue == .television {
                        MiniTelevision(pause: pause, glass: glass ? ui.playTint : nil)
                            .frame(width: 31, height: 30)
                    } else {
                        Image(systemName: pause ? "pause.fill" : "play.fill")
                            .frame(width: 30, height: 30)
                            .glassEffect(.regular.tint(glass ? ui.playTint.glassTint(false) : .clear), in: Circle())
                    }
                }
            }.padding(10).background {
                RoundedRectangle(cornerRadius: 12).fill(.linearGradient(colors: glass ?
                    [Color.indigo, Color.black.opacity(0.87)] : [.indigo.opacity(0.18), .blue.opacity(0.1)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            Picker(name, selection: binding) {
                ForEach(CardPlayShape.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
        }
    }
}

private struct FontSettings: View {
    @Bindable var ui = InterfacePreferences.shared
    var body: some View {
        Form {
            Section("在全局字号基础上调整") {
                scale("顶栏", $ui.headingScale, .title3.bold())
                scale("播放器", $ui.videoScale, .body)
                scale("简介", $ui.introScale, .subheadline, defaultValue: InterfacePreferences.defaultReading)
                scale("评论", $ui.commentScale, .body, defaultValue: InterfacePreferences.defaultReading)
            }
            Section("视频预览") {
                scale("预览文字", $ui.previewScale, .subheadline, defaultValue: InterfacePreferences.defaultPreview)
                scale("预览图标", $ui.previewIconScale, .body, defaultValue: InterfacePreferences.defaultIcons)
                HStack {
                    CardPlayBadge(pressed: false).frame(width: 72, height: 62)
                        .background(.linearGradient(colors: [.indigo,.black], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading) {
                        Text("视频标题预览").previewFont(.subheadline.bold())
                        Label("稍后再看", systemImage: "clock").previewFont(.caption)
                    }
                }
            }
        }
    }

    private func scale(_ label: String, _ value: Binding<Double>, _ font: Font, defaultValue: Double = 1) -> some View {
        HStack {
            Text(label).font(font.scaled(by: min(1.56, value.wrappedValue * ui.fontScale)))
                .frame(width: 132, alignment: .leading)
            SteppedSlider(value: value, in: 0.85...1.30, step: 0.05).accessibilityLabel(label)
            Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit().frame(width: 48)
            Button("默认") { value.wrappedValue = defaultValue }.disabled(abs(value.wrappedValue - defaultValue) < 0.001)
        }
    }
}

private struct ContentSettings: View {
    @Bindable private var ui = InterfacePreferences.shared
    @State private var word = ""
    private var trimmed: String { word.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canAdd: Bool {
        !trimmed.isEmpty && !ui.filterWords.contains { $0.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }
    }
    private func add() {
        guard canAdd else { return }
        ui.filterWords.append(trimmed)
        ui.filterEnabled = true
        word = ""
    }

    var body: some View {
        Form {
            Section("首页和视频相关推荐") {
                Toggle("隐藏创作推广", isOn: $ui.hidePromotion)
                Toggle("使用屏蔽关键词", isOn: $ui.filterEnabled)
                HStack {
                    TextField("输入关键词，例如短剧", text: $word).onSubmit(add)
                    Button("添加", action: add).disabled(!canAdd)
                }
                ForEach(ui.filterWords, id: \.self) { value in
                    HStack {
                        Text(value)
                        Spacer()
                        Button("移除", systemImage: "minus.circle") { ui.filterWords.removeAll { $0 == value } }
                            .labelStyle(.iconOnly).buttonStyle(.borderless).help("移除“\(value)”")
                    }
                }
                Text("添加关键词会启用筛选，关闭后保留列表。匹配标题、分区和接口提供的标签。创作推广仅按明确的推广标记识别，不影响主动搜索和个人收藏。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("点映会") {
                Toggle("提醒新的官方点映活动", isOn: $ui.screeningsEnabled)
                Toggle("将点映会加入侧栏", isOn: Binding(
                    get: { !SidebarLayout.shared.hidden.contains(.screenings) },
                    set: { visible in
                        var draft = SidebarLayout.shared.draft
                        draft.show(.screenings, visible)
                        SidebarLayout.shared.apply(draft)
                    }
                )).disabled(SidebarLayout.shared.visible == [.screenings])
                Text("提醒与常驻入口可分别设置。首次同步不提醒旧活动。发现新活动时本次运行临时显示入口，播放结束后在首页展示海报。")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

private struct SteppedSlider: View {
    @Binding var value: Double
    let bounds: ClosedRange<Double>
    let step: Double
    @State private var drag = StepFeedback()

    init(value: Binding<Double>, in limits: ClosedRange<Double>, step: Double) {
        _value = value
        bounds = limits
        self.step = step
    }

    var body: some View {
        Slider(value: $value, in: bounds, step: step, onEditingChanged: { editing in
            if editing, NSEvent.pressedMouseButtons & 1 == 1 {
                drag.begin(value: value - bounds.lowerBound, step: step)
            } else { drag.end() }
        })
        .onChange(of: value) { _, next in
            drag.move(value: next - bounds.lowerBound, step: step)
        }
        .onDisappear { drag.end() }
    }
}
