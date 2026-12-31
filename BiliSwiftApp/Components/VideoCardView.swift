import AppKit
import BiliCore
import SwiftUI

/// Only the selected cell installs native anchors. AppKit converts through the
/// TabView's hosting views, scroll clip and toolbar in one coordinate system.
@MainActor @Observable
final class HeroCardSource {
    var hovered = false
    var tracking = false
    var lifted = false
    var launching = false
    @ObservationIgnored var representedID: String?
    @ObservationIgnored var mounted = false
    @ObservationIgnored weak var cover: NSView?

    // A small, local press acknowledgement, independent of SwiftUI's next
    // layout pass. The cover never changes its layout or its hit rectangle.
    func pressFeedback() {
        guard BiliMotion.enabled, let cover, let layer = cover.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = 11
        layer.cornerCurve = .continuous
        layer.backgroundColor = NSColor.black.cgColor
        layer.opacity = 0
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.18
        pulse.toValue = 0
        pulse.timingFunction = CAMediaTimingFunction(name: .easeOut)
        pulse.duration = BiliMotion.duration(0.22)
        layer.add(pulse, forKey: "cardPress")
        CATransaction.commit()
    }
}

struct HeroAnchor: NSViewRepresentable {
    final class Probe: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    let attach: (NSView) -> Void

    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        attach(view)
        return view
    }

    func updateNSView(_ view: Probe, context: Context) { attach(view) }
}

public struct VideoCardView: View, Equatable {
    @Environment(AppStore.self) private var appStore
    @Environment(\.openURL) private var openURL
    @State private var source = HeroCardSource()
    public let video: BiliVideoCard
    public let rankBadge: Int?

    public init(video: BiliVideoCard, rankBadge: Int? = nil) {
        self.video = video
        self.rankBadge = rankBadge
    }

    public nonisolated static func == (lhs: VideoCardView, rhs: VideoCardView) -> Bool {
        lhs.video == rhs.video && lhs.rankBadge == rhs.rankBadge
    }

    public var body: some View {
        let highlighted = source.hovered && !source.tracking
        let active = highlighted || source.launching
        let returning = source.tracking && appStore.hero.phase == .closing
        let badgesHidden = source.tracking && (source.lifted || source.launching)
        VStack(alignment: .leading, spacing: 9) {
            BiliAspectImage(url: video.coverURL, aspectRatio: 16 / 9, cornerRadius: 0, preset: .card)
                .overlay {
                    CardBadges(video: video, rankBadge: rankBadge)
                        .opacity(badgesHidden ? 0 : 1)
                        .animation(returning ? nil : BiliMotion.curve(.smooth(duration: 0.16)), value: badgesHidden)
                        .allowsHitTesting(false)
                }
                .overlay {
                    if active && !source.lifted {
                        CardPlayBadge(pressed: source.launching)
                            .scaleEffect(source.launching ? 0.86 : 1)
                            .allowsHitTesting(false)
                            .transition(.scale(scale: 0.78).combined(with: .opacity))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .scaleEffect(highlighted ? 1.028 : 1)
                .animation(BiliMotion.curve(.interactiveSpring(response: 0.26, dampingFraction: 0.9, blendDuration: 0.06)), value: highlighted)
                .overlay {
                    if source.tracking || source.hovered {
                        HeroAnchor {
                            $0.wantsLayer = true
                            source.representedID = video.id
                            source.cover = $0
                        }.allowsHitTesting(false)
                    }
                }
            CardCaption(video: video, isHovered: highlighted)
        }
        .padding(9)
        .background {
            RoundedRectangle(cornerRadius: 16)
                .fill(BiliTheme.cardBackground)
                .shadow(color: .black.opacity(highlighted ? 0.14 : 0), radius: highlighted ? 9 : 0, y: highlighted ? 5 : 0)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.primary.opacity(highlighted ? 0.17 : 0.07),
                              lineWidth: 0.8)
        }
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture { openHero() }
        .overlay(alignment: .topTrailing) {
            if highlighted, !video.bvid.isEmpty {
                SaveForLaterButton(video: video)
                    .padding(15)
                    .transition(.opacity.combined(with: .scale(scale: 0.82, anchor: .topTrailing)))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { openHero() }
        .animation(BiliMotion.curve(.smooth(duration: 0.18)), value: active)
        .animation(BiliMotion.curve(.easeOut(duration: 0.08)), value: source.launching)
        .opacity(source.lifted ? 0 : 1)
        .animation(BiliMotion.curve(.smooth(duration: 0.12)), value: source.lifted)
        .onHover(perform: hover)
        .onAppear {
            source.mounted = true
            source.representedID = video.id
            appStore.hero.reconnect(source, for: video, tab: appStore.selectedTab)
#if BILI_TEST
            ExperienceCheck.attach(source: source, video: video, hover: hover, open: openHero)
#endif
        }
        .onDisappear {
            source.mounted = false
            source.cover = nil
#if BILI_TEST
            ExperienceCheck.detach(source)
#endif
            hover(false)
        }
        .contextMenu {
            Button {
                openHero()
            } label: {
                Label("放大播放视频", systemImage: "play.circle.fill")
            }

            Button {
                Task { await appStore.toggleLater(video) }
            } label: {
                Label(appStore.laterIDs.contains(video.bvid) ? "移出稍后再看" : "加入稍后再看", systemImage: "clock")
            }

            if !video.bvid.isEmpty {
                Button {
                    copyToClipboard(video.bvid)
                    appStore.showToast("已复制 \(video.bvid)")
                } label: {
                    Label("复制 BV 号", systemImage: "doc.on.doc")
                }

                if let webURL = URL(string: "https://www.bilibili.com/video/\(video.bvid)") {
                    Button {
                        openURL(webURL)
                    } label: {
                        Label("在浏览器中打开", systemImage: "safari")
                    }
                }
            }
        }
    }

    private func hover(_ hovering: Bool) {
        appStore.hoverCard(source, video: video, inside: hovering)
    }

    private func openHero() {
        guard !appStore.searchPresented || appStore.showingScopedResults else { return }
        appStore.hero.open(video, from: source, rankBadge: rankBadge, appStore: appStore)
    }

    private func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

struct SaveForLaterButton: View {
    let video: BiliVideoCard
    private var bvid: String { video.bvid }
    @Environment(AppStore.self) private var store
    var body: some View {
        let saved = store.laterIDs.contains(bvid)
        let busy = store.savingLater.contains(bvid)
        let size = 30 * InterfacePreferences.shared.previewIconScale
        Button { Task { await store.toggleLater(video) } } label: {
            Image(systemName: saved ? "checkmark" : "clock")
                .font(.system(size: size * 0.51, weight: .semibold))
                .foregroundStyle(saved ? Color.white : Color.primary)
                .frame(width: size, height: size)
                .contentShape(Circle())
                .contentTransition(.opacity)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(saved ? BiliTheme.pink : .clear).interactive(), in: Circle())
        .disabled(busy)
        .help(saved ? "移出稍后再看" : "加入稍后再看")
        .accessibilityLabel(saved ? "移出稍后再看" : "加入稍后再看")
        .animation(BiliMotion.curve(.smooth(duration: 0.18)), value: saved)
    }
}

struct CardPlayBadge: View {
    let pressed: Bool
    private let ui = InterfacePreferences.shared

    var body: some View {
        Group {
            if ui.playShape == .television {
                MiniTelevision(glass: ui.playTint)
                    .frame(width: 42, height: 40)
            } else {
                Image(systemName: "play.fill").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white).offset(x: 1)
                    .frame(width: 42, height: 42)
                    .glassEffect(.regular.tint(ui.playTint.glassTint(pressed)), in: Circle())
            }
        }
        .scaleEffect(ui.previewIconScale)
        .shadow(color: .black.opacity(0.17), radius: 1.2, y: 0.5)
    }
}

extension CardPlayTint {
    var videoInk: Color { self == .pink ? ClientAccent.sakura.color : .white }
    func glassTint(_ pressed: Bool) -> Color {
        self == .pink ? ClientAccent.sakura.color.opacity(pressed ? 0.82 : 0.45) : .clear
    }
}

/// A filled, slightly curved TV cabinet. Even-odd fill leaves a real opening
/// for the movie to show through the play or pause glyph at any scale.
struct MiniTelevision: View {
    var pause = false
    var glass: CardPlayTint?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = Silhouette(pause: pause)
        let cutout = FillStyle(eoFill: true)
        Group {
            if let glass {
                if reduceTransparency {
                    shape.fill(glass.videoInk, style: cutout)
                } else {
                    // Glass follows the cabinet and both aerials. The additional
                    // even-odd clip keeps the glyph hollow on all backgrounds.
                    shape.fill(glass.videoInk.opacity(glass == .pink ? 0.25 : 0.18), style: cutout)
                        .glassEffect(.regular.tint(glass.videoInk.opacity(glass == .pink ? 0.78 : 0.60)), in: shape)
                        .clipShape(shape, style: cutout)
                }
            } else {
                // Dock and seek preview already provide their own glass.
                shape.fill(style: cutout)
            }
        }
        .aspectRatio(110/105, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private struct Silhouette: Shape {
        let pause: Bool
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: .init(x: 34, y: 15.5))
            p.addLine(to: .init(x: 29.2, y: 8.6))
            p.addCurve(to: .init(x: 38.2, y: 2.4), control1: .init(x: 25, y: 2), control2: .init(x: 34, y: -3))
            p.addLine(to: .init(x: 46.8, y: 14.8))
            p.addQuadCurve(to: .init(x: 63.2, y: 14.8), control: .init(x: 55, y: 14.4))
            p.addLine(to: .init(x: 71.8, y: 2.4))
            p.addCurve(to: .init(x: 80.8, y: 8.6), control1: .init(x: 76, y: -3), control2: .init(x: 85, y: 2))
            p.addLine(to: .init(x: 76, y: 15.5))
            p.addLine(to: .init(x: 89, y: 16.2))
            p.addCurve(to: .init(x: 108.2, y: 34.1), control1: .init(x: 100, y: 17), control2: .init(x: 107, y: 23))
            p.addQuadCurve(to: .init(x: 108.1, y: 84), control: .init(x: 111, y: 59))
            p.addCurve(to: .init(x: 90, y: 102), control1: .init(x: 107, y: 95), control2: .init(x: 101, y: 101))
            p.addQuadCurve(to: .init(x: 20, y: 102), control: .init(x: 55, y: 105))
            p.addCurve(to: .init(x: 1.9, y: 84), control1: .init(x: 9, y: 101), control2: .init(x: 3, y: 95))
            p.addQuadCurve(to: .init(x: 1.8, y: 34.1), control: .init(x: -1, y: 59))
            p.addCurve(to: .init(x: 21, y: 16.2), control1: .init(x: 3, y: 23), control2: .init(x: 10, y: 17))
            p.closeSubpath()
            if pause {
                for x in [36, 60] {
                    p.addRoundedRect(in: CGRect(x: x, y: 39, width: 14, height: 41),
                                     cornerSize: CGSize(width: 5, height: 5))
                }
            } else {
                p.move(to: .init(x: 38, y: 46))
                p.addCurve(to: .init(x: 48.3, y: 40.2), control1: .init(x: 38, y: 39), control2: .init(x: 43, y: 37))
                p.addLine(to: .init(x: 72.5, y: 54))
                p.addCurve(to: .init(x: 72.5, y: 65), control1: .init(x: 77, y: 56.6), control2: .init(x: 77, y: 62.4))
                p.addLine(to: .init(x: 48.3, y: 79.2))
                p.addCurve(to: .init(x: 38, y: 73), control1: .init(x: 43, y: 82.3), control2: .init(x: 38, y: 80))
                p.addQuadCurve(to: .init(x: 38, y: 46), control: .init(x: 37, y: 59.5))
                p.closeSubpath()
            }
            return p.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY)
                .scaledBy(x: rect.width / 110, y: rect.height / 105))
        }
    }
}


struct CardBadges: View {
    let video: BiliVideoCard
    let rankBadge: Int?

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
            LinearGradient(
                colors: [.clear, .black.opacity(0.68)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 34)
            .allowsHitTesting(false)

            HStack(spacing: 8) {
                if video.viewCount > 0 {
                    Label(BiliFormatters.compactCount(video.viewCount), systemImage: "play.rectangle")
                }
                if video.danmakuCount > 0 {
                    Label(BiliFormatters.compactCount(video.danmakuCount), systemImage: "text.bubble")
                }
                Spacer(minLength: 4)
                if video.duration > 0 {
                    Text(BiliFormatters.duration(video.duration))
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.48), in: Capsule())
                }
            }
            .previewFont(.caption2.weight(.medium))
            .foregroundStyle(.white)
            .labelStyle(CompactIconLabelStyle())
            .lineLimit(1)
            .minimumScaleFactor(0.80)
            .padding(.horizontal, 8)
            .padding(.bottom, 5)

        }
        .overlay(alignment: .topLeading) {
            if let rankBadge {
                Text("#\(rankBadge)")
                    .previewFont(.caption.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(rankColor(rankBadge), in: Capsule())
                    .padding(8)
            } else if let reason = video.rcmdReason, !reason.isEmpty {
                Text(reason)
                    .previewFont(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(BiliTheme.pink.opacity(0.92), in: Capsule())
                    .padding(8)
            }
        }
    }

    private func rankColor(_ rank: Int) -> Color {
        switch rank {
        case 1: return BiliTheme.pink
        case 2: return BiliTheme.deepPink
        case 3: return BiliTheme.gold
        default: return .black.opacity(0.65)
        }
    }

}

struct CardCaption: View {
    let video: BiliVideoCard
    let isHovered: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(video.title)
                .previewFont(.subheadline.weight(.medium))
                .foregroundStyle(isHovered ? BiliTheme.pink : .primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(minHeight: 36 * InterfacePreferences.shared.fontScale * InterfacePreferences.shared.previewScale, alignment: .topLeading)
                .help(video.title)

            HStack(spacing: 5) {
                Text("UP")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(BiliTheme.pink)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(BiliTheme.pink.opacity(0.55), lineWidth: 0.8))

                Text(video.ownerName)
                    .previewFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if video.pubDate > 0 {
                    Text(BiliFormatters.relativeDate(unixSeconds: video.pubDate))
                        .previewFont(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(minHeight: 16 * InterfacePreferences.shared.fontScale * InterfacePreferences.shared.previewScale)
        }
        .frame(minHeight: 58 * InterfacePreferences.shared.fontScale * InterfacePreferences.shared.previewScale, alignment: .top)
        .padding(.horizontal, 2)
    }

}
 
public struct CompactIconLabelStyle: LabelStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
            configuration.title
        }
    }
}
