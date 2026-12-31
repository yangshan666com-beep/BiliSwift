import BiliCore
import SwiftUI

/// One bounded lazy list for multi-part uploads, collections and long seasons.
/// Only the current group is instantiated, even for a 1,000-episode archive.
struct EpisodeBrowser<Item: Identifiable, Row: View>: View {
    let title: String
    let items: [Item]
    let selection: Item.ID?
    let height: CGFloat
    var previews: Binding<Bool>? = nil
    @ViewBuilder var row: (Item, Int, Bool) -> Row
    @State private var group = 0
    private let perGroup = 40

    private func rangeLabel(_ group: Int) -> String {
        "\(group * perGroup + 1)–\(min(items.count, (group + 1) * perGroup))"
    }

    var body: some View {
        let current = items.firstIndex { $0.id == selection }
        let pages = max(1, (items.count + perGroup - 1) / perGroup)
        let start = min(group, pages - 1) * perGroup
        let end = min(items.count, start + perGroup)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                if let previews {
                    BiliToolbarSections(label: "选集类型", selection: previews, values: [false, true]) {
                        $0 ? "预告" : "正片"
                    }
                } else {
                    Text(title).introFont(.headline).lineLimit(1).help(title)
                }
                Spacer(minLength: 0)
                Text("\(items.count) 集").introFont(.caption).foregroundStyle(.secondary)
                if pages > 1 {
                    Menu(rangeLabel(group)) {
                        ForEach(0..<pages, id: \.self) { index in
                            Button(rangeLabel(index)) { group = index }
                        }
                    }
                    .fixedSize()
                    .controlSize(.small)
                    .buttonStyle(.glass).help("跳到选集范围")
                }
            }
            ScrollViewReader { proxy in
                if let current {
                    Button {
                        group = current / perGroup
                        withAnimation(BiliMotion.curve(.snappy)) { proxy.scrollTo(current, anchor: .center) }
                    } label: {
                        Label("定位当前 · \(current + 1) / \(items.count)", systemImage: "scope")
                            .introFont(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12).frame(minHeight: 27)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: Capsule())
                    .frame(maxWidth: .infinity)
                }
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(start..<end, id: \.self) { index in
                            let item = items[index]
                            row(item, index, item.id == selection).id(index)
                        }
                    }
                    .padding(.trailing, 4)
                }
                .frame(height: min(height, CGFloat(end - start) * 48))
                .onChange(of: items.first?.id) {
                    let target = current ?? 0
                    group = target / perGroup
                    if !items.isEmpty { proxy.scrollTo(target, anchor: current == nil ? .top : .center) }
                }
                .onChange(of: selection, initial: true) { _, _ in
                    if let current {
                        group = current / perGroup
                        proxy.scrollTo(current, anchor: .center)
                    }
                }
                .onChange(of: group) {
                    if let current, current / perGroup == group {
                        proxy.scrollTo(current, anchor: .center)
                    } else { proxy.scrollTo(group * perGroup, anchor: .top) }
                }
            }
        }
        .padding(12)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct EpisodeLabel: View {
    let number: String
    let title: String
    let selected: Bool
    let enabled: Bool
    var info: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            Text(number)
                .introFont(.caption.bold().monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 40, height: 25)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? BiliTheme.pink : Color.secondary.opacity(0.10), in: Capsule())
            Text(title).introFont(.subheadline.weight(selected ? .semibold : .regular)).lineLimit(2)
                .foregroundStyle(Color(nsColor: .labelColor))
                .frame(maxWidth: .infinity, alignment: .leading)
            if let info, !info.isEmpty {
                Text(info).introFont(.caption2.monospacedDigit()).lineLimit(1).foregroundStyle(.secondary)
            }
            Image(systemName: !enabled ? "lock" : selected ? "waveform" : "play.circle")
                .font(.system(size: 14))
                .foregroundStyle(selected ? BiliTheme.pink : .secondary)
        }
        .foregroundStyle(selected ? BiliTheme.pink : .primary)
        .padding(.leading, 7).padding(.trailing, 12)
        .padding(.vertical, 3).frame(minHeight: 45)
        .background {
            if selected {
                Capsule().fill(BiliTheme.pink.opacity(0.14))
                    .glassEffect(.regular.tint(BiliTheme.pink.opacity(0.12)), in: Capsule())
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(BiliMotion.curve(.smooth(duration: 0.22)), value: selected)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(number) \(title) \(info ?? "") \(selected ? "当前选集" : (enabled ? "切换播放" : "暂不可用"))")
        .help(title)
    }
}
