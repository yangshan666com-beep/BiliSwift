import BiliCore
import SwiftUI
import AVFoundation

/// Bangumi / PGC Season Detail page with episode selector and direct playback.
public struct BangumiDetailView: View {
    @Environment(AppStore.self) private var appStore

    public let seasonID: Int64
    public let initialTitle: String?

    @State private var season: BangumiSeasonDetail?
    @State private var selectedEpisode: BangumiEpisode?
    @State private var playerController = BiliPlayerController()
    @State private var isLoading = true
    @State private var errorMessage: String?

    public init(seasonID: Int64, initialTitle: String? = nil) {
        self.seasonID = seasonID
        self.initialTitle = initialTitle
    }

    public var body: some View {
        Group {
            if isLoading && season == nil {
                ProgressView("加载番剧详情...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, season == nil {
                ContentUnavailableView("加载失败", systemImage: "film.stack", description: Text(errorMessage))
            } else if let season {
                GeometryReader { proxy in
                    let rail = min(400, max(300, proxy.size.width * 0.32))
                    HStack(alignment: .top, spacing: 18) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                if let episode = selectedEpisode {
                                    BiliVideoPlayerView(
                                        controller: playerController, coverURL: episode.coverURL ?? season.coverURL,
                                        onSelectQuality: { quality, dash in
                                            playerController.changeQuality(
                                                bvid: episode.bvid, aid: episode.aid, cid: episode.cid,
                                                quality: quality, dash: dash, appStore: appStore, episode: episode)
                                        }
                                    )
                                    .fixedSize(horizontal: false, vertical: true)
                                    Text(episode.displayTitle).biliFont(.headline)
                                }
                                metadata(season)
                            }
                            .padding(.bottom, 20)
                        }
                        .frame(maxWidth: .infinity)
                        if season.episodes.isEmpty {
                            ContentUnavailableView("暂无可用选集", systemImage: "film.stack")
                                .frame(width: rail)
                        } else {
                            EpisodeBrowser(title: "正片选集", items: season.episodes, selection: selectedEpisode?.id,
                                           height: max(160, proxy.size.height - 130)) { episode, index, selected in
                                let available = episode.epID > 0 && episode.cid > 0
                                Button { playEpisode(episode) } label: {
                                    EpisodeLabel(number: episode.title.isEmpty ? "\(index + 1)" : episode.title,
                                                 title: episode.longTitle.isEmpty ? episode.displayTitle : episode.longTitle,
                                                 selected: selected, enabled: available,
                                                 info: !available ? "未开放" : episode.badge)
                                }
                                .buttonStyle(.plain)
                                .disabled(!available)
                            }
                            .frame(width: rail)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .background(BiliTheme.groupedBackground)
        .navigationTitle(season?.title ?? initialTitle ?? "番剧详情")
        .pageRefresh { await loadSeason() }
        .task(id: seasonID) {
            await loadSeason()
        }
        .onDisappear {
            playerController.teardown()
        }
    }

    private func metadata(_ season: BangumiSeasonDetail) -> some View {
        // Metadata Header
        HStack(alignment: .top, spacing: 14) {
            BiliAsyncImage(url: season.coverURL, preset: .poster)
                .frame(width: 110, height: 148)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 6) {
                Text(season.title)
                    .biliFont(.title3.bold())
                if let score = season.score {
                    HStack(spacing: 4) {
                        Text(String(format: "%.1f", score))
                            .biliFont(.title2.bold())
                            .foregroundStyle(BiliTheme.gold)
                        Text("分 · \(BiliFormatters.compactCount(season.scoreCount ?? 0))人评分")
                            .biliFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text("\(BiliFormatters.compactCount(season.views)) 播放 · \(BiliFormatters.compactCount(season.favorites)) 追番")
                    .biliFont(.caption)
                    .foregroundStyle(.secondary)
                if !season.newEpDesc.isEmpty {
                    Text(season.newEpDesc)
                        .biliFont(.caption)
                        .foregroundStyle(BiliTheme.pink)
                }
                Text(season.evaluate)
                    .biliFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
            }
        }
        .padding(14)
        .background(BiliTheme.cardBackground, in: RoundedRectangle(cornerRadius: 16))
    }

    private func loadSeason() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let fetched = try await appStore.pgcService.fetchSeasonDetail(seasonID: seasonID)
            guard !Task.isCancelled else { return }
            season = fetched
            if let ep = fetched.episodes.first(where: { $0.epID == selectedEpisode?.epID }) {
                selectedEpisode = ep
            } else if let first = fetched.episodes.first(where: { $0.epID > 0 && $0.cid > 0 }) {
                playEpisode(first)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func playEpisode(_ ep: BangumiEpisode) {
        guard selectedEpisode?.id != ep.id || playerController.streamError != nil || playerController.player.currentItem == nil else { return }
        selectedEpisode = ep
        playerController.playEpisode(ep, appStore: appStore)
    }
}
