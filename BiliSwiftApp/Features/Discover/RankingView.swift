import BiliCore
import SwiftUI

/// Bilibili Web Ranking (`排行榜`) with all official Web partition categories and rank badges.
public struct RankingView: View {
    @Environment(AppStore.self) private var appStore

    @State private var selectedPartition: BiliPartition = BiliPartition.webPartitions[0]
    @State private var request = 0
    @State private var videos: [BiliVideoCard] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: 14),
        count: 4
    )

    public init() {}

    private var primaryPartitions: [BiliPartition] {
        let primaryIDs = [0, 1, 4, 36, 188, 3, 160]
        return primaryIDs.compactMap { id in BiliPartition.webPartitions.first(where: { $0.id == id }) }
    }

    private var morePartitions: [BiliPartition] {
        let primaryIDs = Set([0, 1, 4, 36, 188, 3, 160])
        return BiliPartition.webPartitions.filter { $0.rankingSupported && !primaryIDs.contains($0.id) }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if isLoading && videos.isEmpty {
                    ProgressView("正在加载排行榜...")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                } else if let errorMessage, videos.isEmpty {
                    ContentUnavailableView("排行榜加载失败", systemImage: "chart.bar.xaxis", description: Text(errorMessage))
                        .padding(.top, 60)
                } else {
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(appStore.pageActions.matches(Array(videos.enumerated())) { $0.element.title + $0.element.ownerName }, id: \.element.id) { index, video in
                            VideoCardView(video: video, rankBadge: index + 1)
                                .equatable()
                                .previewArrival(index)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                }
            }
            .padding(.bottom, 20)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .background(BiliTheme.ambientCanvas)
        .navigationTitle("排行榜 · \(selectedPartition.name)")
        .toolbar {
            ToolbarItem(placement: .principal) {
                BiliToolbarSections(label: "排行分区", selection: $selectedPartition, values: primaryPartitions) { $0.name }
            }
            .sharedBackgroundVisibility(.hidden)

            ToolbarItem(placement: .automatic) {
                Menu {
                    ForEach(morePartitions) { partition in
                        Button {
                            selectedPartition = partition
                        } label: {
                            Label(partition.name, systemImage: partition.icon)
                        }
                    }
                } label: {
                    Label(
                        morePartitions.contains(selectedPartition) ? selectedPartition.name : "更多分区",
                        systemImage: "line.3.horizontal.decrease.circle"
                    )
                }
            }
        }
        .pageRefresh(selectedPartition.name) { await loadRanking() }
        .task(id: selectedPartition.id) {
            videos = []
            await loadRanking()
        }
    }

    private func loadRanking() async {
        request &+= 1
        let version = request
        let partition = selectedPartition.id
        isLoading = true
        errorMessage = nil
        defer { if request == version { isLoading = false } }
        do {
            let rows = try await appStore.feedService.fetchRanking(rid: partition)
            guard !Task.isCancelled, version == request, partition == selectedPartition.id else { return }
            videos = rows
        } catch {
            guard !Task.isCancelled, version == request, partition == selectedPartition.id else { return }
            errorMessage = error.localizedDescription
            if !videos.isEmpty { appStore.showToast(error.localizedDescription) }
        }
    }
}
