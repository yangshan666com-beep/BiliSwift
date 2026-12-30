import AppKit
import BiliCore
import SwiftUI

@MainActor @Observable
final class ScreeningStore {
    private let defaults: UserDefaults
    private(set) var rows: [ScreeningNotice] = []
    private(set) var loading = false
    private(set) var problem: String?
    private(set) var read: Set<String>
    var presented: ScreeningNotice?
    var unread: Int { rows.filter { !read.contains($0.id) && !$0.isReport }.count }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        read = Set(defaults.stringArray(forKey: "screenings.read") ?? [])
    }

    func refresh(using service: BiliDynamicService) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let fresh = try await service.screenings()
            try Task.checkCancellation()
            accept(fresh, alerts: InterfacePreferences.shared.screeningsEnabled)
        } catch {
            if !Task.isCancelled { problem = "未能取得点映会动态，请稍后重试。" }
        }
    }

    func accept(_ incoming: [ScreeningNotice], alerts: Bool) {
        problem = nil
        rows = incoming
        guard !incoming.isEmpty else { return }
        let key = "screenings.seen"
        let previous = defaults.stringArray(forKey: key)
        var seen = Set(previous ?? [])
        if previous == nil {
            read.formUnion(incoming.map(\.id))
            storeRead()
        } else if alerts && presented == nil {
            presented = incoming.first { event in
                guard !seen.contains(event.id), !read.contains(event.id), !event.isReport,
                      let date = event.publishedAt else { return false }
                return Date().timeIntervalSince(date) < 7 * 86400 && date <= Date()
            }
        }
        let newlySeen = incoming.compactMap { seen.insert($0.id).inserted ? $0.id : nil }
        defaults.set(Array((newlySeen + (previous ?? [])).prefix(600)), forKey: key)
    }
    func mark(_ item: ScreeningNotice) {
        read.insert(item.id)
        storeRead()
        if presented?.id == item.id { presented = nil }
    }
    func markAll() {
        read.formUnion(rows.map(\.id))
        storeRead()
        presented = nil
    }
    private func storeRead() {
        defaults.set(Array(read.sorted(by: >).prefix(600)), forKey: "screenings.read")
    }
}

struct ScreeningList: View {
    @Environment(AppStore.self) private var store
    @State private var selection: ScreeningNotice?
    var body: some View {
        let notices = store.screenings
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("大会员点映动态").headingFont(.title2.bold())
                    Spacer()
                    Button("全部已读") { notices.markAll() }.disabled(notices.unread == 0)
                    Link("官方话题", destination: URL(string: "https://www.bilibili.com/v/topic/detail/?topic_id=1048845")!)
                }.buttonStyle(.glass)
                Text("来自哔哩哔哩大会员发布的公告与回顾。场次时间和报名资格以原文为准。")
                    .foregroundStyle(.secondary)
                if let problem = notices.problem {
                    HStack {
                        Label(problem, systemImage: "exclamationmark.circle")
                        Button("重试") { Task { await notices.refresh(using: store.dynamicService) } }
                    }
                }
                if notices.loading { ProgressView() }
                if notices.rows.isEmpty && !notices.loading && notices.problem == nil {
                    ContentUnavailableView("暂未收到点映会公告", systemImage: "ticket")
                }
                ForEach(notices.rows) { notice in
                    Button {
                        notices.mark(notice)
                        selection = notice
                    } label: {
                        HStack(spacing: 18) {
                            BiliAsyncImage(url: notice.poster, preset: .original, fadeOnLoad: true)
                                .frame(width: 108, height: 138).clipShape(RoundedRectangle(cornerRadius: 14))
                            VStack(alignment: .leading, spacing: 9) {
                                ScreenStatus(notice: notice)
                                Text(notice.title).biliFont(.title3.bold()).lineLimit(2)
                                Text(notice.text).biliFont(.body).foregroundStyle(.secondary).lineLimit(3)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if !notice.isReport && !notices.read.contains(notice.id) {
                                Circle().fill(BiliTheme.pink).frame(width: 9).accessibilityLabel("未读")
                            }
                            Image(systemName: "chevron.forward").foregroundStyle(.secondary)
                        }
                        .padding(14).contentShape(Rectangle())
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
                    }.buttonStyle(.plain)
                }
            }.padding(24).frame(maxWidth: 1060, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(BiliTheme.ambientCanvas)
        .navigationTitle("点映会")
        .sheet(item: $selection) { event in
            ScreeningPoster(notice: event) { selection = nil }.padding(12)
        }
        .task { if notices.rows.isEmpty { await notices.refresh(using: store.dynamicService) } }
        .pageRefresh { await notices.refresh(using: store.dynamicService) }
    }
}

private struct ScreenStatus: View {
    let notice: ScreeningNotice
    var body: some View {
        HStack {
            Label(notice.isReport ? "活动回顾" : "官方公告", systemImage: "ticket")
                .foregroundStyle(BiliTheme.pink)
            if let date = notice.publishedAt {
                Text(date, format: .dateTime.year().month().day().hour().minute())
            } else { Text(notice.publication) }
        }.biliFont(.caption).foregroundStyle(.secondary)
    }
}

struct ScreeningAlert: View {
    @Environment(AppStore.self) private var store
    let notice: ScreeningNotice
    var body: some View {
        ZStack {
            Color.black.opacity(0.26).ignoresSafeArea().onTapGesture { store.screenings.mark(notice) }
            ScreeningPoster(notice: notice) { store.screenings.mark(notice) }
                .shadow(color: .black.opacity(0.25), radius: 26, y: 12)
        }
    }
}

private struct ScreeningPoster: View {
    let notice: ScreeningNotice
    let close: () -> Void
    var body: some View {
        HStack(spacing: 22) {
            if let poster = notice.poster {
                BiliAsyncImage(url: poster, preset: .original, contentMode: .fit, fadeOnLoad: true)
                    .frame(width: 288, height: 386)
                    .background(.black.opacity(0.09)).clipShape(RoundedRectangle(cornerRadius: 18))
            }
            VStack(alignment: .leading, spacing: 15) {
                HStack {
                    ScreenStatus(notice: notice)
                    Spacer()
                    Button("关闭", systemImage: "xmark", action: close)
                        .labelStyle(.iconOnly).buttonStyle(.glass).keyboardShortcut(.cancelAction)
                }
                Text(notice.title).headingFont(.title.bold()).lineLimit(3)
                ScrollView {
                    Text(notice.text).biliFont(.body).lineSpacing(5)
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
                Button {
                    NSWorkspace.shared.open(notice.link)
                    close()
                } label: { Label("查看官方原文与场次", systemImage: "arrow.up.right") }
                    .buttonStyle(.glassProminent).tint(BiliTheme.pink)
            }.frame(width: 346, height: 372)
        }.padding(18)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.55), in: RoundedRectangle(cornerRadius: 30))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 30))
    }
}
