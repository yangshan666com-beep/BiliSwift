import AVFoundation
import Foundation

/// Builds `AVPlayerItem` instances for Bilibili Web progressive MP4 (`durl`), DASH (`dash`), and Live HLS streams
/// with browser media headers attached.
public final class BiliMediaAssetFactory: Sendable {
    public init() {}

    /// Creates an `AVURLAsset` configured with Bilibili Web headers.
    public func makeAsset(url: URL, headers: [String: String]) -> AVURLAsset {
        AVURLAsset(
            url: url,
            options: [
                "AVURLAssetHTTPHeaderFieldsKey": headers
            ]
        )
    }

    /// Validate MP4 metadata only. Never construct a second player or decode
    /// two soundtracks while the requested DASH rendition is starting.
    @concurrent public func prepareProgressiveAsset(
        from segment: PlayURLResult.DURLSegment, headers: [String: String]
    ) async -> AVURLAsset? {
        let sources = segment.sources.prefix(3)
        guard !sources.isEmpty, !Task.isCancelled else { return nil }
        return await withTaskGroup(of: AVURLAsset?.self) { group in
            for (index, url) in sources.enumerated() {
                group.addTask {
                    if index > 0 {
                        do { try await Task.sleep(for: .milliseconds(index * 220)) }
                        catch { return nil }
                    }
                    guard !Task.isCancelled else { return nil }
                    let asset = self.makeAsset(url: url, headers: headers)
                    let timeout = Task {
                        do { try await Task.sleep(for: .seconds(4)) } catch { return }
                        asset.cancelLoading()
                    }
                    defer { timeout.cancel() }
                    return await withTaskCancellationHandler {
                        guard let (playable, duration) = try? await asset.load(.isPlayable, .duration),
                              playable, duration.seconds.isFinite, duration.seconds > 0,
                              !Task.isCancelled else { return nil }
                        return asset
                    } onCancel: {
                        asset.cancelLoading()
                    }
                }
            }
            for await result in group {
                if let result {
                    group.cancelAll()
                    return result
                }
            }
            return nil
        }
    }

    /// Creates an `AVPlayerItem` from a `PlayURLResult`, preferring DASH when requested and available,
    /// with seamless fallback to progressive MP4 (`durl`).
    public func makePlayerItem(
        from playURL: PlayURLResult,
        preferredQuality: Int,
        preferDASH: Bool,
        headers: [String: String]
    ) async throws -> (item: AVPlayerItem, loader: BiliDASHResourceLoader?, resolvedQuality: Int) {
        if preferDASH,
           let dash = playURL.dash,
           let videos = dash.video, !videos.isEmpty,
           let audios = dash.audio, !audios.isEmpty {
            let available = videos.filter { $0.codecid == 7 || $0.codecid == 12 }
            let quality = available.map(\.id).filter { $0 <= preferredQuality }.max() ?? available.map(\.id).min()
            let variants = available.filter { $0.id == quality }
            if let video = variants.first(where: { $0.codecid == 7 }) ?? variants.first,
               let audio = audios.max(by: { ($0.bandwidth ?? 0) < ($1.bandwidth ?? 0) }) {
                async let videoList = DASHIndex.playlist(for: video, headers: headers)
                async let audioList = DASHIndex.playlist(for: audio, headers: headers)
                let loader = try await BiliDASHResourceLoader(videoStream: video, audioStream: audio,
                                                              videoList: videoList, audioList: audioList)
                let masterURL = loader.baseURL.appendingPathComponent("master.m3u8")
                let asset = AVURLAsset(
                    url: masterURL,
                    options: ["AVURLAssetHTTPHeaderFieldsKey": headers]
                )
                asset.resourceLoader.setDelegate(loader, queue: loader.queue)
                return (AVPlayerItem(asset: asset), loader, video.id)
            }
        }

        if let firstDurl = playURL.durl?.first,
           let streamURL = firstDurl.sources.first {
            let asset = makeAsset(url: streamURL, headers: headers)
            return (AVPlayerItem(asset: asset), nil, playURL.quality)
        }

        throw BiliError.unsupportedStream("当前画质未返回可播放的视频流地址")
    }
}

/// Serves an in-memory HLS fMP4 master & media playlist so AVPlayer natively muxes Bilibili DASH video + audio tracks.
public final class BiliDASHResourceLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    public let queue = DispatchQueue(label: "com.biliswift.dash.loader")

    let baseURL = URL(string: "bili-dash://bilibili.local/\(UUID().uuidString)/")!
    private let videoStream: PlayURLResult.DASHStream
    private let audioStream: PlayURLResult.DASHStream
    private let videoList: String
    private let audioList: String

    init(videoStream: PlayURLResult.DASHStream, audioStream: PlayURLResult.DASHStream,
         videoList: String, audioList: String) {
        self.videoStream = videoStream
        self.audioStream = audioStream
        self.videoList = videoList
        self.audioList = audioList
    }

    public func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let url = loadingRequest.request.url, url.scheme == "bili-dash" else {
            return false
        }

        let manifest: String
        switch url.lastPathComponent {
        case "master.m3u8":
            manifest = buildMasterPlaylist()
        case "video.m3u8":
            manifest = videoList
        case "audio.m3u8":
            manifest = audioList
        default:
            loadingRequest.finishLoading(with: BiliError.invalidURL(url.absoluteString))
            return true
        }

        let data = Data(manifest.utf8)
        if let info = loadingRequest.contentInformationRequest {
            info.contentType = "public.m3u-playlist"
            info.contentLength = Int64(data.count)
            info.isByteRangeAccessSupported = false
        }
        loadingRequest.dataRequest?.respond(with: data)
        loadingRequest.finishLoading()
        return true
    }

    private func buildMasterPlaylist() -> String {
        let width = videoStream.width ?? 1920
        let height = videoStream.height ?? 1080
        let bandwidth = (videoStream.bandwidth ?? 2_500_000) + (audioStream.bandwidth ?? 128_000)
        let vCodec = videoStream.codecs ?? "avc1.640028"
        let aCodec = audioStream.codecs ?? "mp4a.40.2"

        return """
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="Default",DEFAULT=YES,AUTOSELECT=YES,URI="\(baseURL.absoluteString)audio.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=\(bandwidth),RESOLUTION=\(width)x\(height),CODECS="\(vCodec),\(aCodec)",AUDIO="audio"
        \(baseURL.absoluteString)video.m3u8
        """
    }
}

/// The MP4 'sidx' box supplies exact durations and byte offsets for each
/// fragment. Treating the whole file as one HLS segment delays startup and
/// breaks seeking on long videos.
enum DASHIndex {
    struct Fragment: Equatable {
        let offset: Int
        let length: Int
        let duration: Double
    }

    private static let invalid = BiliError.unsupportedStream("DASH 分段索引无效")
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 6
        return URLSession(configuration: config)
    }()

    private static func range(_ value: String?) throws -> ClosedRange<Int> {
        let parts = value?.split(separator: "-") ?? []
        guard parts.count == 2, let start = Int(parts[0]), let end = Int(parts[1]),
              start >= 0, end >= start, end < 4_000_000 else { throw invalid }
        return start...end
    }

    @concurrent static func playlist(for stream: PlayURLResult.DASHStream, headers: [String: String]) async throws -> String {
        let initRange = try range(stream.segment_base?.initialization)
        let index = try range(stream.segment_base?.index_range)
        var seen = Set<URL>()
        let candidates = ([stream.resolvedURL].compactMap { $0 } + stream.backupURLs)
            .filter { $0.scheme == "https" && $0.host != nil && seen.insert($0).inserted }
        let primary = candidates.filter { $0.host?.hasSuffix(".bilivideo.com") == true }
        let urls = primary + candidates.filter { !primary.contains($0) }
        // Each probe only reads the index. A healthy primary normally finishes
        // before a backup starts. The selected URL supplies *all* byte ranges.
        let winner = await withTaskGroup(of: (URL, [Fragment])?.self) { group -> (URL, [Fragment])? in
            for (order, url) in urls.prefix(3).enumerated() {
                group.addTask {
                    do {
                        if order > 0 { try await Task.sleep(for: .milliseconds(order * 300)) }
                        try Task.checkCancellation()
                        return (url, try await readIndex(url: url, headers: headers, index: index))
                    } catch {
                        return nil
                    }
                }
            }
            for await result in group {
                if let result { group.cancelAll(); return result }
            }
            return nil as (URL, [Fragment])?
        }
        try Task.checkCancellation()
        guard let (url, segments) = winner else { throw BiliError.unsupportedStream("无法读取 DASH 分段索引") }
        let target = Int(ceil(segments.map(\.duration).max() ?? 1))
        let uri = url.absoluteString
        var list = """
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-TARGETDURATION:\(target)
        #EXT-X-MEDIA-SEQUENCE:0
        #EXT-X-PLAYLIST-TYPE:VOD
        #EXT-X-MAP:URI="\(uri)",BYTERANGE="\(initRange.count)@\(initRange.lowerBound)"

        """
        for entry in segments {
            list += "#EXTINF:\(entry.duration),\n#EXT-X-BYTERANGE:\(entry.length)@\(entry.offset)\n\(uri)\n"
        }
        return list + "#EXT-X-ENDLIST\n"
    }

    private static func readIndex(url: URL, headers: [String: String], index: ClosedRange<Int>) async throws -> [Fragment] {
        var request = URLRequest(url: url)
        request.allHTTPHeaderFields = headers
        request.setValue("bytes=\(index.lowerBound)-\(index.upperBound)", forHTTPHeaderField: "Range")
        let (bytes, response) = try await session.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 206 else { throw invalid }
        var data = Data(capacity: index.count)
        for try await byte in bytes {
            data.append(byte)
            if data.count == index.count { break }
        }
        try Task.checkCancellation()
        return try parse(data, offset: index.lowerBound)
    }

    static func parse(_ data: Data, offset: Int) throws -> [Fragment] {
        var cursor = data.startIndex
        func read(_ count: Int) throws -> Int {
            guard count <= data.endIndex - cursor else { throw invalid }
            var value: UInt64 = 0
            for _ in 0..<count {
                value = value << 8 | UInt64(data[cursor])
                cursor += 1
            }
            guard let exact = Int(exactly: value) else { throw invalid }
            return exact
        }
        let size = try read(4)
        guard offset >= 0, offset < 4_000_000, size == data.count, try read(4) == 0x73696478 else { throw invalid }
        let version = try read(1)
        guard version <= 1 else { throw invalid }
        _ = try read(3) // flags
        _ = try read(4) // reference ID
        let timescale = try read(4)
        guard timescale > 0 else { throw invalid }
        let fieldWidth = version == 0 ? 4 : 8
        _ = try read(fieldWidth)
        let firstOffset = try read(fieldWidth)
        guard firstOffset < Int.max - offset - size else { throw invalid }
        var position = offset + size + firstOffset
        _ = try read(2)
        let count = try read(2)
        guard count > 0, count * 12 == data.endIndex - cursor else { throw invalid }
        var result: [Fragment] = []
        for _ in 0..<count {
            let length = try read(4)
            let duration = try read(4)
            _ = try read(4) // SAP
            guard length > 0, length < 0x80000000, length <= Int.max - position, duration > 0 else { throw invalid }
            result.append(.init(offset: position, length: length, duration: Double(duration) / Double(timescale)))
            position += length
        }
        return result
    }
}
