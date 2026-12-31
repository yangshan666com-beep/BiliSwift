import BiliCore
import SwiftUI

/// Browse Bilibili Web channels / partitions (`分区频道`).
public struct PartitionBrowseView: View {
    @Environment(AppStore.self) private var appStore

    @State private var selectedPartition: BiliPartition = BiliPartition.webPartitions[1]
    @State private var videos: [BiliVideoCard] = []
    @State private var page = 1
    @State private var isLoading = false
    @State private var errorMessage: String?

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: 14),
        count: 4
    )

    public init() {}

    private var primaryPartitions: [BiliPartition] {
        let primaryIDs = [1, 4, 36, 188, 3, 160, 181]
        return primaryIDs.compactMap { id in BiliPartition.webPartitions.first(where: { $0.id == id }) }
    }

    private var morePartitions: [BiliPartition] {
        let primaryIDs = Set([0, 1, 4, 36, 188, 3, 160, 181])
        return BiliPartition.webPartitions.filter { !primaryIDs.contains($0.id) }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let errorMessage, videos.isEmpty {
                    ContentUnavailableView("分区加载失败", systemImage: "square.grid.2x2", description: Text(errorMessage))
                        .padding(.top, 60)
                } else {
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach((appStore.pageActions.matches(videos) { $0.title + $0.ownerName }).enumerated(), id: \.element.id) { index, video in
                            VideoCardView(video: video)
                                .equatable()
                                .previewArrival(index)
                                .onAppear {
                                    if video.id == videos.last?.id {
                                        Task { await loadMore() }
                                    }
                                }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                }

                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding()
                }
            }
            .padding(.bottom, 20)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .background(BiliTheme.ambientCanvas)
        .navigationTitle("分区 · \(selectedPartition.name)")
        .toolbar {
            ToolbarItem(placement: .principal) {
                BiliToolbarSections(label: "频道分区", selection: $selectedPartition, values: primaryPartitions) { $0.name }
            }
            .sharedBackgroundVisibility(.hidden)

            ToolbarItem(placement: .automatic) {
                Menu {
                    ForEach(morePartitions) { part in
                        Button {
                            selectedPartition = part
                        } label: {
                            Label(part.name, systemImage: part.icon)
                        }
                    }
                } label: {
                    Label(
                        morePartitions.contains(selectedPartition) ? selectedPartition.name : "更多频道",
                        systemImage: "square.grid.2x2"
                    )
                }
            }
        }
        .pageRefresh(selectedPartition.name) { await loadInitial() }
        .task(id: selectedPartition.id) {
            await loadInitial()
        }
    }

    private func loadInitial() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            page = 1
            videos = try await appStore.feedService.fetchPartitionVideos(rid: selectedPartition.id, page: 1)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        page += 1
        if let more = try? await appStore.feedService.fetchPartitionVideos(rid: selectedPartition.id, page: page) {
            let existing = Set(videos.map(\.id))
            videos.append(contentsOf: more.filter { !existing.contains($0.id) })
        }
    }
}
