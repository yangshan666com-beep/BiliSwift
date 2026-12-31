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

    @State private var results: [SearchBangumiItem] = []
    @State private var resolved: Lookup?
    @State private var failure: String?
    @State private var generation = 0
    @State private var retry = 0

    private struct Lookup: Equatable {
        let category: Category
        let term: String
        let retry: Int
    }
    private var request: Lookup {
        let actions = appStore.pageActions
        let term = actions.scope == category.title && appStore.selectedTab == .bangumi ? actions.term : ""
        return Lookup(category: category, term: term, retry: retry)
    }
    private let columns = [GridItem(.adaptive(minimum: 130, maximum: 210), spacing: 14, alignment: .top)]

    public init() {}

    public var body: some View {
        let lookup = request
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !lookup.term.isEmpty {
                    searchResults(lookup)
                } else {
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
                            ForEach(catalog.enumerated(), id: \.element.id) { i, item in
                                NavigationLink(value: BiliRoute.bangumi(seasonID: item.seasonID, title: item.title)) {
                                    bangumiCard(item)
                                }
                                .buttonStyle(.plain)
                                .previewArrival(i)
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
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
        .pageRefresh(category.title, remote: true) {
            if request.term.isEmpty { await load() } else { retry &+= 1 }
        }
        .task(id: lookup) {
            guard !lookup.term.isEmpty else { resolved = nil; return }
            do {
                try await Task.sleep(for: .milliseconds(245))
                let kind: BiliSearchType = lookup.category == .anime || lookup.category == .guochuang ? .bangumi : .movie
                let rows = try await appStore.searchService.searchBangumi(keyword: lookup.term, type: kind)
                guard !Task.isCancelled, lookup == request else { return }
                results = rows
                failure = nil
#if BILI_TEST
                ExperienceCheck.seasonMatches = rows.map(\.seasonID)
                ExperienceCheck.note("PGC results \(rows.count)")
#endif
            } catch {
                guard !Task.isCancelled, lookup == request else { return }
                failure = error.localizedDescription
            }
            resolved = lookup
        }
        .task(id: category.rawValue) {
            catalog = []
            timelineDays = []
            await load()
        }
    }

    private func searchResults(_ lookup: Lookup) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(lookup.category.title) · \(lookup.term)").biliFont(.title3.bold()).lineLimit(2)
            if resolved != lookup {
                ProgressView("正在搜索…").frame(maxWidth: .infinity, minHeight: 115)
            } else if let failure {
                ContentUnavailableView {
                    Label("搜索失败", systemImage: "wifi.exclamationmark")
                } description: { Text(failure) } actions: {
                    Button("重试") { retry &+= 1 }
                }
            } else if results.isEmpty {
                ContentUnavailableView.search(text: lookup.term)
            } else {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(results.enumerated(), id: \.element.id) { i, item in
                        NavigationLink(value: BiliRoute.bangumi(seasonID: item.seasonID, title: item.title)) {
                            bangumiCard(item)
                        }
                        .buttonStyle(.plain)
#if BILI_TEST
                        .background {
                            if i == 0 {
                                HeroAnchor { ExperienceCheck.seasonResult = $0 }.allowsHitTesting(false)
                            }
                        }
#endif
                        .previewArrival(i)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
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
                        ForEach(appStore.pageActions.matches(activeDay.episodes) { $0.title + $0.pubIndex }) { ep in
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
        generation &+= 1
        let ticket = generation
        let target = category
        isLoading = true
        errorMessage = nil
        defer { if ticket == generation { isLoading = false } }
        do {
            let days: [BangumiTimelineDay]
            if target == .anime || target == .guochuang {
                days = (try? await appStore.pgcService.fetchTimeline(types: target.rawValue)) ?? []
            } else { days = [] }
            try Task.checkCancellation()
            let rows = try await appStore.pgcService.fetchSeasonIndex(seasonType: target.rawValue)
            guard !Task.isCancelled, ticket == generation, target == category else { return }
            timelineDays = days
            selectedDate = days.first(where: \.isToday)?.date ?? days.first?.date ?? ""
            catalog = rows
        } catch {
            guard !Task.isCancelled, ticket == generation, target == category else { return }
            errorMessage = error.localizedDescription
        }
    }
}
