import AppKit
import BiliCore
import SwiftUI

enum ClientAccent: String, CaseIterable, Identifiable {
    case sakura = "哔哩粉", blue = "晴空蓝", violet = "紫罗兰", mint = "薄荷绿", orange = "橘子橙", system = "系统强调色"
    var id: Self { self }
    var color: Color {
        switch self {
        case .sakura: Color(.sRGB, red: 251 / 255, green: 114 / 255, blue: 153 / 255)
        case .blue: Color(.sRGB, red: 0.02, green: 0.60, blue: 0.89)
        case .violet: Color(.sRGB, red: 0.62, green: 0.42, blue: 0.98)
        case .mint: Color(.sRGB, red: 0.07, green: 0.67, blue: 0.53)
        case .orange: Color(.sRGB, red: 0.99, green: 0.50, blue: 0.16)
        case .system: Color(nsColor: .controlAccentColor)
        }
    }
}

enum VideoWindowAppearance: String, CaseIterable, Identifiable {
    case match = "跟随主窗口", dark = "深色", light = "浅色"
    var id: Self { self }
    func resolve(_ main: ColorScheme?) -> ColorScheme? {
        switch self {
        case .match: main
        case .dark: .dark
        case .light: .light
        }
    }
}

enum HomeSearchPlacement: String, CaseIterable, Identifiable {
    case trailing = "靠右", centered = "居中长栏"
    var id: Self { self }
}

enum ActionStyle: String, CaseIterable, Identifiable {
    case clear = "通透", tinted = "主题色"
    var id: Self { self }
}

enum FloatingMaterial: String, CaseIterable, Identifiable {
    case regular = "常规", clear = "清晰"
    var id: Self { self }
    var glass: Glass { self == .regular ? .regular : .clear }
}

enum TimelineMode: String, CaseIterable, Identifiable {
    case controls = "播放条", picture = "画面内"
    var id: Self { self }
}

enum CardPlayShape: String, CaseIterable, Identifiable {
    case play = "播放键", television = "小电视"
    var id: Self { self }
}

enum CardPlayTint: String, CaseIterable, Identifiable {
    case colorless = "无色", pink = "哔哩粉"
    var id: Self { self }
}

enum ActionCorner: String, CaseIterable, Identifiable {
    case right = "右下", left = "左下", upperRight = "右上", upperLeft = "左上"
    var id: Self { self }
    var leftAligned: Bool { self == .left || self == .upperLeft }
    var topAligned: Bool { self == .upperLeft || self == .upperRight }
}

/// Shared between native Settings, the main window and all AppKit hosting roots.
/// Observing individual properties avoids invalidating the feed as sliders move.
@MainActor @Observable
final class InterfacePreferences {
    static let shared = InterfacePreferences()
    static let defaultPreview = 1.15
    static let defaultIcons = 1.05
    static let defaultReading = 1.10
    var haptics: Bool { didSet { defaults.set(haptics, forKey: "ui.haptics") } }
    var floatingMaterial: FloatingMaterial { didSet { defaults.set(floatingMaterial.rawValue, forKey: "ui.floatingMaterial") } }
    var subtitlesOn: Bool { didSet { defaults.set(subtitlesOn, forKey: "ui.subtitlesOn") } }
    var filterWords: [String] { didSet { defaults.set(filterWords, forKey: "ui.filterWords") } }
    var filterEnabled: Bool { didSet { defaults.set(filterEnabled, forKey: "ui.filterEnabled") } }
    var hidePromotion: Bool { didSet { defaults.set(hidePromotion, forKey: "ui.hidePromotion") } }
    var screeningsEnabled: Bool { didSet { defaults.set(screeningsEnabled, forKey: "ui.screenings") } }
    var recommendations: RecommendationFilter {
        RecommendationFilter(words: filterEnabled ? filterWords : [], excludePromotion: hidePromotion)
    }
    @ObservationIgnored private let defaults: UserDefaults
    var homeSearch: HomeSearchPlacement { didSet { defaults.set(homeSearch.rawValue, forKey: "ui.homeSearch") } }
    var transportShape: CardPlayShape { didSet { defaults.set(transportShape.rawValue, forKey: "ui.transportShape") } }
    var timelineMode: TimelineMode { didSet { defaults.set(timelineMode.rawValue, forKey: "ui.timelineMode") } }
    var actionStyle: ActionStyle { didSet { defaults.set(actionStyle.rawValue, forKey: "ui.actionStyle") } }
    var showShortcuts: Bool { didSet { defaults.set(showShortcuts, forKey: "ui.showShortcuts") } }
    var previewScale: Double { didSet { defaults.set(previewScale, forKey: "ui.previewScale") } }
    var previewIconScale: Double { didSet { defaults.set(previewIconScale, forKey: "ui.previewIconScale") } }
    var headingScale: Double { didSet { defaults.set(headingScale, forKey: "ui.headingScale") } }
    var videoScale: Double { didSet { defaults.set(videoScale, forKey: "ui.videoScale") } }
    var commentScale: Double { didSet { defaults.set(commentScale, forKey: "ui.commentScale") } }
    var introScale: Double { didSet { defaults.set(introScale, forKey: "ui.introScale") } }
    var videoAppearance: VideoWindowAppearance { didSet { defaults.set(videoAppearance.rawValue, forKey: "ui.videoAppearance") } }
    var playShape: CardPlayShape { didSet { defaults.set(playShape.rawValue, forKey: "ui.playShape") } }
    var playTint: CardPlayTint { didSet { defaults.set(playTint.rawValue, forKey: "ui.playTint") } }
    var actionOpacity: Double { didSet { defaults.set(actionOpacity, forKey: "ui.actionOpacity") } }
    var actionColor: Color { actionStyle == .tinted ? .white : accent.color }
    var accent: ClientAccent { didSet { defaults.set(accent.rawValue, forKey: "ui.accent") } }
    var corner: ActionCorner { didSet { defaults.set(corner.rawValue, forKey: "ui.corner") } }
    var searchVisible: Bool { didSet { defaults.set(searchVisible, forKey: "ui.search") } }
    var buttonSize: Double { didSet { defaults.set(buttonSize, forKey: "ui.size") } }
    var blur: Double { didSet { defaults.set(blur, forKey: "ui.blur") } }
    var animate: Bool { didSet { defaults.set(animate, forKey: "ui.animate") } }
    var fontScale: Double { didSet { defaults.set(fontScale, forKey: "ui.fontScale") } }
    var speed: Double { didSet { defaults.set(speed, forKey: "ui.speed") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        haptics = defaults.object(forKey: "ui.haptics") as? Bool ?? true
        floatingMaterial = FloatingMaterial(rawValue: defaults.string(forKey: "ui.floatingMaterial") ?? "") ?? .regular
        subtitlesOn = defaults.object(forKey: "ui.subtitlesOn") as? Bool ?? true
        filterWords = defaults.stringArray(forKey: "ui.filterWords") ?? []
        filterEnabled = defaults.bool(forKey: "ui.filterEnabled")
        hidePromotion = defaults.bool(forKey: "ui.hidePromotion")
        screeningsEnabled = defaults.bool(forKey: "ui.screenings")
        homeSearch = HomeSearchPlacement(rawValue: defaults.string(forKey: "ui.homeSearch") ?? "") ?? .trailing
        transportShape = CardPlayShape(rawValue: defaults.string(forKey: "ui.transportShape") ?? "") ?? .play
        timelineMode = TimelineMode(rawValue: defaults.string(forKey: "ui.timelineMode") ?? "") ?? .controls
        actionStyle = ActionStyle(rawValue: defaults.string(forKey: "ui.actionStyle") ?? "") ?? .clear
        showShortcuts = defaults.object(forKey: "ui.showShortcuts") as? Bool ?? true
        previewScale = min(1.30, max(0.85, defaults.object(forKey: "ui.previewScale") as? Double ?? Self.defaultPreview))
        previewIconScale = min(1.30, max(0.85, defaults.object(forKey: "ui.previewIconScale") as? Double ?? Self.defaultIcons))
        headingScale = min(1.30, max(0.85, defaults.object(forKey: "ui.headingScale") as? Double ?? 1))
        videoScale = min(1.30, max(0.85, defaults.object(forKey: "ui.videoScale") as? Double ?? 1))
        commentScale = min(1.30, max(0.85, defaults.object(forKey: "ui.commentScale") as? Double ?? Self.defaultReading))
        introScale = min(1.30, max(0.85, defaults.object(forKey: "ui.introScale") as? Double ?? Self.defaultReading))

        videoAppearance = VideoWindowAppearance(rawValue: defaults.string(forKey: "ui.videoAppearance") ?? "") ?? .match
        playShape = CardPlayShape(rawValue: defaults.string(forKey: "ui.playShape") ?? "") ?? .television
        playTint = CardPlayTint(rawValue: defaults.string(forKey: "ui.playTint") ?? "") ?? .colorless
        actionOpacity = min(1, max(0.15, defaults.object(forKey: "ui.actionOpacity") as? Double ?? 1))
        accent = ClientAccent(rawValue: defaults.string(forKey: "ui.accent") ?? "") ?? .sakura
        corner = ActionCorner(rawValue: defaults.string(forKey: "ui.corner") ?? "") ?? .right
        searchVisible = defaults.object(forKey: "ui.search") as? Bool ?? true
        buttonSize = min(64, max(36, defaults.object(forKey: "ui.size") as? Double ?? 48))
        blur = min(1, max(0, defaults.object(forKey: "ui.blur") as? Double ?? 1))
        animate = defaults.object(forKey: "ui.animate") as? Bool ?? true
        fontScale = min(1.3, max(0.9, defaults.object(forKey: "ui.fontScale") as? Double ?? 1))
        speed = min(2, max(0.5, defaults.object(forKey: "ui.speed") as? Double ?? 1))
    }

    func restoreDefaults() {
        homeSearch = .trailing
        transportShape = .play
        timelineMode = .controls
        actionStyle = .clear
        floatingMaterial = .regular
        haptics = true
        showShortcuts = true
        previewScale = Self.defaultPreview
        previewIconScale = Self.defaultIcons
        headingScale = 1
        videoScale = 1
        commentScale = Self.defaultReading
        introScale = Self.defaultReading
        videoAppearance = .match
        playShape = .television
        playTint = .colorless
        actionOpacity = 1
        accent = .sakura
        corner = .right
        buttonSize = 48
        searchVisible = true
        blur = 1
        fontScale = 1
        animate = true
        speed = 1
    }
}

@MainActor enum BiliMotion {
    static var enabled: Bool {
        InterfacePreferences.shared.animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    // Local to loading content. Avoid implicit animations of the window
    // geometry, transport state or the playback clock on a network update.
    static let posterFade = 0.18
    static var section: Animation? { curve(.spring(duration: 0.34, bounce: 0.105)) }
    static var arrival: Animation? { curve(.easeInOut(duration: 0.28)) }
    static var speed: Double { InterfacePreferences.shared.speed }
    static func duration(_ seconds: Double) -> Double { enabled ? seconds / speed : 0 }
    static func curve(_ animation: Animation?) -> Animation? {
        enabled ? animation?.speed(speed) : nil
    }
}

extension View {
    /// Scale text using the macOS semantic font, retaining its design and weight.
    @MainActor func biliFont(_ font: Font) -> some View {
        self.font(font.scaled(by: InterfacePreferences.shared.fontScale))
    }
}

extension View {
    @MainActor func sectionFont(_ font: Font, _ scale: KeyPath<InterfacePreferences, Double>) -> some View {
        let ui = InterfacePreferences.shared
        return self.font(font.scaled(by: min(1.56, max(0.78, ui.fontScale * ui[keyPath: scale]))))
    }
}

extension View {
    @MainActor func introFont(_ font: Font) -> some View { sectionFont(font, \.introScale) }
    @MainActor func commentFont(_ font: Font) -> some View { sectionFont(font, \.commentScale) }
    @MainActor func videoFont(_ font: Font) -> some View { sectionFont(font, \.videoScale) }
    @MainActor func previewFont(_ font: Font) -> some View { sectionFont(font, \.previewScale) }
    @MainActor func headingFont(_ font: Font) -> some View { sectionFont(font, \.headingScale) }
}
