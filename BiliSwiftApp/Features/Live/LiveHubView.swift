import BiliCore
import SwiftUI

/// Bilibili Web Live Hub (`直播`) with area tabs and live HLS room navigation.
public struct LiveHubView: View {
    struct LiveArea: Identifiable, Hashable {
        let id: Int
        let name: String
        static let all: [LiveArea] = [
            LiveArea(id: 0, name: "热门"),
            LiveArea(id: 2, name: "网游"),
            LiveArea(id: 3, name: "手游"),
            LiveArea(id: 6, name: "单机游戏"),
            LiveArea(id: 1, name: "娱乐"),
            LiveArea(id: 9, name: "虚拟主播"),
            LiveArea(id: 11, name: "知识"),
            LiveArea(id: 10, name: "生活")
        ]
    }

    @Environment(AppStore.self) private var appStore

    @State private var selectedArea: LiveArea = LiveArea.all[0]
    @State private var rooms: [BiliLiveRoom] = []
    @State private var page = 1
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
                if let errorMessage, rooms.isEmpty {
                    ContentUnavailableView("直播列表加载失败", systemImage: "dot.radiowaves.left.and.right", description: Text(errorMessage))
                        .padding(.top, 60)
                } else {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(appStore.pageActions.matches(rooms) { $0.title + $0.uname }) { room in
                            NavigationLink(value: BiliRoute.live(room: room)) {
                                liveCard(room)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }

                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
            .padding(.bottom, 20)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .background(BiliTheme.ambientCanvas)
        .navigationTitle("直播")
        .toolbar {
            ToolbarItem(placement: .principal) {
                BiliToolbarSections(label: "直播分区", selection: $selectedArea, values: LiveArea.all) { $0.name }
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .pageRefresh(selectedArea.name) { await load() }
        .task(id: selectedArea.id) {
            await load()
        }
    }

    private func liveCard(_ room: BiliLiveRoom) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottom) {
                BiliAspectImage(url: room.coverURL, aspectRatio: 16 / 10, cornerRadius: 10)

                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack {
                    Text(room.areaName)
                        .biliFont(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(BiliTheme.pink.opacity(0.9), in: Capsule())
                    Spacer()
                    Label(room.onlineText, systemImage: "eye.fill")
                        .biliFont(.caption2)
                        .labelStyle(CompactIconLabelStyle())
                }
                .foregroundStyle(.white)
                .padding(8)
            }

            HStack(spacing: 8) {
                BiliAsyncImage(url: room.avatarURL, preset: .avatar)
                    .frame(width: 28, height: 28)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(room.title)
                        .biliFont(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(room.uname)
                        .biliFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(8)
        .background(BiliTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14))
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            page = 1
            rooms = try await appStore.liveService.fetchLiveRooms(parentAreaID: selectedArea.id, page: page)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Live streaming room player using Bilibili Web HLS stream (`getRoomPlayInfo`).
public struct LiveRoomView: View {
    @Environment(AppStore.self) private var appStore

    public let roomID: Int64
    public let room: BiliLiveRoom?
    public let titleHint: String?

    @State private var playerController = BiliPlayerController()
    @State private var qualityText = "原画"
    @State private var isLive = true
    @State private var errorMessage: String?

    public init(roomID: Int64, room: BiliLiveRoom? = nil, titleHint: String? = nil) {
        self.roomID = roomID
        self.room = room
        self.titleHint = titleHint
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BiliVideoPlayerView(controller: playerController, isLive: true)

                HStack(spacing: 12) {
                    if let avatar = room?.avatarURL {
                        BiliAsyncImage(url: avatar, preset: .avatar)
                            .frame(width: 48, height: 48)
                            .clipShape(Circle())
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(room?.title ?? titleHint ?? "直播间 \(roomID)")
                            .biliFont(.title3.bold())
                        HStack(spacing: 10) {
                            if let uname = room?.uname {
                                Text(uname).biliFont(.subheadline).foregroundStyle(.secondary)
                            }
                            Text("房间号 \(roomID)")
                                .biliFont(.caption.monospaced())
                                .foregroundStyle(.tertiary)
                            Text(qualityText)
                                .biliFont(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(BiliTheme.pink.opacity(0.15), in: Capsule())
                                .foregroundStyle(BiliTheme.pink)
                        }
                    }
                    Spacer()
                    if let uid = room?.uid, uid > 0 {
                        NavigationLink(value: BiliRoute.space(mid: uid, name: room?.uname)) {
                            Text("主播空间")
                        }
                        .buttonStyle(.glass)
                    }
                }
                .padding(14)
                .background(BiliTheme.cardBackground, in: RoundedRectangle(cornerRadius: 16))

                if let errorMessage {
                    Text(errorMessage)
                        .biliFont(.caption)
                        .foregroundStyle(.red)
                } else if !isLive {
                    ContentUnavailableView("主播当前未开播", systemImage: "moon.zzz")
                }
            }
            .padding(16)
        }
        .background(BiliTheme.ambientCanvas)
        .navigationTitle(room?.uname ?? titleHint ?? "直播间")
        .pageRefresh("") { await loadLiveStream() }
        .task(id: roomID) {
            await loadLiveStream()
        }
        .onDisappear {
            playerController.teardown()
        }
    }

    private func loadLiveStream() async {
        errorMessage = nil
        do {
            let info = try await appStore.liveService.fetchRoomPlayInfo(roomID: roomID)
            guard !Task.isCancelled else { return }
            isLive = info.isLive
            qualityText = info.qualityDescription
            if let hlsURL = info.hlsURL, info.isLive {
                playerController.playLive(url: hlsURL, roomID: roomID, appStore: appStore)
            } else if info.isLive {
                errorMessage = "未获取到可用的 HLS 直播流地址"
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
