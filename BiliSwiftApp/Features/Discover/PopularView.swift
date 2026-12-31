import BiliCore
import SwiftUI

/// Bilibili Web Popular Hub: 综合热门, 每周必看, 入站必刷.
public struct PopularView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case hot = "综合热门"
        case weekly = "每周必看"
        case precious = "入站必刷"
        var id: String { rawValue }
    }

    @Environment(AppStore.self) private var appStore

    @State private var mode: Mode = .hot
    @State private var videos: [BiliVideoCard] = []
    @State private var request = 0
    @State private var page = 1
    @State private var weeklySeries: [WeeklySeriesSummary] = []
    @State private var selectedSeriesNumber: Int?
    @State private var isLoading = false
    @State private var errorMessage: String?

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: 14),
        count: 4
    )

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let errorMessage, videos.isEmpty {
                    ContentUnavailableView("加载失败", systemImage: "wifi.exclamationmark", description: Text(errorMessage))
                        .padding(.top, 60)
                } else {
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach((appStore.pageActions.matches(videos) { $0.title + $0.ownerName }).enumerated(), id: \.element.id) { index, video in
                            VideoCardView(video: video)
                                .equatable()
                                .previewArrival(index)
                                .onAppear {
                                    if mode == .hot && video.id == videos.last?.id {
                                        Task { await loadMoreHot() }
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
        .navigationTitle("热门")
        .toolbar {
            ToolbarItem(placement: .principal) {
                BiliToolbarSections(label: "热门分类", selection: $mode, values: Mode.allCases) { $0.rawValue }
            }
            .sharedBackgroundVisibility(.hidden)

            if mode == .weekly && !weeklySeries.isEmpty {
                ToolbarItem(placement: .automatic) {
                    Menu {
                        ForEach(weeklySeries.prefix(20)) { series in
                            Button {
                                selectedSeriesNumber = series.number
                                videos = []
                                Task { await loadCurrentMode() }
                            } label: {
                                Text("第\(series.number)期 · \(series.subject)")
                            }
                        }
                    } label: {
                        let current = weeklySeries.first(where: { $0.number == selectedSeriesNumber }) ?? weeklySeries.first
                        Label(
                            current.map { "第\($0.number)期" } ?? "选择期数",
                            systemImage: "calendar"
                        )
                    }
                }
            }
        }
        .pageRefresh(mode.rawValue) { await loadCurrentMode() }
        .task(id: mode) {
            videos = []
            await loadCurrentMode()
        }
    }

    private func loadCurrentMode() async {
        request &+= 1
        let version = request
        let requested = mode
        isLoading = true
        errorMessage = nil
        defer { if request == version { isLoading = false } }
        do {
            let rows: [BiliVideoCard]
            switch requested {
            case .hot:
                rows = try await appStore.feedService.fetchPopular(page: 1)
            case .weekly:
                if weeklySeries.isEmpty {
                    let series = try await appStore.feedService.fetchWeeklySeriesList()
                    guard !Task.isCancelled, request == version else { return }
                    weeklySeries = series
                }
                guard let target = selectedSeriesNumber ?? weeklySeries.first?.number else {
                    errorMessage = "暂时没有可用期数"
                    return
                }
                selectedSeriesNumber = target
                rows = try await appStore.feedService.fetchWeeklySeriesVideos(number: target)
            case .precious:
                rows = try await appStore.feedService.fetchPreciousVideos()
            }
            guard !Task.isCancelled, version == request, requested == mode else { return }
            videos = rows
            page = 1
        } catch {
            guard !Task.isCancelled, version == request, requested == mode else { return }
            errorMessage = error.localizedDescription
            if !videos.isEmpty { appStore.showToast(error.localizedDescription) }
        }
    }

    private func loadMoreHot() async {
        guard mode == .hot, !isLoading else { return }
        let version = request
        isLoading = true
        defer { if version == request { isLoading = false } }
        if let more = try? await appStore.feedService.fetchPopular(page: page + 1),
           version == request, mode == .hot {
            var seen = Set(videos.map(\.id))
            page += 1
            videos.append(contentsOf: more.filter { seen.insert($0.id).inserted })
        }
    }
}
