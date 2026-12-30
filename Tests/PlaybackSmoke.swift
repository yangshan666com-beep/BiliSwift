import AppKit
import AVFoundation
import BiliCore

/// Run against real, anonymously available videos. No account writes or system volume changes.
@main @MainActor
struct PlaybackSmoke {
    enum Failure: Error { case stalled(String), assertion(String) }

    static func main() async {
        _ = NSApplication.shared
        do { try await run() }
        catch let error as Failure { log("FAIL \(error)"); exit(1) }
        catch { log("FAIL \(error.localizedDescription)"); exit(1) }
    }

    static func log(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    static func run() async throws {
        let client = BiliAPIClient(cookieStore: BiliCookieStore(persistent: false))
        let store = AppStore(apiClient: client)
        let ids = Array(CommandLine.arguments.dropFirst())
        guard ids.count >= 2 else { throw Failure.assertion("Supply at least two BV IDs") }
        var views: [VideoViewInfo] = []
        for id in ids {
            let detail = try await store.videoService.fetchVideoDetail(bvid: id)
            views.append(detail.view)
        }

        let a = BiliPlayerController()
        let b = BiliPlayerController()
        let controllers = [a, b]
        for player in controllers { player.toggleMute() }

        func play(_ controller: BiliPlayerController, _ video: VideoViewInfo, dash: Bool = true) {
            controller.playVideo(bvid: video.bvid, aid: video.aid, cid: video.cid, quality: 64,
                                 preferDASH: dash, appStore: store)
        }

        func verify(_ condition: Bool, _ label: String) throws {
            guard condition else { throw Failure.assertion(label) }
            log("PASS \(label)")
        }

        func progressing(_ controller: BiliPlayerController, _ video: VideoViewInfo) async throws {
            for i in 1...240 {
                try await Task.sleep(for: .milliseconds(100))
                guard controllers.filter({ $0.player.currentItem != nil }).count <= 1 &&
                        controllers.filter({ $0.player.rate > 0 }).count <= 1 else { throw Failure.assertion("two active items") }
                if let error = controller.streamError { throw Failure.stalled(error) }
                let position = controller.player.currentTime().seconds
                if i % 20 == 0 {
                    let url = (controller.player.currentItem?.asset as? AVURLAsset)?.url.host() ?? "-"
                    log("WAIT \(video.bvid) \(i/10)s host \(url), item \(controller.player.currentItem?.status.rawValue ?? -1), transport \(controller.player.timeControlStatus.rawValue), position \(position), DASH \(controller.usingDASH)")
                }
                if position.isFinite, position > 0.35, controller.player.timeControlStatus == .playing {
                    try verify(abs(controller.clock.duration - Double(video.duration)) < 3,
                               "\(video.bvid) duration \(Int(controller.clock.duration))s, playback advancing, elapsed \(i * 100)ms, DASH \(controller.usingDASH)")
                    return
                }
            }
            throw Failure.stalled(video.bvid)
        }

        a.setPresentationReady(false)
        play(a, views[0])
        try await Task.sleep(for: .milliseconds(800))
        try verify(a.player.rate == 0, "no playback before presentation")
        a.setPresentationReady(true)
        try await progressing(a, views[0])
        a.player.pause()
        for _ in 0..<20 where a.showsPause { try await Task.sleep(for: .milliseconds(20)) }
        try verify(!a.showsPause && !a.isPlaying, "native transport pause reflected in UI")
        a.togglePlayPause()
        try verify(a.player.rate > 0 && a.showsPause, "resume without icon delay")
        a.togglePlayPause()
        try verify(a.player.rate == 0 && !a.wantsPlayback && !a.showsPause, "pause")
        let v = views[0]
        let cid = v.cid
        let original = a.player.currentItem
        let fallback = try await store.videoService.fetchPlayURL(
            bvid: v.bvid, cid: cid, quality: 64, preferDASH: false)
        guard let segment = fallback.durl?.first else { throw Failure.assertion("missing MP4 sample") }
        let factory = BiliMediaAssetFactory()
        let headers = await client.mediaHTTPHeaders(referer: "https://www.bilibili.com/video/\(v.bvid)/")
        let backup = await factory.prepareProgressiveAsset(from: segment, headers: headers)
        try verify(backup.map { segment.sources.contains($0.url) } == true,
                   "standby AVURLAsset has playable metadata from this exact video")
        let cancelled = Task {
            await factory.prepareProgressiveAsset(from: segment, headers: headers)
        }
        cancelled.cancel()
        let outcome = await cancelled.value
        try verify(outcome == nil && a.player.currentItem === original && b.player.currentItem == nil &&
                   !a.wantsPlayback && a.player.rate == 0, "cancelled standby cannot replace paused player or start audio")
        func verifyScrub(_ paused: Bool) async throws {
            for t in [7.0, 84.0, 36.5, 12.0, 74.0, 22.0] {
                a.seek(to: t)
                try verify(a.clock.seekTarget == t && a.clock.currentTime == t, "pinned target \(t)")
                try await Task.sleep(for: .milliseconds(11))
            }
            var landed = false
            var samples = 0
            for _ in 0..<820 {
                try await Task.sleep(for: .milliseconds(8))
                samples += 1
                let t = a.clock.currentTime
                if let target = a.clock.seekTarget {
                    guard target == 22, t == target else { throw Failure.assertion("seek moved before landing") }
                } else {
                    guard t >= 21.9 && t < 26 && abs(a.player.currentTime().seconds-t) < 0.65 else {
                        throw Failure.assertion("stale playback time \(t)")
                    }
                    if landed && samples > 80 { break }
                    landed = true
                }
            }
            try verify(landed && a.wantsPlayback == !paused, "last of six seeks stable \(samples) samples, paused \(paused)")
        }
        try await verifyScrub(true)
        a.togglePlayPause()
        try await verifyScrub(false)
        a.togglePlayPause()
        let quality = a.currentQuality
        let size = a.player.currentItem?.presentationSize ?? .zero
        log("INITIAL quality \(quality), size \(size)")
        let samples = a.previewSource
        let first = await samples?.image(at: 4)
        let middle = await samples?.image(at: 45)
        try verify(first != nil && middle != nil && first !== middle, "different timeline images decoded")
        if let variant = a.availableQualities.last(where: { $0.quality < quality }) {
            a.seek(to: 28)
            for _ in 0..<100 {
                if a.clock.seekTarget == nil && abs(a.player.currentTime().seconds - 28) < 0.6 { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            func change(_ q: Int, paused: Bool) async throws {
                let from = a.player.currentTime().seconds
                a.changeQuality(bvid: v.bvid, aid: v.aid, cid: cid, quality: q, dash: true, appStore: store)
                for _ in 0..<160 {
                    try await Task.sleep(for: .milliseconds(100))
                    if let item = a.player.currentItem, item.status == .readyToPlay, a.currentQuality == q,
                       !a.qualityChanging, item.presentationSize.width > 0, abs(a.player.currentTime().seconds - from) < 3,
                       paused ? a.player.rate == 0 : a.player.timeControlStatus == .playing {
                        let after = item.presentationSize
                        try verify(paused ? after.width < size.width : after == size,
                            "quality \(q), \(after), \(from)s → \(a.player.currentTime().seconds)s, paused \(paused)")
                        return
                    }
                }
                throw Failure.assertion("quality \(q), observed \(a.currentQuality) \(a.videoSize) \(a.player.currentTime().seconds)s, \(a.streamError ?? "-")")
            }
            try verify(abs(a.player.currentTime().seconds - 28) < 0.6, "paused exact seek")
            try await change(variant.quality, paused: true)
            a.togglePlayPause()
            try await change(quality, paused: false)
        } else { throw Failure.assertion("sample missing a second quality") }
        for _ in 0..<8 { a.togglePlayPause() }
        try verify(a.wantsPlayback && a.player.rate > 0, "eight rapid play/pause clicks")
        a.suspendForTransition()
        try verify(a.player.rate == 0 && a.player.currentItem != nil, "silent return retains video")
        a.setPresentationReady(true)
        for video in views.dropFirst() {
            let old = a.player.currentItem
            play(a, video)
            try verify(a.player.currentItem == nil && a.player.rate == 0 && old != nil, "synchronous item removal")
            try await progressing(a, video)
        }

        for index in 0..<6 {
            play(controllers[index % 2], views[index % views.count])
            try await Task.sleep(for: .milliseconds(45))
        }
        play(b, views[0])
        try await progressing(b, views[0])
        try verify(a.player.currentItem == nil && a.player.rate == 0, "late responses cannot regain ownership")
        b.seek(to: b.clock.duration + 120)
        try verify(b.clock.currentTime == b.clock.duration, "seek clamped to duration")
        play(a, views[1], dash: false)
        try await progressing(a, views[1])
        try verify(b.player.currentItem == nil, "prior player silent after protocol switch")
        play(a, views[0])
        a.teardown()
        b.teardown()
        try await Task.sleep(for: .seconds(1))
        try verify(controllers.allSatisfy { $0.player.currentItem == nil && $0.player.rate == 0 }, "no item after interrupted load and teardown")
    }
}
