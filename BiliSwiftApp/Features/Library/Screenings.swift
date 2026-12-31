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
    private(set) var sessionVisible = false
    var presented: ScreeningNotice?
    var inspected: ScreeningNotice?
    var sourcePoint: CGPoint?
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

    func accept(_ incoming: [ScreeningNotice], alerts: Bool, now: Date = .now) {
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
                return now.timeIntervalSince(date) < 7 * 86400 && date <= now
            }
        }
        if presented != nil { sessionVisible = true }
        let newlySeen = incoming.compactMap { seen.insert($0.id).inserted ? $0.id : nil }
        defaults.set(Array((newlySeen + (previous ?? [])).prefix(600)), forKey: key)
    }
#if BILI_TEST
    // Exercise detection with a recorded public event at its publication date.
    func baseline(excluding event: ScreeningNotice) {
        presented = nil
        sessionVisible = false
        read.remove(event.id)
        defaults.set(rows.filter { $0.id != event.id }.map(\.id), forKey: "screenings.seen")
    }
#endif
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
    private func open(_ notice: ScreeningNotice) {
        let events = store.screenings
        guard events.inspected == nil else { return }
        if let host = store.hero.host, let event = NSApp.currentEvent,
           event.window === host.window, event.type == .leftMouseUp || event.type == .leftMouseDown {
            events.sourcePoint = host.convert(event.locationInWindow, from: nil)
        } else { events.sourcePoint = nil }
        store.searchPresented = false
        events.inspected = notice
    }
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
                ForEach(store.pageActions.matches(notices.rows) { $0.title + $0.text }) { notice in
                    Button {
                        open(notice)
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
#if BILI_TEST
        .onAppear { ExperienceCheck.openPoster = open }
#endif
        .task { if notices.rows.isEmpty { await notices.refresh(using: store.dynamicService) } }
        .pageRefresh("点映会") { await notices.refresh(using: store.dynamicService) }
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
    let row: Int?
    let count: Int
    var manual = false
    @State private var artwork: CGImage?
    @State private var ready = false
    @State private var origin: CGPoint?
    @State private var expanded = false
    @State private var closing = false

    /// The native sidebar can be collapsed, reordered or scrolled. Use the
    /// presented row in the same window, falling back to the leading edge.
    private func anchor(in size: CGSize) -> CGPoint {
        let fallback = CGPoint(x: 16, y: size.height * 0.55)
        guard let row, let host = store.hero.host, let root = host.window?.contentView else { return fallback }
        func locate(_ view: NSView) -> CGPoint? {
            guard !view.isHidden, !view.visibleRect.isEmpty else { return nil }
            if let table = view as? NSTableView, table.bounds.width < 400,
               (count...count + 2).contains(table.numberOfRows), table.convert(table.bounds, to: host).midX < size.width / 2 {
                let index = table.numberOfRows - count + row
                guard index >= 0, index < table.numberOfRows else { return nil }
                if !table.visibleRect.contains(table.rect(ofRow: index)) { table.scrollRowToVisible(index) }
                let rect = table.convert(table.rect(ofRow: index), to: host)
                return CGPoint(x: max(12, rect.midX), y: min(size.height - 15, max(15, rect.midY)))
            }
            for subview in view.subviews {
                if let match = locate(subview) { return match }
            }
            return nil
        }
        return locate(root) ?? fallback
    }

    private func dismiss() {
        guard !closing else { return }
        closing = true
        withAnimation(BiliMotion.curve(.timingCurve(0.43, 0.02, 0.28, 1, duration: 0.245)), completionCriteria: .removed) {
            expanded = false
        } completion: {
            if manual, store.screenings.inspected?.id == notice.id {
                store.screenings.inspected = nil
                store.screenings.sourcePoint = nil
            }
            if ready { store.screenings.mark(notice) }
        }
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let point = origin ?? CGPoint(x: size.width * 0.5, y: size.height * 0.6)
            ZStack {
                Color.black.opacity(expanded ? 0.32 : (manual && !ready && !closing ? 0.10 : 0))
                    .ignoresSafeArea()
                    .contentShape(Rectangle()).onTapGesture { dismiss() }
                if manual && !ready {
                    ProgressView().controlSize(.regular).allowsHitTesting(false)
                    Button("关闭", action: dismiss).keyboardShortcut(.cancelAction)
                        .opacity(0).accessibilityHidden(true)
                }
                if ready {
                    ScreeningPoster(notice: notice, image: artwork, available: size, close: dismiss)
                        .shadow(color: .black.opacity(expanded ? 0.18 : 0), radius: 22, y: 10)
                        .scaleEffect(expanded ? 1 : (manual ? 0.76 : 0.11))
                        .offset(x: expanded ? 0 : (point.x - size.width / 2) * (manual ? 0.32 : 1),
                                y: expanded ? 0 : (point.y - size.height / 2) * (manual ? 0.32 : 1))
                        .opacity(expanded ? 1 : 0)
                        .allowsHitTesting(expanded && !closing)
                }
            }
            .frame(width: size.width, height: size.height)
            .task(id: notice.id) {
                // Decode before measuring. No intermediate fixed portrait frame.
                let decoded = await BiliDecodedImageStore.shared.prefetchAsync(url: notice.poster, preset: .original)
                if !manual {
                    do { try await Task.sleep(for: .seconds(BiliMotion.duration(0.085))) } catch { return }
                }
                let events = store.screenings
                guard !Task.isCancelled, !closing, (manual ? events.inspected : events.presented)?.id == notice.id else { return }
                origin = manual ? events.sourcePoint : anchor(in: size)
                artwork = decoded
                ready = true
#if BILI_TEST
                ExperienceCheck.note("event origin \(String(describing: origin)) image \(decoded?.width ?? 0)x\(decoded?.height ?? 0) manual=\(manual)")
                ExperienceCheck.closePoster = dismiss
#endif
                await Task.yield()
                guard !Task.isCancelled, !closing else { return }
                withAnimation(BiliMotion.curve(.spring(duration: manual ? 0.33 : 0.47, bounce: 0.045))) { expanded = true }
            }
        }
    }
}

/// One sheet of glass. The image's decoded aspect sets both of its dimensions.
/// A wide photo spans the header. A portrait shares a row with the description.
private struct ScreeningPoster: View {
    let notice: ScreeningNotice
    let image: CGImage?
    let available: CGSize
    let close: () -> Void

    var body: some View {
        let width = max(200, available.width - 84)
        let height = max(240, available.height - 84)
        let ratio = image.map { CGFloat($0.width) / CGFloat(max(1, $0.height)) } ?? 0
        let horizontal = ratio > 0 && ratio < 1.14 && width >= 605
        let photoHeight = horizontal ? min(482, height, width * 0.44 / max(0.01, ratio))
            : min(height * 0.55, max(80, height - 225), min(width, 590) / max(ratio, 0.01))
        let photoWidth = photoHeight * ratio
        VStack(alignment: .leading, spacing: 12) {
            if horizontal, let image {
                HStack(alignment: .top, spacing: 22) {
                    artwork(image, width: photoWidth, height: photoHeight)
                    VStack(alignment: .leading, spacing: 14) {
                        header
                        information
                    }
                    .frame(width: min(366, max(190, width - photoWidth - 22)), height: photoHeight, alignment: .topLeading)
                }
            } else {
                let column = min(width, max(image == nil ? 440 : 325, photoWidth))
                header.frame(width: column)
                if let image {
                    artwork(image, width: photoWidth, height: photoHeight)
                        .frame(width: column)
                }
                information.frame(width: column)
                    .frame(maxHeight: max(136, min(265, height - 58 - (image == nil ? 0 : photoHeight))), alignment: .topLeading)
            }
        }
        .padding(18)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .accessibilityAddTraits(.isModal)
    }

    private func artwork(_ decoded: CGImage, width: CGFloat, height: CGFloat) -> some View {
        Image(decorative: decoded, scale: 1).resizable()
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
#if BILI_TEST
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                guard size.width > 1 && size.height > 1 else { return }
                ExperienceCheck.note("poster layout \(size.width)x\(size.height)")
                ExperienceCheck.check(abs(size.width * CGFloat(decoded.height) / CGFloat(decoded.width) - size.height) < 1.5,
                                      "poster frame matches source")
            }
#endif
    }

    private var header: some View {
        HStack(spacing: 10) {
            ScreenStatus(notice: notice)
            Spacer(minLength: 0)
            Button(action: close) {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, ClientAccent.sakura.color)
                    .font(.system(size: 28, weight: .medium))
                    .frame(width: 32, height: 32).contentShape(Circle())
            }
            .buttonStyle(.plain).keyboardShortcut(.cancelAction)
            .accessibilityLabel("关闭点映详情").help("关闭 (Esc)")
        }
    }

    private var information: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(notice.title).headingFont(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                    Text(notice.text).biliFont(.body).lineSpacing(4).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }.scrollBounceBehavior(.basedOnSize)
            Button {
                NSWorkspace.shared.open(notice.link)
                close()
            } label: {
                Label("查看官方原文与场次", systemImage: "arrow.up.right")
                    .biliFont(.body.weight(.semibold))
                    .padding(.horizontal, 16).frame(minHeight: 32)
                    .foregroundStyle(.white).background(BiliTheme.pink, in: Capsule())
            }.buttonStyle(.plain)
        }
    }
}
