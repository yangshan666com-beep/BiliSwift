import BiliCore
import SwiftUI

/// Bilibili Web Bangumi & PGC Hub: 7-day 新番时间表 + 番剧/国创/纪录片/电影 catalog index.
public struct BangumiHubView: View {
    enum Category: Int, CaseIterable, Identifiable {
        case anime = 1
        case guochuang = 4
        case documentary = 3
        case movie = 2
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .anime: return "番剧"
            case .guochuang: return "国创"
            case .documentary: return "纪录片"
            case .movie: return "电影"
            }
        }
    }

    @Environment(AppStore.self) private var appStore

    @State private var category: Category = .anime
    @State private var timelineDays: [BangumiTimelineDay] = []
    @State private var selectedDate: String = ""
    @State private var catalog: [SearchBangumiItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: 14),
        count: 6
    )

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Release Timeline for Anime & Guochuang
                if (category == .anime || category == .guochuang) && !timelineDays.isEmpty {
                    timelineSection
                }

                // Popular Index Catalog
                VStack(alignment: .leading, spacing: 12) {
                    Text("热门\(category.title)")
                        .biliFont(.title3.bold())
                        .padding(.horizontal, 16)

                    if let errorMessage, catalog.isEmpty {
                        ContentUnavailableView("加载失败", systemImage: "tv.slash", description: Text(errorMessage))
                            .padding(.top, 40)
                    } else {
                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(catalog) { item in
                                NavigationLink(value: BiliRoute.bangumi(seasonID: item.seasonID, title: item.title)) {
                                    bangumiCard(item)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }

                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding()
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .background(BiliTheme.ambientCanvas)
        .navigationTitle("番剧影视")
        .toolbar {
            ToolbarItem(placement: .principal) {
                BiliToolbarSections(label: "频道", selection: $category, values: Category.allCases) { $0.title }
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .pageRefresh { await load() }
        .task(id: category.rawValue) {
            await load()
        }
    }

    private var timelineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("新番时间表")
                .biliFont(.title3.bold())
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(timelineDays) { day in
                        let selected = day.date == selectedDate
                        Button {
                            selectedDate = day.date
                        } label: {
                            VStack(spacing: 2) {
                                Text(day.weekdayTitle).biliFont(.caption.bold())
                                Text(day.date).biliFont(.caption2).opacity(selected ? 0.9 : 0.7)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(BiliPillChipStyle(isSelected: selected))
                    }
                }
                .padding(.horizontal, 16)
            }

            if let activeDay = timelineDays.first(where: { $0.date == selectedDate }) ?? timelineDays.first {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(activeDay.episodes) { ep in
                            NavigationLink(value: BiliRoute.bangumi(seasonID: ep.seasonID, title: ep.title)) {
                                HStack(spacing: 10) {
                                    BiliAsyncImage(url: ep.coverURL, preset: .avatar)
                                        .frame(width: 64, height: 64)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(ep.title)
                                            .biliFont(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(ep.pubIndex)
                                            .biliFont(.caption)
                                            .foregroundStyle(BiliTheme.pink)
                                        Text("\(ep.pubTime) \(ep.isPublished ? "已更新" : "即将更新")")
                                            .biliFont(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 4)
                                }
                                .frame(width: 240)
                                .padding(10)
                                .background(BiliTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private func bangumiCard(_ item: SearchBangumiItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                BiliAspectImage(url: item.coverURL, aspectRatio: 3 / 4, cornerRadius: 12, preset: .poster)

                LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                    .frame(height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                HStack {
                    Text(item.indexShow)
                        .biliFont(.caption2)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer()
                    if let score = item.score, score > 0 {
                        Text(String(format: "%.1f分", score))
                            .biliFont(.caption2.bold())
                            .foregroundStyle(BiliTheme.gold)
                    }
                }
                .padding(8)
            }

            Text(item.title)
                .biliFont(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            if category == .anime || category == .guochuang {
                timelineDays = (try? await appStore.pgcService.fetchTimeline(types: category.rawValue)) ?? []
                selectedDate = timelineDays.first(where: \.isToday)?.date ?? timelineDays.first?.date ?? ""
            } else {
                timelineDays = []
            }
            catalog = try await appStore.pgcService.fetchSeasonIndex(seasonType: category.rawValue)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
