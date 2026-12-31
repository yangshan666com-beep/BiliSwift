import SwiftUI

public enum BiliTheme {
    /// Iconic Bilibili Pink `#FB7299`
    @MainActor public static var pink: Color { InterfacePreferences.shared.accent.color }
    /// Soft Rose Pink for secondary highlights & mentions `#FF8EB0`
    public static let softPink = Color(red: 1.0, green: 0.557, blue: 0.690)
    /// Deep Sakura Pink for high-contrast badges `#E04F7B`
    public static let deepPink = Color(red: 0.878, green: 0.310, blue: 0.482)
    /// Coin Gold `#FFB027`
    public static let gold = Color(red: 1.0, green: 0.690, blue: 0.153)
    /// VIP Pink-Coral accent
    @MainActor public static var vipGradient: LinearGradient { LinearGradient(
        colors: [pink, Color(red: 1.0, green: 0.36, blue: 0.56)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    ) }

    public static var cardBackground: Color {
        Color(nsColor: .controlBackgroundColor)
    }

    public static var groupedBackground: Color {
        Color(nsColor: .windowBackgroundColor)
    }

    public static var ambientCanvas: some View {
        groupedBackground
    }
}

public struct BiliPillChipStyle: ButtonStyle {
    public let isSelected: Bool

    public init(isSelected: Bool) {
        self.isSelected = isSelected
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isSelected ? .white : .primary)
            .background(
                Capsule()
                    .fill(isSelected ? BiliTheme.pink : BiliTheme.cardBackground.opacity(0.85))
            )
            .overlay(
                Capsule()
                    .strokeBorder(isSelected ? Color.clear : Color.primary.opacity(0.08), lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.78 : 1.0)
    }
}

/// Keep a real toolbar item and a fixed hit area as the glass follows the mouse.
/// Only the release changes the page, so dragging never starts intermediate requests.
struct BiliToolbarSections<Value: Hashable & Sendable>: View {
    let label: String
    @Binding var selection: Value
    let values: [Value]
    let title: (Value) -> String
    @Namespace private var ns
    @State private var frames: [Value: CGRect] = [:]
    @GestureState private var pointer: CGPoint?

    private func nearest(_ x: CGFloat) -> Value? {
        values.min { abs((frames[$0]?.midX ?? 0) - x) < abs((frames[$1]?.midX ?? 0) - x) }
    }
    private var highlighted: Value { pointer.flatMap { nearest($0.x) } ?? selection }

    var body: some View {
        let coordinate = ns
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 1) {
                ForEach(values, id: \.self) { value in
                    Button { withAnimation(BiliMotion.section) { selection = value } } label: {
                        Text(title(value))
                            .headingFont(.system(size: 13, weight: .semibold))
                            .foregroundStyle(value == highlighted ? BiliTheme.pink : Color.primary)
                            .lineLimit(1).padding(.horizontal, 10)
                            .frame(height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
#if BILI_TEST
                    .background {
                        if label == "视频信息" {
                            HeroAnchor { ExperienceCheck.segmentProbes[title(value)] = $0 }.allowsHitTesting(false)
                        }
                    }
#endif
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(coordinate)) } action: { frames[value] = $0 }
                    .accessibilityAddTraits(value == selection ? .isSelected : [])
                }
            }
            .fixedSize()
            .padding(3)
            .coordinateSpace(name: ns)
            .background(alignment: .topLeading) {
                if let frame = frames[highlighted] {
                    let lo = frames[values.first ?? selection]?.minX ?? 3
                    let hi = frames[values.last ?? selection]?.maxX ?? frame.maxX
                    let x = pointer.map { min(hi - frame.width, max(lo, $0.x - frame.width / 2)) } ?? frame.minX
                    Capsule()
                        .fill(BiliTheme.pink.opacity(pointer == nil ? 0.115 : 0.18))
                        .frame(width: frame.width, height: frame.height)
                        .glassEffect(.regular.interactive(), in: Capsule())
                        .scaleEffect(pointer == nil ? 1 : 1.09)
                        .offset(x: x, y: frame.minY)
                        .allowsHitTesting(false)
                        .animation(BiliMotion.curve(.snappy(duration: 0.22)), value: pointer == nil)
                        .animation(pointer == nil ? BiliMotion.section : BiliMotion.curve(.interactiveSpring(response: 0.12, dampingFraction: 0.89, blendDuration: 0.04)), value: x)
                }
            }
            .glassEffect(.regular.interactive(), in: Capsule())
            .contentShape(Capsule())
            .onMoveCommand { direction in
                guard direction == .left || direction == .right, let index = values.firstIndex(of: selection) else { return }
                let next = index + (direction == .left ? -1 : 1)
                if values.indices.contains(next) { withAnimation(BiliMotion.section) { selection = values[next] } }
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .named(ns))
                    .updating($pointer) { value, state, transaction in
                        transaction.disablesAnimations = false
                        state = value.location
                    }
                    .onEnded { value in
                        guard (-10...44).contains(value.location.y), let item = nearest(value.location.x),
                              let bounds = frames[item], bounds.insetBy(dx: -12, dy: -14).contains(value.location) else { return }
                        withAnimation(BiliMotion.section) { selection = item }
                    }
            )
            Menu {
                Picker(label, selection: $selection) {
                    ForEach(values, id: \.self) { Text(title($0)).tag($0) }
                }
            } label: {
                Text(title(selection)).foregroundStyle(BiliTheme.pink)
            }
            .buttonStyle(.glass)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

struct BiliCoinIcon: View {
    var body: some View {
        Text("币").font(.system(size: 10, weight: .bold, design: .rounded))
            .frame(width: 16, height: 16)
            .overlay { Circle().strokeBorder(lineWidth: 1.35) }
            .accessibilityHidden(true)
    }
}
