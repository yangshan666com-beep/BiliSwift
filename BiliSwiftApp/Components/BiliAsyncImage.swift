import AppKit
import BiliCore
import ImageIO
import SwiftUI

/// Thumbnail preset that leverages Bilibili `hdslb.com` CDN server-side WebP resizing
/// and background `ImageIO` downsampling for the scrolling grid.
public enum BiliImagePreset: Sendable {
    case card       // 16:10 / 16:9 video covers
    case poster     // 3:4 bangumi posters
    case avatar     // small circular avatars
    case banner     // wide space header banners
    case original

    var maxPixelDimension: CGFloat {
        switch self {
        case .card: return 640
        case .poster: return 480
        case .avatar: return 128
        case .banner: return 1280
        case .original: return 1600
        }
    }

    public func resizedURL(from url: URL) -> URL {
        guard let host = url.host(), host == "hdslb.com" || host.hasSuffix(".hdslb.com") else { return url }
        let abs = url.absoluteString
        guard !abs.contains("@"), !abs.contains("?") else { return url }
        let suffix: String
        switch self {
        case .card: suffix = "@640w_360h_1c.webp"
        case .poster: suffix = "@360w_480h_1c.webp"
        case .avatar: suffix = "@120w_120h_1c.webp"
        case .banner: suffix = "@1280w_300h_1c.webp"
        case .original: return url
        }
        return URL(string: abs + suffix) ?? url
    }
}

/// Fast synchronous `NSCache` of already-decoded `CGImage`s (direct Metal texture path, zero `NSImage` wrapper overhead)
/// so scrolling back over cards and Hero Zoom transitions hit on frame 0 with zero flicker.
public final class BiliDecodedImageStore: @unchecked Sendable {
    public static let shared = BiliDecodedImageStore()

    private let cache: NSCache<NSURL, CGImage> = {
        let c = NSCache<NSURL, CGImage>()
        c.countLimit = 500
        c.totalCostLimit = 160 * 1024 * 1024
        return c
    }()

    public func cgImage(for resolvedURL: URL) -> CGImage? {
        cache.object(forKey: resolvedURL as NSURL)
    }

    public func cgImage(forOriginalURL originalURL: URL?, preset: BiliImagePreset = .card) -> CGImage? {
        guard let originalURL else { return nil }
        let resized = preset.resizedURL(from: originalURL)
        return cache.object(forKey: resized as NSURL) ?? cache.object(forKey: originalURL as NSURL)
    }

    public func store(_ image: CGImage, for url: URL) {
        let cost = image.bytesPerRow * image.height
        cache.setObject(image, forKey: url as NSURL, cost: cost)
    }

    public func clear() {
        cache.removeAllObjects()
    }

    public func prefetch(url: URL?, preset: BiliImagePreset = .card) {
        guard let url, cgImage(forOriginalURL: url, preset: preset) == nil else { return }
        Task(priority: .utility) { await prefetchAsync(url: url, preset: preset) }
    }

    @discardableResult
    public func prefetchAsync(url: URL?, preset: BiliImagePreset = .card) async -> CGImage? {
        guard let url else { return nil }
        let resolved = preset.resizedURL(from: url)
        if let image = cgImage(for: resolved) { return image }
        return await BiliImagePrefetchGate.shared.image(resolved, original: url, maxPixelSize: preset.maxPixelDimension)
    }

    /// Downsamples & decodes image bytes off the main thread using `ImageIO`.
    public nonisolated static func decodeDownsampled(data: Data, maxPixelSize: CGFloat) -> CGImage? {
        let cfData = data as CFData
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(cfData, sourceOpts as CFDictionary) else {
            return NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) {
            return cgImage
        }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}

/// Referer-aware, synchronously memory-cached, background-decoded async image for Bilibili `hdslb.com` CDN.
public struct BiliAsyncImage<Placeholder: View>: View {
    private let originalURL: URL?
    private let resolvedURL: URL?
    private let preset: BiliImagePreset
    private let contentMode: ContentMode
    private let placeholder: () -> Placeholder
    private let fadeOnLoad: Bool

    @State private var loadedImage: CGImage?
    @State private var imageURL: URL?
    @State private var failed = false

    public init(
        url: URL?,
        preset: BiliImagePreset = .card,
        contentMode: ContentMode = .fill,
        fadeOnLoad: Bool = false,
        @ViewBuilder placeholder: @escaping () -> Placeholder = {
            Rectangle().fill(.quaternary)
        }
    ) {
        let effectiveURL = url.map { preset.resizedURL(from: $0) }
        self.originalURL = url
        self.resolvedURL = effectiveURL
        self.preset = preset
        self.contentMode = contentMode
        self.placeholder = placeholder
        self.fadeOnLoad = fadeOnLoad
        if let effectiveURL, let cached = BiliDecodedImageStore.shared.cgImage(for: effectiveURL) {
            _loadedImage = State(initialValue: cached)
            _imageURL = State(initialValue: effectiveURL)
        }
    }

    public var body: some View {
        Group {
            if imageURL == resolvedURL, let loadedImage {
                Image(decorative: loadedImage, scale: 1.0)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
#if BILI_ACCOUNT_TEST
                    .onAppear {
                        if preset == .banner { AccountSmoke.seen.insert("banner rendered") }
                        if preset == .avatar { AccountSmoke.seen.insert("avatar rendered") }
                    }
#endif
            } else {
                placeholder()
                    .overlay {
                        if failed {
                            Image(systemName: "photo")
                                .foregroundStyle(.tertiary)
                        }
                    }
            }
        }
        .task(id: resolvedURL) {
            await loadIfNeeded()
        }
    }

    private func loadIfNeeded() async {
        guard let url = resolvedURL else {
            loadedImage = nil
            return
        }
        if imageURL == url, loadedImage != nil { return }
        failed = false
        // Give new text and geometry the first commit. Cells that pass
        // through the viewport during a fast scroll cancel before decoding.
        if preset == .card, BiliDecodedImageStore.shared.cgImage(for: url) == nil {
            do { try await Task.sleep(for: .milliseconds(32)) } catch { return }
        }
        guard !Task.isCancelled else { return }
        let image = await BiliDecodedImageStore.shared.prefetchAsync(url: originalURL, preset: preset)
        guard !Task.isCancelled else { return }
#if BILI_TEST
        if preset == .card, image != nil { ExperienceCheck.note("cover loaded") }
#endif
        withAnimation(fadeOnLoad ? BiliMotion.arrival : nil) {
            imageURL = url
            loadedImage = image
            failed = image == nil
        }
    }
}

/// Strictly bounded aspect-ratio image box with single-pass clipping (zero redundant clip masks).
public struct BiliAspectImage: View {
    public let url: URL?
    public let aspectRatio: CGFloat
    public let cornerRadius: CGFloat
    public let preset: BiliImagePreset

    public init(
        url: URL?,
        aspectRatio: CGFloat = 16 / 10,
        cornerRadius: CGFloat = 10,
        preset: BiliImagePreset = .card
    ) {
        self.url = url
        self.aspectRatio = aspectRatio
        self.cornerRadius = cornerRadius
        self.preset = preset
    }

    public var body: some View {
        Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                BiliAsyncImage(url: url, preset: preset, contentMode: .fill)
            }
            .modifier(OptionalRoundedClipModifier(cornerRadius: cornerRadius))
    }
}

/// Hover, staging and the visible row await the same network *and* ImageIO work.
private actor BiliImagePrefetchGate {
    static let shared = BiliImagePrefetchGate()
    private var work: [URL: Task<CGImage?, Never>] = [:]
    private var pending: [CheckedContinuation<Void, Never>] = []

    private func complete(_ url: URL) {
        work[url] = nil
        completeWaitingCell()
    }
    // A resumed cell can have disappeared or become a cache hit. Pass the
    // vacant slot along in both cases, without starting more network work.
    private func completeWaitingCell() {
        if work.count < 6 && !pending.isEmpty { pending.removeFirst().resume() }
    }

    func image(_ url: URL, original: URL, maxPixelSize: CGFloat) async -> CGImage? {
        let store = BiliDecodedImageStore.shared
        while true {
            guard !Task.isCancelled else { completeWaitingCell(); return nil }
            if let image = store.cgImage(for: url) { completeWaitingCell(); return image }
            if let task = work[url] { completeWaitingCell(); return await task.value }
            if work.count < 6 { break }
            await withCheckedContinuation { pending.append($0) }
        }
        let task = Task.detached(priority: maxPixelSize == 640 ? .utility : .userInitiated) { () -> CGImage? in
            // The CDN may not offer the requested rendition. Retry the original
            // once and cache the downsampled result under this preset only.
            for candidate in url == original ? [url] : [url, original] {
                guard let data = try? await BiliImageCache.shared.imageData(for: candidate),
                      let image = BiliDecodedImageStore.decodeDownsampled(data: data, maxPixelSize: maxPixelSize)
                else { continue }
                store.store(image, for: url)
                return image
            }
            return nil
        }
        work[url] = task
        defer { complete(url) }
        return await task.value
    }
}

private struct OptionalRoundedClipModifier: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        if cornerRadius > 0 {
            content.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            content.clipped()
        }
    }
}
