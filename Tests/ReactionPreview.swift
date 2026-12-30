import SwiftUI
import BiliCore

/// Offline manual UI regression fixture. Compile separately from the app.
/// Contains no API client or cookies. The action counters reflect callbacks,
/// not changes made to anyone's Bilibili account.
@main struct ReactionPreview: App {
    @State private var status = VideoTripleStatus()
    @State private var taps = 0
    @State private var triples = 0
    @State private var failure = false
    let stat = try! JSONDecoder().decode(VideoStat.self, from: Data(#"{"like":23789,"coin":589,"favorite":1500}"#.utf8))

    var body: some Scene {
        Window("三连交互验证", id: "preview") {
            VStack(spacing: 22) {
                Text("离线交互验证").font(.title2.bold())
                Text("点赞回调 \(taps) 次 · 三连回调 \(triples) 次")
                BiliTripleActionBar(bvid: "offline", stat: stat, status: status, busy: false,
                    onLike: { taps += 1; status.isLiked.toggle() },
                    onCoin: { status.coinCount += 1 },
                    onFavorite: { status.isFavoured.toggle() },
                    onTriple: {
                        triples += 1
                        try? await Task.sleep(for: .milliseconds(500))
                        guard !failure else { return false }
                        status = VideoTripleStatus(isLiked: true, coinCount: 2, isFavoured: true)
                        return true
                    }, onWatchLater: {})
                Toggle("模拟服务端失败", isOn: $failure)
                Text("点赞 \(status.isLiked ? 1 : 0) · 投币 \(status.coinCount) · 收藏 \(status.isFavoured ? 1 : 0)")
                    .font(.callout.monospacedDigit())
            }.padding(24).frame(width: 590, height: 330).tint(BiliTheme.pink)
        }
    }
}
