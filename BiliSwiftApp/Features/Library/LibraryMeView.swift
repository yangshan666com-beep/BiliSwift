import BiliCore
import SwiftUI

public struct LibraryMeView: View {
    @Environment(AppStore.self) private var store
    @State private var logout = false
    @State private var visible = false
    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let user = store.currentUser, user.isLogin, let mid = user.mid {
                    profile(user, mid: mid)
#if BILI_ACCOUNT_TEST
                        .onAppear { AccountSmoke.seen.insert("library") }
#endif
                    if let message = store.accountError ?? store.profileError {
                        HStack {
                            Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                            Spacer()
                            Button("重试") { Task { await store.refreshAccountState() } }
                        }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 332 * InterfacePreferences.shared.fontScale), spacing: 18, alignment: .top)], alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 9) {
                            Text("观看与收藏").biliFont(.headline).padding(.leading, 6)
                            VStack(spacing: 0) {
                                entry(.favorites, .favorites)
                                Divider().padding(.leading, 54)
                                entry(.history, .history)
                                Divider().padding(.leading, 54)
                                entry(.watchLater, .watchLater)
                                Divider().padding(.leading, 54)
                                Button { store.selectedTab = .series } label: { entryLabel(.series) }
                                    .buttonStyle(.plain)
                            }.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
                        }
                        VStack(alignment: .leading, spacing: 9) {
                            Text("创作与互动").biliFont(.headline).padding(.leading, 6)
                            VStack(spacing: 0) {
                                entry(.submissions, .space(mid: mid, name: user.uname))
                                Divider().padding(.leading, 54)
                                entry(.following, .following)
                                Divider().padding(.leading, 54)
                                Button { store.openMessages() } label: { entryLabel(.messages) }
                                    .buttonStyle(.plain)
                                Divider().padding(.leading, 54)
                                Button { store.selectedTab = .screenings } label: { entryLabel(.screenings) }
                                    .buttonStyle(.plain)
                            }.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
                        }
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        Text("其他").biliFont(.headline).padding(.leading, 6)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 18) { utilities }
                            VStack(alignment: .leading, spacing: 14) { utilities }
                        }
                        .buttonStyle(.plain).biliFont(.body)
                        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
                    }
                } else {
                    AccountPrompt(title: "登录后查看收藏、历史和投稿").frame(minHeight: 360)
                    SettingsLink { Label("设置", systemImage: "gearshape") }.buttonStyle(.glass)
                }
            }
            .frame(maxWidth: 1060, alignment: .leading)
            .padding(24).padding(.bottom, 54).frame(maxWidth: .infinity, alignment: .leading)
            .opacity(visible ? 1 : 0).offset(y: visible ? 0 : 10)
            .onAppear { withAnimation(BiliMotion.arrival) { visible = true } }
            .onDisappear { visible = false }
        }
        .background {
            ZStack {
                BiliTheme.groupedBackground
                RadialGradient(colors: [BiliTheme.pink.opacity(0.18), .clear], center: .topLeading, startRadius: 10, endRadius: 600)
                RadialGradient(colors: [.indigo.opacity(0.10), .clear], center: .trailing, startRadius: 20, endRadius: 600)
            }.ignoresSafeArea()
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .navigationTitle("我的")
        .pageRefresh("") { await store.refreshAccountState() }
        .confirmationDialog("退出当前账号？", isPresented: $logout) {
            Button("退出登录", role: .destructive) { Task { await store.logout() } }
            Button("取消", role: .cancel) {}
        }
    }

    @ViewBuilder private var utilities: some View {
        SettingsLink { Label("应用设置", systemImage: "gearshape") }
        Button { Task { await store.refreshAccountState() } } label: {
            Label("刷新账号资料", systemImage: "person.crop.circle.badge.clock")
        }.disabled(store.isCheckingAuth)
        Button {
            Task {
                BiliDecodedImageStore.shared.clear()
                await BiliImageCache.shared.clear()
                store.showToast("已清理图片缓存")
            }
        } label: { Label("清理图片缓存", systemImage: "photo.stack") }
        Button(role: .destructive) { logout = true } label: {
            Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right").foregroundStyle(.red)
        }
    }

    private func profile(_ user: NavUserInfo, mid: Int64) -> some View {
        VStack(spacing: 0) {
            ProfileCover(url: store.profile?.topPhotoURL)
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    BiliAsyncImage(url: user.avatarURL, preset: .avatar, fadeOnLoad: true)
                        .frame(width: 80, height: 80).clipShape(Circle())
                        .padding(2).glassEffect(.clear, in: Circle())
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 8) {
                            Text(user.uname ?? "我的账号").biliFont(.title2.bold()).textSelection(.enabled)
                            if let level = user.level_info?.current_level, (0...7).contains(level) { LevelBadge(level: level, senior: user.is_senior_member?.value == 1) }
                            if let vip = user.vipBadgeText {
                                Text(vip).biliFont(.caption.bold()).foregroundStyle(BiliTheme.pink)
                            }
                        }
                        if let sign = store.profile?.sign, !sign.isEmpty {
                            Text(sign).biliFont(.body).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                        Text("UID \(String(mid))").biliFont(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer(minLength: 0)
                    NavigationLink(value: BiliRoute.space(mid: mid, name: user.uname)) {
                        Label("个人主页", systemImage: "person.crop.rectangle")
                    }.buttonStyle(.glassProminent).tint(BiliTheme.pink).fixedSize()
                }
                if store.navStat != nil || user.money != nil {
                    Divider()
                    HStack(spacing: 26) {
                        if let stat = store.navStat {
                            NavigationLink(value: BiliRoute.following) { metric("关注", "\(stat.following)") }
                                .buttonStyle(.plain)
                            metric("粉丝", BiliFormatters.compactCount(stat.follower))
                            metric("动态", "\(stat.dynamic_count)")
                        }
                        Spacer(minLength: 0)
                        if let coins = user.money {
                            metric("硬币", String(format: "%.1f", coins))
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
            .padding(.top, -42)
        }
        .animation(BiliMotion.arrival, value: store.profile?.mid)
    }

    private func metric(_ title: String, _ number: String) -> some View {
        VStack(spacing: 3) {
            Text(number).biliFont(.title3.monospacedDigit().bold())
            Text(title).biliFont(.caption).foregroundStyle(.secondary)
        }
    }

    private func entry(_ item: RootTabView.TabID, _ destination: BiliRoute) -> some View {
        NavigationLink(value: destination) { entryLabel(item) }.buttonStyle(.plain)
    }

    private func entryLabel(_ item: RootTabView.TabID) -> some View {
            HStack(spacing: 12) {
                Image(systemName: item.item.icon)
                    .biliFont(.title3).foregroundStyle(BiliTheme.pink).frame(width: 34, height: 34)
                    .background(BiliTheme.pink.opacity(0.11), in: RoundedRectangle(cornerRadius: 11))
                Text(item == .messages ? "私信与消息" : item.item.title).biliFont(.headline)
                Spacer(minLength: 2)
                if item == .messages, let count = store.unreadMessages?.total, count > 0 {
                    Text("\(count)").biliFont(.caption.bold()).foregroundStyle(BiliTheme.pink)
                }
                Image(systemName: "chevron.right").biliFont(.caption.bold()).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading).contentShape(Rectangle())
    }
}

struct FollowingView: View {
    @Environment(AppStore.self) private var store
    @State private var people: [BiliSpaceService.Following] = []
    @State private var loading = false
    @State private var error: String?
    @State private var page = 0
    @State private var canContinue = true
    @State private var generation = 0

    var body: some View {
        Group {
            if !store.isLoggedIn { AccountPrompt(title: "登录查看关注列表") }
            else {
                List {
                    ForEach(store.pageActions.matches(people) { $0.uname + ($0.sign ?? "") }) { person in
                        NavigationLink(value: BiliRoute.space(mid: person.mid, name: person.uname)) {
                            HStack(spacing: 14) {
                                BiliAsyncImage(url: person.avatarURL, preset: .avatar)
                                    .frame(width: 48, height: 48).clipShape(Circle())
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(person.uname).biliFont(.headline)
                                    if let sign = person.sign, !sign.isEmpty {
                                        Text(sign).biliFont(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                            }.padding(.vertical, 6)
#if BILI_ACCOUNT_TEST
                            .onAppear { AccountSmoke.seen.insert("following") }
#endif
                        }
                    }
                    if loading { ProgressView().frame(maxWidth: .infinity) }
                    else if let error {
                        Text(error).foregroundStyle(.secondary)
                        Button("重试") { Task { await load(reset: page == 0) } }
                    } else if people.isEmpty {
                        ContentUnavailableView("还没有关注 UP 主", systemImage: "person.2")
                    } else if canContinue {
                        Button("加载更多") { Task { await load(reset: false) } }
                    }
                }
            }
        }
        .navigationTitle("我的关注")
        .pageRefresh("关注") { await load(reset: true) }
        .task(id: store.currentUser?.mid) { await load(reset: true) }
    }

    private func load(reset: Bool) async {
        if reset { generation &+= 1; people = []; page = 0; loading = false }
        guard let mid = store.currentUser?.mid, store.isLoggedIn, !loading else { return }
        let ticket = generation
        loading = true
        error = nil
        defer { if ticket == generation { loading = false } }
        do {
            let response = try await store.spaceService.fetchFollowing(mid: mid, page: page + 1)
            guard ticket == generation, !Task.isCancelled else { return }
            var seen = Set(people.map(\.id))
            let fresh = response.items.filter { seen.insert($0.id).inserted }
            people += fresh
            page += 1
            canContinue = !fresh.isEmpty && people.count < response.total
        } catch {
            if ticket == generation, !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

struct ProfileCover: View {
    let url: URL?
    var body: some View {
        LinearGradient(colors: [BiliTheme.pink.opacity(0.33), .purple.opacity(0.14), .cyan.opacity(0.18)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .aspectRatio(5.3, contentMode: .fit).frame(minHeight: 124, maxHeight: 226)
            .frame(maxWidth: .infinity)
            .overlay {
                if let url { BiliAsyncImage(url: url, preset: .banner, fadeOnLoad: true) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .accessibilityHidden(true)
    }
}
