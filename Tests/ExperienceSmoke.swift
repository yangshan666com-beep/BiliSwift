import AppKit
import BiliCore
import SwiftUI

/// Send events only to this test process. Call the same control handlers as
/// the app, on live NSWindows. No account mutations or system volume changes.
@MainActor final class CheckDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        if !ExperienceCheck.background { NSApp.activate() }
        ExperienceCheck.note("launched \(NSApp.isActive) \(NSApp.windows.count) windows")
        Task {
            await ExperienceCheck.wait(1000)
            ExperienceCheck.note("active \(NSApp.isActive), main \(NSApp.mainWindow != nil)")
            if !ExperienceCheck.background, let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "check" }) {
                w.makeKeyAndOrderFront(nil)
            }
            await ExperienceCheck.wait(8000)
            if !ExperienceCheck.started { exit(3) }
        }
    }
}
@main struct ExperienceScene: App {
    @NSApplicationDelegateAdaptor(CheckDelegate.self) private var delegate
    @State private var store: AppStore = {
        let cookies = BiliCookieStore(persistent: false)
        if CommandLine.arguments.contains("folders") {
            let session = URLSessionConfiguration.ephemeral
            session.protocolClasses = [FolderFixture.self]
            let result = AppStore(apiClient: BiliAPIClient(cookieStore: cookies, configuration: session))
            result.selectedTab = .library
            return result
        }
        return AppStore(apiClient: BiliAPIClient(cookieStore: cookies))
    }()
    var body: some Scene {
        Window("BiliSwift", id: "check") {
            RootTabView().environment(store).tint(BiliTheme.pink)
                .frame(minWidth: 960, minHeight: 640)
                .preferredColorScheme(store.colorScheme)
                .task { await ExperienceCheck.run(store) }
        }
        .windowToolbarStyle(.unified)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.presented)
        .defaultSize(width: 1280, height: 820)
        Settings { ClientSettings().environment(store) }
    }
}

@MainActor enum ExperienceCheck {
    struct Card {
        let source: HeroCardSource
        let video: BiliVideoCard
        let hover: (Bool) -> Void
        let open: () -> Void
    }
    static var cards: [Card] = []
    static var homeColumnCount = 0
    static var searchText: Binding<String>?
    static var matches: [String] = []
    static var toggleOverlay: (() -> Void)?
    static var closePoster: (() -> Void)?
    static var openPoster: ((ScreeningNotice) -> Void)?
    static var scopedQuery: Binding<String>?
    static var seasonMatches: [Int64] = []
    static weak var seasonResult: NSView?
    static var openedSeason: Int64?
    static var displayedEpisodes = 0
    static var previewGroup: Binding<Bool>?
    static var currentPath: Binding<NavigationPath>?
    static var favoriteSearch: (Bool, String, Int)?
    static var hoverControls: [String: Binding<Bool>] = [:]
    static var showOptions: ((String) -> Void)?
    // Ready for 'open -g' when the desktop is in use. Never use this mode
    // to assess keyboard focus, a real fullscreen Space or UI activation.
    static var background: Bool { CommandLine.arguments.contains("-BiliPassive") }
    static var started = false
    static var failures = 0
    static var departure: CGRect?
    static var flightCount = 0
    static var segmentProbes: [String: NSView] = [:]
    static var relatedProbes: [ObjectIdentifier: (NSView, Binding<Bool>)] = [:]
    static var commentsTab: Binding<Bool>?
    static func attach(source: HeroCardSource, video: BiliVideoCard, hover: @escaping (Bool)->Void, open: @escaping ()->Void) {
        detach(source)
        cards.append(Card(source: source, video: video, hover: hover, open: open))
    }
    static func detach(_ source: HeroCardSource) { cards.removeAll { $0.source === source } }
    static func note(_ text: String) {
        let message = String(format: "%.6f ", CACurrentMediaTime()) + text + "\n"
        FileHandle.standardError.write(Data(message.utf8))
    }
    static func check(_ status: Bool, _ label: String) {
        if !status { failures += 1 }
        note((status ? "PASS " : "FAIL ") + label)
    }
    static var expectedCard: CGRect?
    static var expectedTarget: CGRect?
    static var expectedStage: CGRect?
    static var returningCount = 0
    static var measuredWindow: CGRect?
    static var measuredStage: CGRect?
    static var recordsGeometry: Bool { CommandLine.arguments.contains("geometry") }
    static func actual(_ probe: NSView?) -> CGRect? {
        guard let probe, let w = probe.window else { return nil }
        let a = w.convertPoint(toScreen: probe.convert(probe.bounds.origin, to: nil))
        let b = w.convertPoint(toScreen: probe.convert(NSPoint(x: probe.bounds.maxX, y: probe.bounds.maxY), to: nil))
        return CGRect(x: min(a.x,b.x), y: min(a.y,b.y), width: abs(b.x-a.x), height: abs(b.y-a.y))
    }
    static func same(_ lhs: CGRect?, _ rhs: CGRect?, _ name: String) {
        guard let lhs, let rhs else { check(false, "missing " + name); return }
        let error = max(abs(lhs.minX-rhs.minX),abs(lhs.minY-rhs.minY),abs(lhs.maxX-rhs.maxX),abs(lhs.maxY-rhs.maxY))
        check(error <= 0.51, "\(name) maxDelta=\(error) measured=\(lhs) expected=\(rhs)")
    }
    static func flight(_ geometry: WatchFlight, opening: Bool) {
        func unflip(_ r: CGRect) -> CGRect {
            CGRect(x: geometry.canvas.minX+r.minX, y: geometry.canvas.maxY-r.maxY, width: r.width, height: r.height)
        }
        let rect = unflip(geometry.cover)
        note("rect \(opening ? "out" : "back") \(rect)")
        if opening {
            departure = rect
            flightCount += 1
            measuredWindow = unflip(geometry.goal)
            measuredStage = unflip(geometry.stage)
            if expectedCard != nil { same(rect, expectedCard, "clicked anchor") }
        } else {
            returningCount += 1
            same(rect, expectedCard ?? departure, "source geometry")
            if expectedTarget != nil { same(unflip(geometry.goal), expectedTarget, "closing frame") }
            if expectedStage != nil { same(unflip(geometry.stage), expectedStage, "closing stage") }
        }
    }
    /// Presentation-layer samples are useful for checking interpolation and
    /// window placement but are never a substitute for captured screen pixels.
    static func trace(_ store: AppStore, index: Int, opening: Bool) {
        guard recordsGeometry else { return }
        Task { @MainActor in
            let started = CACurrentMediaTime()
            let action = opening ? "open" : "close"
            var samples: [String] = []
            while CACurrentMediaTime()-started < 1.8 {
                let phase = store.hero.phase
                if opening ? (phase != .staging && phase != .opening) : phase != .closing { break }
                if let canvas = NSApp.windows.first(where: { $0 is WatchTransitionWindow && $0.isVisible }),
                   let surface = canvas.contentView,
                   let layer = surface.subviews.first?.layer?.mask?.presentation() {
                    let screen = canvas.convertToScreen(surface.convert(layer.frame, to: nil))
                    let time = CACurrentMediaTime()
                    let values = [screen.minX, screen.minY, screen.width, screen.height].map {
                        String(format: "%.3f", $0)
                    }.joined(separator: ",")
                    samples.append(String(format: "%.6f ", time) + "pose \(index),\(action),\(values)")
                }
                await wait(8)
            }
            if !samples.isEmpty {
                FileHandle.standardError.write(Data((samples.joined(separator: "\n") + "\n").utf8))
            }
        }
    }

    static func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
    static func until(_ limit: Int = 4000, _ predicate: () -> Bool) async -> Bool {
        let end = CACurrentMediaTime()+Double(limit)/1000
        while !predicate() && CACurrentMediaTime() < end { await wait(18) }
        return predicate()
    }
    static func find<T: NSView>(_ root: NSView, _ type: T.Type, filter: (T)->Bool = { _ in true }) -> T? {
        if let match = root as? T, filter(match) { return match }
        for child in root.subviews {
            if let match = find(child, type, filter: filter) { return match }
        }
        return nil
    }
    static func preferences() {
        let id = "BiliCheck." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: id) else { return }
        defer { defaults.removePersistentDomain(forName: id) }
        let sidebar = SidebarLayout(defaults: defaults)
        var editor = sidebar.draft
        editor.show(.popular, false)
        editor.show(.following, true)
        editor.move(IndexSet(integer: 2), to: 0)
        sidebar.apply(editor)
        let ui = InterfacePreferences(defaults: defaults)
        check(ui.playShape == .television && ui.transportShape == .play && ui.timelineMode == .controls, "independent transport defaults")
        check(ui.fontScale == 1 && ui.headingScale == 1 && ui.videoScale == 1 &&
              ui.previewScale == 1.15 && ui.previewIconScale == 1.05 && ui.introScale == 1.1 &&
              ui.commentScale == 1.1, "user font defaults")
        ui.subtitlesOn = false
        ui.filterWords = ["短剧"]
        ui.hidePromotion = true
        ui.filterEnabled = true
        ui.transportShape = .television
        check(ui.playShape == .television, "transport did not change stage")
        ui.floatingMaterial = .clear
        ui.haptics = false
        ui.timelineMode = .picture
        ui.homeSearch = .centered
        ui.showShortcuts = false
        ui.previewIconScale = 1.15
        ui.previewScale = 0.90
        ui.headingScale = 1.10
        ui.videoScale = 1.20
        ui.commentScale = 1.25
        ui.introScale = 0.95
        ui.fontScale = 1.25
        ui.playShape = .play
        ui.playTint = .pink
        ui.actionOpacity = 0.55
        ui.actionStyle = .tinted
        ui.videoAppearance = .dark
        let stored = InterfacePreferences(defaults: defaults)
        check(!stored.subtitlesOn && stored.hidePromotion && stored.filterWords == ["短剧"] && stored.filterEnabled, "filters and subtitles persisted")
        check(stored.floatingMaterial == .clear && !stored.haptics, "glass and haptic choices persisted")
        check(stored.homeSearch == .centered, "persist centered home search")
        check(stored.transportShape == .television && stored.timelineMode == .picture && !stored.showShortcuts, "persist transport timeline shortcuts")
        check(stored.previewScale == 0.90 && stored.previewIconScale == 1.15 && stored.headingScale == 1.10 &&
              stored.videoScale == 1.20 && stored.commentScale == 1.25 && stored.introScale == 0.95, "independent text and icon scales")
        check(stored.playShape == .play && stored.playTint == .pink, "persist hover glyph and tint")
        check(stored.actionStyle == .tinted && stored.actionOpacity == 0.55, "persist action color & opacity")
        check(stored.videoAppearance.resolve(.light) == .dark, "independent window preference")
        var next = SidebarLayout(defaults: defaults).draft
        check(next.visible.first == .bangumi && !next.visible.contains(.popular) && next.visible.contains(.following), "persist sidebar order & visibility")
        check(InterfacePreferences(defaults: defaults).fontScale == 1.25, "persist type scale")
        for entry in next.visible { next.show(entry, false) }
        check(next.visible.count == 1, "retain one navigation destination")
        next.reset()
        check(next.visible.first == .home, "reset sidebar")
        stored.restoreDefaults()
        let clean = InterfacePreferences(defaults: defaults)
        check(clean.haptics && clean.floatingMaterial == .regular, "restore regular glass and haptics")
        let feedback = StepFeedback()
        let prefs = InterfacePreferences.shared
        let old = prefs.haptics
        prefs.haptics = true
        check(!feedback.move(value: 1, step: 1), "no automatic feedback")
        feedback.begin(value: 0, step: 1)
        check(feedback.move(value: 1, step: 1, now: 1) && !feedback.move(value: 1, step: 1, now: 2), "step change only")
        check(!feedback.move(value: 2, step: 1, now: 1.02) && feedback.move(value: 3, step: 1, now: 1.08), "feedback throttled")
        prefs.haptics = false
        check(!feedback.move(value: 4, step: 1, now: 2), "mute feedback")
        feedback.end()
        prefs.haptics = old
        check(clean.previewScale == 1.15 && clean.previewIconScale == 1.05 && clean.introScale == 1.1 && clean.commentScale == 1.1 &&
              !clean.subtitlesOn && clean.filterWords == ["短剧"], "reset appearance leaves content untouched")
        check(clean.videoAppearance == .match && clean.actionOpacity == 1 && clean.actionStyle == .clear &&
              clean.playShape == .television && clean.playTint == .colorless, "restore appearance defaults")
    }
    @MainActor @Observable final class LocalReactions {
        var status = VideoTripleStatus()
        var taps = 0
        var triples = 0
        var acceptTriple = true
        func like() { taps += 1; status.isLiked.toggle() }
        func coin() { status.coinCount = 1 }
        func favorite() { status.isFavoured.toggle() }
        func triple() async -> Bool {
            triples += 1
            guard acceptTriple else { return false }
            status = .init(isLiked: true, coinCount: 1, isFavoured: true)
            return true
        }
    }
    struct ReactionFixture: View {
        let model: LocalReactions
        var body: some View {
            BiliTripleActionBar(bvid: "offline", stat: nil, status: model.status, busy: false,
                onLike: model.like, onCoin: model.coin, onFavorite: model.favorite,
                onTriple: model.triple, onWatchLater: {})
        }
    }
    static func reactions() async {
        let model = LocalReactions()
        let fixture = ReactionFixture(model: model)
        let panel = NSWindow(contentRect: NSRect(x: 370,y: 360,width: 590,height: 165), styleMask: [.titled], backing: .buffered, defer: false)
        panel.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(rootView: fixture.padding(20).frame(width: 590,height: 165))
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        check(await until(2000) { panel.isKeyWindow && NSApp.isActive }, "reaction window active")
        await wait(410)
        guard let button = find(host, ReactionPress.Area.self) else { check(false, "like missing"); return }
        let p = button.convert(NSPoint(x:button.bounds.midX,y:button.bounds.midY), to:nil)
        let hit = host.hitTest(p)
        check(hit === button && button.bounds.width >= 39, "like button receives hit \(String(describing: hit.map { type(of: $0) })) \(button.bounds)")
        note("reaction origin \(panel.convertPoint(toScreen: p))")
        note("reaction single")
        button.beginPress(at:p); button.endPress(at:p)
        await wait(350)
        check(model.taps == 1 && model.triples == 0 && button.control?.liked == true, "short click")
        note("reaction coin")
        model.coin()
        await wait(350)
        note("reaction favorite")
        model.favorite()
        await wait(380)
        note("reaction remove favorite")
        model.favorite()
        await wait(350)
        model.status = .init()
        note("reaction reset")
        await wait(340)
        button.beginPress(at:p); button.drag(to:p.applying(.init(translationX: 82, y: 0))); button.endPress(at:p)
        check(model.taps == 1 && model.triples == 0, "drag cancels")
        note("reaction hold")
        button.beginPress(at:p)
        await wait(1330)
        button.endPress(at:p)
        await wait(430)
        check(model.taps == 1 && model.triples == 1 && model.status.isLiked &&
              model.status.isFavoured && model.status.coinCount == 1, "long press once, no tap")
        note("reaction unlike")
        button.beginPress(at:p); button.endPress(at:p)
        check(model.taps == 2 && model.triples == 1,"short click after hold")
        await wait(320)
        model.acceptTriple = false
        note("reaction rejected")
        let beforeRejection = model.status
        button.beginPress(at: p, time: 10)
        button.endPress(at: p, time: 11.21)
        await wait(100)
        check(model.taps == 2 && model.triples == 2, "delayed deadline still delivers one hold")
        button.beginPress(at: p)
        button.cancel()
        button.endPress(at: p)
        check(model.taps == 2 && model.triples == 2, "cancelled hold does not post")
        check(model.status == beforeRejection, "rejected triple preserves prior selection")
        await wait(260)
        panel.appearance = NSAppearance(named: .aqua)
        model.status = .init()
        note("reaction light")
        await wait(500)
        model.acceptTriple = true
        _ = await model.triple()
        note("reaction light all")
        await wait(620)
        panel.orderOut(nil)
    }
    static func run(_ store: AppStore) async {
        guard !started else { return }
        started = true
        if !background { NSApp.activate() }
        preferences()
        store.hero.measurement = { key, value in note("measure \(key) \(String(format:"%.2f",value))") }
        if CommandLine.arguments.contains("folders") {
            await folders(store)
            finish()
        }
        guard await until(11000, { cards.count >= 4 && store.hero.host?.window != nil }),
              let main = store.hero.host?.window, let content = main.contentView else {
            check(false,"feed load"); exit(2)
        }
        note("main \(main.frame) screen \(main.screen?.frame ?? .zero)")
        await wait(1400)
        if CommandLine.arguments.contains("sidebarcheck") {
            for mode in ["light", "dark"] {
                store.appearance = mode
                await wait(750)
                InterfacePreferences.shared.showShortcuts = false
                await wait(650)
                InterfacePreferences.shared.showShortcuts = true
                await wait(500)
            }
            store.appearance = "system"
            finish()
        }
        if CommandLine.arguments.contains("lookups") {
            let actions = store.pageActions
            store.appearance = "light"
            check(NSImage(named: "HomeWordmark") != nil || NSImage(named: "BiliLevel6") == nil, "toolbar wordmark or source fallback")
            await wait(480)
            store.selectedTab = .bangumi
            check(await until { actions.scope == "番剧" && scopedQuery != nil }, "bangumi scope")
            await wait(1000)
            withAnimation(BiliMotion.curve(.spring(duration: 0.46, bounce: 0.045))) { store.searchPresented = true }
            await wait(650)
            scopedQuery?.wrappedValue = "柯南"
            await wait(280)
            let term = "明日方舟焰曙黎明"
            scopedQuery?.wrappedValue = "明日方舟"
            await wait(65)
            scopedQuery?.wrappedValue = term
            note("live term entered, no submit")
            check(await until(9000) { seasonMatches.first == 102042 && seasonResult?.window != nil },
                  "intended season first using user spelling")
            await wait(1150)
            check(actions.term == term && store.searchPresented && seasonMatches.prefix(2).contains(102041), "dubbing result and no stale response")
            if let v = seasonResult, let w = v.window {
                let point = v.convert(CGPoint(x:v.bounds.midX,y:v.bounds.midY), to:nil)
                note("activate live result \(point)")
                for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                        context: nil, eventNumber: 1, clickCount: 1, pressure: 1) { NSApp.sendEvent(e) }
                }
            }
            check(await until(6500) { openedSeason == 102042 && actions.scope == "选集" && !store.searchPresented },
                  "open real episode browser directly from live search")
            note("season screen scope \(actions.scope ?? "-") episodes \(displayedEpisodes) editor \(store.searchPresented)")
            check(displayedEpisodes > 0 && actions.term.isEmpty, "episode list is visible without inherited filter")
            await wait(1400)
            store.appearance = "dark"
            await wait(1600)
            let count = displayedEpisodes
            if let group = previewGroup {
                check(count == 10, "ten main episodes separated from previews")
                withAnimation(BiliMotion.section) { group.wrappedValue = true }
                check(await until { displayedEpisodes > 0 && displayedEpisodes != count }, "trailer group visible")
                await wait(710)
                withAnimation(BiliMotion.section) { group.wrappedValue = false }
                check(await until { displayedEpisodes == count }, "return to main episodes")
                await wait(620)
            } else { note("SKIP no trailer group") }
            let before = currentPath?.wrappedValue.count ?? 0
            check(before == 1, "one entry on the bangumi navigation stack")
            if before > 0 {
                currentPath?.wrappedValue.removeLast()
                check(await until { actions.scope == "番剧" && actions.term.isEmpty && !store.searchPresented },
                      "back restores bangumi scope")
                await wait(750)
                store.selectedTab = .home
                await wait(900)
                check(actions.scope == nil && cards.count >= 4, "home path unaffected by episode navigation")
            }
            store.appearance = "system"
            finish()
        }
        if CommandLine.arguments.contains("events") {
            let ui = InterfacePreferences.shared
            ui.restoreDefaults()
            let screen = store.screenings
            store.selectedTab = .screenings
            await wait(800)
            check(await until(10000) { !screen.rows.isEmpty }, "official announcements fetched")
            await wait(850)
            if let report = screen.rows.first(where: { $0.title.contains("神奇数字马戏团") })
                ?? screen.rows.first(where: { $0.isReport && $0.poster != nil }) {
                for scheme in ["light", "dark"] {
                    store.appearance = scheme
                    await wait(370)
                    closePoster = nil
                    note("inspect official report \(scheme)")
                    openPoster?(report)
                    check(await until(5000) { closePoster != nil && screen.inspected?.id == report.id }, "manual report")
                    await wait(1050)
                    closePoster?()
                    check(await until { screen.inspected == nil }, "dismiss manual report")
                    await wait(380)
                }
            } else { note("SKIP no public report with poster") }
            store.selectedTab = .home
            await wait(540)
            if let example = screen.rows.first(where: { $0.poster != nil && !$0.isReport && $0.publishedAt != nil }),
               let publication = example.publishedAt {
                let now = publication.addingTimeInterval(60)
                let snapshot = screen.rows
                ui.screeningsEnabled = true
                _ = await BiliDecodedImageStore.shared.prefetchAsync(url: example.poster, preset: .original)
                let original = SidebarLayout.shared.draft
                for (scheme,pinned,animate) in [("light",false,true),("dark",true,true),("light",false,false)] {
                    var draft = original
                    draft.show(.screenings, pinned)
                    SidebarLayout.shared.apply(draft)
                    screen.baseline(excluding: example)
                    store.appearance = scheme
                    ui.animate = animate
                    await wait(650)
                    closePoster = nil
                    note("simulate historical trigger \(scheme) pinned=\(pinned) animate=\(animate)")
                    screen.accept(snapshot, alerts: true, now: now)
                    check(screen.sessionVisible && screen.presented == example, "historical trigger yields session shortcut")
                    check(await until(2800) { closePoster != nil }, "poster mounted")
                    await wait(1250)
                    closePoster?()
                    check(await until { screen.presented == nil && screen.read.contains(example.id) }, "close and mark read")
                    screen.accept(snapshot, alerts: true, now: now)
                    check(screen.presented == nil && screen.sessionVisible && SidebarLayout.shared.visible.contains(.screenings) == pinned, "dedupe and preserve pin")
                    await wait(520)
                }
                screen.baseline(excluding: example)
                screen.accept(snapshot, alerts: false, now: now)
                check(!screen.sessionVisible && screen.presented == nil, "disabled reminders")
                ui.animate = true
                SidebarLayout.shared.apply(original)
                closePoster = nil
            } else { note("SKIP no qualifying poster") }
            ui.screeningsEnabled = false
            store.appearance = "system"
            finish()
        }
        if CommandLine.arguments.contains("wheel") || CommandLine.arguments.contains("paced") {
            await wheel(store, main, content)
            finish()
        }
        if CommandLine.arguments.contains("discovery") {
            await discovery(store, main, content)
            finish()
        }
        if CommandLine.arguments.contains("home") {
            let ui = InterfacePreferences.shared
            ui.restoreDefaults()
            if !background { main.makeKeyAndOrderFront(nil) }
            func searchFrame() -> CGRect {
                guard let root = main.contentView?.superview, let field = find(root, NSSearchField.self) else { return .zero }
                return main.convertToScreen(field.convert(field.bounds, to: nil))
            }
            store.appearance = "light"
            await wait(800)
            for name in ["magnifyingglass","arrow.clockwise","arrow.up.to.line"] {
                check(hoverControls[name] != nil, "mounted " + name)
                note("hover " + name)
                hoverControls[name]?.wrappedValue = true
                await wait(420)
                hoverControls[name]?.wrappedValue = false
                await wait(320)
            }
            let right = searchFrame()
            note("right search \(right)")
            ui.homeSearch = .centered
            await wait(1000)
            let centered = searchFrame()
            note("center search \(centered)")
            check(centered.width > right.width + 30, "longer search field")
            ui.actionStyle = .tinted
            await wait(550)
            store.appearance = "dark"
            await wait(580)
            let base = main.frame
            main.setContentSize(NSSize(width:960,height:640))
            await wait(720)
            let narrow = searchFrame()
            note("narrow search \(narrow)")
            check(store.selectedTab == .home && narrow.width > 0 && narrow.width < centered.width &&
                  main.frame.contains(narrow), "native field fits narrow home toolbar")
            ui.showShortcuts = false
            await wait(500)
            ui.showShortcuts = true
            main.setFrame(base,display:true)
            await wait(420)
            store.appearance = "light"
            ui.homeSearch = .trailing
            await wait(600)
            // The feed creates its NSView anchor only during a hover or flight.
            var visible: Card?
            for candidate in cards where !candidate.video.bvid.isEmpty {
                candidate.hover(true)
                await wait(85)
                if let v = candidate.source.cover, v.window === main, v.bounds.width > 0,
                   main.contentLayoutRect.insetBy(dx: 6, dy: 6).contains(v.convert(v.bounds, to: nil)) {
                    visible = candidate
                    break
                }
                candidate.hover(false)
            }
            if let card = visible {
                await wait(450)
                if let v = card.source.cover, main.contentLayoutRect.contains(v.convert(v.bounds, to: nil)) {
                    let loc = v.convert(CGPoint(x:v.bounds.width-20,y:20),to:nil)
                    note("card later button \(loc)")
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        if let event = NSEvent.mouseEvent(with: type, location: loc, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: main.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1) {
                            NSApp.sendEvent(event)
                        }
                    }
                    await wait(300)
                    check(store.hero.phase == .idle && store.showLoginSheet, "save for later is independent of playback")
                    store.showLoginSheet = false
                } else { check(false, "card still on screen after hover") }
                card.hover(false)
            } else { check(false, "no visible card for watch later test") }
            await wait(520)
            ui.restoreDefaults()
            store.appearance = "system"
            finish()
        }
        if CommandLine.arguments.contains("reactions") {
            await reactions()
            finish()
        }
        if CommandLine.arguments.contains("ui") {
            await reactions()
            main.makeKeyAndOrderFront(nil)
            await wait(420)
            let oldFeed = Set(cards.map(\.video.bvid))
            func grid() -> NSScrollView? {
                find(content, NSScrollView.self) { $0.visibleRect.width > 600 && $0.visibleRect.height > 400 }
            }
            if let scroll = grid() {
                let clip = scroll.contentView
                clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY + 480))
                scroll.reflectScrolledClipView(clip)
            }
            await wait(380)
            let beforeEdit = grid()?.contentView.bounds.minY ?? -1
            note("scroll before sidebar edit \(beforeEdit)")
            note("open sidebar editor")
            let editorWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 608, height: 632),
                styleMask: [.titled, .closable], backing: .buffered, defer: false)
            editorWindow.contentView = NSHostingView(rootView: ClientSettings(initialTab: "sidebar").environment(store))
            editorWindow.center()
            editorWindow.makeKeyAndOrderFront(nil)
            await wait(700)
            var draft = SidebarLayout.shared.draft
            draft.show(.messages,true)
            draft.move(.init(integer:2),to:0)
            await wait(450)
            note("close sidebar editor")
            editorWindow.orderOut(nil)
            main.makeKeyAndOrderFront(nil)
            await wait(360)
            note("apply sidebar")
            SidebarLayout.shared.apply(draft)
            await wait(400)
            check(oldFeed.intersection(cards.map(\.video.bvid)).count >= 4, "feed survives sidebar editing")
            let offset = grid()?.contentView.bounds.minY ?? -1
            check(beforeEdit > 100 && abs(offset - beforeEdit) <= 12, "scroll position after edit \(offset)")
            store.pageActions.toTop(in: main)
            await wait(650)
            check((grid()?.contentView.bounds.minY ?? 1000) < 1, "native scroll to top")
            store.selectedTab = .library
            await wait(700)
            InterfacePreferences.shared.fontScale = 1.3
            store.selectedTab = .bangumi
            await wait(1200)
            store.selectedTab = .home
            await wait(800)
            for scheme in ["light", "dark"] {
                store.appearance = scheme
                await wait(420)
                withAnimation(.smooth) { store.searchPresented = true }
                await wait(800)
                withAnimation(.smooth) { store.searchPresented = false }
                await wait(560)
            }
            InterfacePreferences.shared.restoreDefaults()
            draft.reset()
            note("apply sidebar")
            SidebarLayout.shared.apply(draft)
            store.appearance = "system"
            await wait(420)
            finish()
        }
        var chosen = Set<String>()
        let glassPlayback = CommandLine.arguments.contains("glass")
        let appearance = CommandLine.arguments.contains("appearance") || CommandLine.arguments.contains("samples") || glassPlayback
        if glassPlayback {
            InterfacePreferences.shared.restoreDefaults()
            InterfacePreferences.shared.videoAppearance = .dark
            store.appearance = "light"
            await wait(440)
        } else if appearance {
            let ui = InterfacePreferences.shared
            ui.restoreDefaults()
            store.appearance = "light"
            ui.videoAppearance = .dark
            await wait(380)
            let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 608, height: 632),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.title = "设置"
            panel.appearance = NSAppearance(named: .aqua)
            panel.contentView = NSHostingView(rootView: ClientSettings(initialTab: "interface").environment(store))
            panel.center()
            panel.makeKeyAndOrderFront(nil)
            note("settings preview")
            await wait(1000)
            ui.actionOpacity = 0.55
            ui.actionStyle = .tinted
            ui.playTint = .colorless
            ui.playShape = .television
            note("set neutral TV and tinted actions")
            if CommandLine.arguments.contains("samples") {
                for tab in ["player", "fonts","sidebar","content","general"] {
                    panel.contentView = NSHostingView(rootView: ClientSettings(initialTab: tab).environment(store))
                    note("preview settings " + tab)
                    await wait(820)
                }
            }
            await wait(800)
            panel.orderOut(nil)
            main.makeKeyAndOrderFront(nil)
            await wait(350)
        }
        let focus = CommandLine.arguments.contains("focus") || recordsGeometry
        let controlTest = CommandLine.arguments.contains("controls")
        let green = CommandLine.arguments.contains("green")
        let full = CommandLine.arguments.contains("full") || CommandLine.arguments.contains("transport") || green
        let history = CommandLine.arguments.contains("history")
        let tabs = CommandLine.arguments.contains("tabs")
        let edge = CommandLine.arguments.contains("edge")
        for i in 0..<(recordsGeometry ? 6 : ((full || edge || tabs || controlTest || appearance || history) ? 1 : 3)) {
            if focus {
                store.appearance = i % 2 == 1 ? "light" : "dark"
                await wait(410)
            }
            if i == 2 || i == 4, let scroll = find(content, NSScrollView.self, filter: { $0.visibleRect.width > 600 && $0.visibleRect.height > 400 }) {
                let clip = scroll.contentView
                clip.scroll(to: NSPoint(x:0,y:clip.bounds.minY + (i == 2 ? 390 : -280)))
                scroll.reflectScrolledClipView(clip)
                note("scroll \(clip.bounds)")
                await wait(650)
            }
            let available = cards.filter { !chosen.contains($0.video.bvid) }
            let preferred = glassPlayback ? 4 : [0, 7, 5, 3, 1, 9][i]
            var picked: Card?
            for offset in 0..<available.count {
                let card = available[(preferred+offset) % available.count]
                card.hover(true)
                await wait(50)
                if let v = card.source.cover, main.contentLayoutRect.contains(v.convert(v.bounds, to: nil)), v.bounds.width > 2 {
                    picked = card; break
                }
                card.hover(false)
            }
            guard let current = picked else { check(false,"no visible card"); break }
            chosen.insert(current.video.bvid)
            if i == 0 {
                current.hover(false)
                await wait(68)
                current.hover(true)
            }
            await wait(i == 1 ? 30 : 380)
            if appearance && !glassPlayback {
                let ui = InterfacePreferences.shared
                note("neutral TV \(actual(current.source.cover) ?? .zero)")
                await wait(620)
                ui.playTint = .pink
                note("pink TV")
                await wait(620)
                ui.playShape = .play
                note("pink play")
                await wait(620)
                ui.playTint = .colorless
                note("neutral play")
                await wait(620)
                ui.playShape = .television
                await wait(400)
            }
            expectedCard = actual(current.source.cover)
            expectedTarget = nil
            expectedStage = nil
            note("open \(i) \(current.video.bvid)")
            current.open()
            trace(store, index: i, opening: true)
            guard let session = store.hero.session else { check(false,"session missing"); break }
            let player = session.player
            player.toggleMute()
            let opened = await until { store.hero.phase == .expanded }
            check(opened && flightCount == i + 1, "interactive \(i)")
            check(player.inlineSurface?.window != nil, "detail surface \(i)")
            if let w = player.inlineSurface?.window, let container = w.contentView {
                note("target \(w.frame) content \(container.bounds)")
                check(w.standardWindowButton(.closeButton)?.isEnabled == true,"native controls")
                if !NSApp.isActive && (recordsGeometry || controlTest || CommandLine.arguments.contains("transport")) {
                    note("SKIP key window when the test process is inactive")
                } else { check(w.isKeyWindow,"focus active=\(NSApp.isActive) window=\(NSApp.keyWindow === w)") }
                same(measuredWindow, w.frame, "opening frame")
                same(measuredStage, actual(player.inlineSurface), "opening stage")
                if let like = find(container,ReactionPress.Area.self) {
                    let p = like.convert(.init(x:like.bounds.midX,y:like.bounds.midY),to:nil)
                    let hit = container.hitTest(p)
                    check(hit === like, "detail like hit test \(String(describing:hit.map {type(of:$0)}))")
                }
            }
            if focus, let w = player.inlineSurface?.window {
                if recordsGeometry {
                    await wait(470) // Keep the native corners still through the handoff.
                    let area = main.screen!.visibleFrame
                    if i == 1 || i == 3 {
                        w.setContentSize(NSSize(width: i == 1 ? 880 : 1030, height: i == 1 ? 555 : 655))
                        w.setFrameOrigin(NSPoint(x: area.minX + (i == 1 ? 26 : 160), y: area.minY + 16))
                    }
                    if i == 2 {
                        w.setFrameTopLeftPoint(NSPoint(x: area.maxX-w.frame.width-8, y: area.maxY))
                        main.setFrameOrigin(NSPoint(x: main.frame.minX+36, y: main.frame.minY))
                    }
                    if i == 4, let scroll = find(content, NSScrollView.self, filter: { $0.visibleRect.width > 600 && $0.visibleRect.height > 400 }) {
                        let clip = scroll.contentView
                        let dy = (actual(current.source.cover)?.midY ?? 500) > main.frame.midY ? 90.0 : -90.0
                        clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY - dy))
                        scroll.reflectScrolledClipView(clip)
                    }
                    if i == 5 { w.setContentSize(NSSize(width: 1111, height: 641)) }
                }
                await wait(640)
                expectedCard = actual(current.source.cover)
                expectedTarget = w.frame
                expectedStage = actual(player.inlineSurface)
                check(current.source.representedID == current.video.id && current.source.cover?.window === main,
                      "same source identity \(current.video.id)")
                if recordsGeometry, i == 2 || i == 4 {
                    check(expectedCard != departure, "source moved while detail was open")
                }
                let before = returningCount
                note("close \(i)")
                if i % 2 == 0 { store.hero.close() }
                else { w.performClose(nil) }
                trace(store, index: i, opening: false)
                check(await until { store.hero.phase == .idle }, "close \(i)")
                check(returningCount == before+1, "one return animation \(i)")
                current.hover(false)
                await wait(480)
                continue
            }
            let startedPlaying = await until(15000) { player.isVideoFrameReady && player.player.rate > 0 }
            if !startedPlaying {
                note("wait state item=\(player.player.currentItem?.status.rawValue ?? -1) transport=\(player.player.timeControlStatus.rawValue) ready=\(player.isVideoFrameReady) error=\(player.streamError != nil)")
            }
            check(startedPlaying, "video frame & autoplay \(i)")
            await wait(460)
            if appearance, let window = player.inlineSurface?.window {
                let ui = InterfacePreferences.shared
                func scheme(_ window: NSWindow) -> NSAppearance.Name? {
                    window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
                }
                check(scheme(window) == .darkAqua && scheme(main) == .aqua, "dark video with light main")
                let item = player.player.currentItem
                player.togglePlayPause()
                check(!player.showsPause && !player.wantsPlayback, "TV play glyph when paused")
                note("TV paused")
                await wait(880)
                ui.playTint = .pink
                note("TV paused pink")
                await wait(640)
                ui.playTint = .colorless
                player.togglePlayPause()
                check(player.showsPause && player.wantsPlayback, "TV pause glyph when playing")
                note("TV resumed")
                await wait(540)
                if let area = find(window.contentView!, NativeDragArea.MouseArea.self, filter: { $0.config?.kind == .track }) {
                    check(area.bounds.height >= 26, "scrub target height \(area.bounds.height)")
                    let point = NSPoint(x: area.bounds.width/3, y: 1)
                    area.config?.hover?(point)
                    await wait(620)
                    area.config?.hover?(nil)
                } else { check(false, "no scrub hit area") }
                if CommandLine.arguments.contains("samples") {
                    for item in ["speed","quality"] {
                        note("popover " + item)
                        showOptions?(item)
                        await wait(620)
                        showOptions?("")
                        await wait(390)
                    }
                    check(ui.fontScale == 1 && ui.headingScale == 1 && ui.videoScale == 1 &&
              ui.previewScale == 1.15 && ui.previewIconScale == 1.05 && ui.introScale == 1.1 &&
              ui.commentScale == 1.1, "user font defaults")
        ui.subtitlesOn = false
        ui.filterWords = ["短剧"]
        ui.hidePromotion = true
        ui.filterEnabled = true
        ui.transportShape = .television
                    ui.playShape = .play
                    player.togglePlayPause()
                    note("independent circular stage TV transport")
                    await wait(660)
                    ui.transportShape = .play
                    ui.playShape = .television
                    ui.timelineMode = .picture
                    await wait(500)
                    if let tracker = find(window.contentView!, PictureEdgeTracker.Edge.self) {
                        note("picture tracker \(tracker.bounds)")
                        tracker.sample(CGPoint(x: 40,y: tracker.bounds.height * 0.6))
                        await wait(350)
                        check(find(window.contentView!, NativeDragArea.MouseArea.self, filter: { $0.config?.kind == .track }) == nil,
                              "inside track hidden away from bottom")
                        tracker.sample(CGPoint(x: 40,y: 10))
                        await wait(480)
                        if let area = find(window.contentView!, NativeDragArea.MouseArea.self, filter: { $0.config?.kind == .track }) {
                            let rectangle = window.convertToScreen(area.convert(area.bounds,to:nil))
                            let video = window.convertToScreen(tracker.convert(tracker.bounds,to:nil))
                            check(video.contains(rectangle), "track within picture \(rectangle) video=\(video)")
                            func drag(_ ratio: CGFloat, _ type: NSEvent.EventType) {
                                let point = area.convert(NSPoint(x: ratio * area.bounds.width, y: 13), to: nil)
                                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                      eventNumber: 1, clickCount: 1, pressure: 1) {
                                    NSApp.sendEvent(event)
                                }
                            }
                            drag(0.15,.leftMouseDown)
                            await wait(180)
                            drag(0.61,.leftMouseDragged)
                            await wait(370)
                            tracker.sample(nil)
                            await wait(140)
                            check(player.scrubbing, "native dragging survives pointer leaving")
                            let target = player.clock.duration * 0.38
                            drag(0.38,.leftMouseUp)
                            note("drag target \(target) visible \(player.clock.currentTime)")
                            check(abs(player.clock.currentTime-target) < 0.2 && !player.scrubbing, "release pinned immediately")
                            tracker.sample(CGPoint(x: 70,y: 12))
                            check(await until(8000) { player.clock.seekTarget == nil && abs(player.player.currentTime().seconds-target) < 0.2 }, "frame and playhead landed")
                            await wait(660)
                            tracker.sample(nil)
                            await wait(400)
                            check(!player.wantsPlayback, "drag did not toggle playback")
                        } else { check(false,"track missing near picture edge") }
                    } else { check(false,"picture tracking missing") }
                    ui.timelineMode = .controls
                    if !player.wantsPlayback { player.togglePlayPause() }
                    await wait(550)
                }
                ui.videoAppearance = .match
                await wait(560)
                check(scheme(window) == .aqua, "live video appearance matches main")
                ui.videoAppearance = .dark
                await wait(540)
                check(scheme(window) == .darkAqua && player.player.currentItem === item, "dark restored without item change")
                if let area = find(window.contentView!, NativeDragArea.MouseArea.self, filter: { $0.config?.kind == .track }) {
                    area.config?.hover?(NSPoint(x: 1, y: 1))
                    note("leave preview active through close")
                    await wait(530)
                }
            }
            if controlTest {
                let controls = FullscreenControls()
                let p = NSPoint(x: 75, y: 80)
                controls.begin(player)
                controls.pointerMoved(to: .zero)
                controls.revealDock(for: player)
                check(!player.fullscreenDockVisible && player.fullscreenDockHeight == 0, "entry is clear")
                controls.settled(at: p)
                controls.pointerMoved(to: p)
                check(!player.fullscreenDockVisible, "stable pointer does not reveal")
                controls.pointerMoved(to: .init(x: p.x+10, y: p.y))
                check(player.fullscreenDockVisible, "motion reveals controls")
                await wait(3920)
                check(!player.fullscreenDockVisible, "playing dock hides after idle")
                player.togglePlayPause()
                controls.revealDock(for: player)
                await wait(3700)
                check(player.fullscreenDockVisible, "pause keeps controls available")
                controls.hide()
                controls.pointerMoved(to: .zero)
                check(!player.fullscreenDockVisible && !player.fullScreenSettled, "exit ignores pointer")
                controls.reset()
                controls.revealDock(for: player)
                check(!player.fullscreenDockVisible, "old player cannot reopen controls")
            }
            if edge, let w = player.inlineSurface?.window {
                let key = store.hero.handleWindowKey
                check(key(49,false,w) && !player.wantsPlayback && player.player.rate == 0, "space pauses immediately")
                check(key(49,true,w) && !player.wantsPlayback, "held space does not repeat")
                await wait(410)
                if let root = w.contentView, let fold = find(root, PauseScrollArea.Area.self) {
                    let item = player.player.currentItem
                    let before = player.clock.currentTime
                    note("fold open")
                    for _ in 0..<18 { _ = fold.scroll(by: 18, y: 90); await wait(12) }
                    await wait(520)
                    check(fold.config?.progress == 1 && player.attachedPicture, "paused fold compact")
                    for delta in [-65, 25, -120, 40, -220] { _ = fold.scroll(by: CGFloat(delta), y: 90); await wait(42) }
                    await wait(450)
                    check(fold.config?.progress == 0, "fold restored")
                    _ = fold.scroll(by: 270, y: 150)
                    await wait(390)
                    check(item === player.player.currentItem && abs(before-player.clock.currentTime)<0.15 && !player.wantsPlayback, "paused fold retained timeline")
                } else { check(false,"missing fold target") }
                check(commentsTab?.wrappedValue == false, "opens on overview")
                commentsTab?.wrappedValue = true
                await wait(850)
                check(commentsTab?.wrappedValue == true, "comments selected")
                if let root = w.contentView {
                    let editor: NSView? = find(root, NSTextView.self) { $0.isEditable && $0.convert($0.bounds, to: nil).midX > w.frame.width * 0.65 }
                        ?? find(root, NSTextField.self) { $0.isEditable && $0.convert($0.bounds, to: nil).midX > w.frame.width * 0.65 }
                    check(editor != nil && w.makeFirstResponder(editor) && !key(49,false,w) && !player.wantsPlayback, "comment editor owns space")
                }
                await wait(340)
                commentsTab?.wrappedValue = false
                await wait(360)
                check(commentsTab?.wrappedValue == false && !(w.firstResponder is NSTextView), "return to overview releases focus")
                check(key(49,false,w) && player.wantsPlayback, "space resumes")
                await wait(425)
                if let root = w.contentView, let fold = find(root, PauseScrollArea.Area.self) {
                    check(fold.config?.progress == 0 && !fold.scroll(by: 200,y:20), "resume expands and ignores playback scroll")
                }
                let base = w.frame
                w.setFrameOrigin(NSPoint(x:base.minX + 30, y:base.minY - 22))
                await wait(180)
                check(abs(w.frame.minX - base.minX - 30)<1, "movable independent window")
                w.setContentSize(NSSize(width:875,height:575))
                await wait(400)
                check((player.inlineSurface?.bounds.width ?? 0) > 430 && w.frame.width == 875, "resized with live player")
                w.setFrame(base,display:true)
                await wait(480)
            }
            if tabs, let owner = player.inlineSurface?.window {
                await verifyTabs(owner, store, player)
            }
            if history, let owner = player.inlineSurface?.window {
                let start = session.current
                let bar = owner.toolbar?.items.first { $0.itemIdentifier.rawValue == "WatchBack" }
                check(bar != nil && bar?.isEnabled == false, "no back item enabled before first related")
                let detail = try? await store.videoService.fetchVideoDetail(bvid: start.bvid)
                let others = (detail?.related ?? []).filter { $0.bvid != current.video.bvid && !$0.bvid.isEmpty }
                guard let second = others.first, let third = others.dropFirst().first(where: { $0.bvid != second.bvid }) else {
                    check(false, "no related videos"); finish()
                }
                func observed(_ id: String, playing: Bool) async {
                    let ok = await until(12500) {
                        player.isVideoFrameReady && player.attachedPicture && player.picture.isReadyForDisplay
                        && player.clock.seekTarget == nil && (player.player.rate > 0) == playing
                        && (player.inlineSurface?.window === owner)
                    }
                    check(ok, "visible layer \(id) playing=\(playing)")
                    await wait(290)
                    note("check video \(id) at \(player.clock.currentTime) playing=\(playing) frame=\(actual(player.inlineSurface) ?? .zero)")
                    await wait(640)
                }
                func forward(_ card: BiliVideoCard) async {
                    let old = player.player.currentItem
                    let oldLayer = player.picture
                    store.hero.select(card, in: session, appStore: store)
                    check(player.player.currentItem !== old && oldLayer.player == nil && oldLayer.superlayer == nil, "old item detached before related")
                    await observed(card.bvid, playing:true)
                }
                func back(_ target: BiliVideoCard, playing: Bool) async {
                    let saved = session.previous.last?.position ?? -1
                    if let bar, let action = bar.action, bar.isEnabled {
                        NSApp.sendAction(action, to: bar.target, from: bar)
                    } else { check(false,"missing enabled native back item") }
                    check(target.bvid == session.current.bvid && store.hero.session?.player === player, "back to previous BV")
                    await observed(target.bvid, playing:playing)
                    check(abs(saved - player.clock.currentTime) < (playing ? 3.5 : 0.22), "restored time")
                }
                await observed(start.bvid, playing: true)
                await forward(second)
                await back(start, playing:true)
                await forward(second)
                player.togglePlayPause()
                await wait(290)
                await forward(third)
                await back(second, playing:false)
                player.togglePlayPause()
                await observed(second.bvid, playing:true)
                await back(start, playing:true)
                store.hero.select(second, in: session, appStore: store)
                await wait(80)
                await back(start, playing:true)
                check(session.previous.isEmpty && bar?.isEnabled == false, "back history exhausted")
            }
            if full {
                for n in 1...(green ? 1 : 2) {
                    if n == 2, let other = cards.first(where: { $0.video.bvid != current.video.bvid && !$0.video.bvid.isEmpty }) {
                        let previous = player.player.currentItem
                        store.hero.select(other.video, in: session, appStore: store)
                        check(await until(14000) { player.player.currentItem !== previous && player.player.rate > 0 && player.isVideoFrameReady }, "second fullscreen video advancing")
                        commentsTab?.wrappedValue = true
                        await wait(450)
                        if let root = player.inlineSurface?.window?.contentView,
                           let input = find(root, NSTextView.self, filter: { $0.isEditable }) {
                            player.inlineSurface?.window?.makeFirstResponder(input)
                        }
                        note("enter after comments")
                    }
                    InterfacePreferences.shared.timelineMode = n == 2 ? .picture : .controls
                    let same = player.player.currentItem
                    let originalOptions = NSApp.presentationOptions
                    let startTime = CACurrentMediaTime()
                    note("enter \(n)")
                    let presentationProbe = Task { @MainActor in
                        var lastValue = ""
                        for _ in 0..<110 {
                            let system = NSApp.currentSystemPresentationOptions
                            let dock = system.contains(.autoHideDock) || system.contains(.hideDock)
                            let menu = system.contains(.autoHideMenuBar) || system.contains(.hideMenuBar)
                            let state = "menu=\(menu) dock=\(dock) system=\(system.rawValue) requested=\(NSApp.presentationOptions.rawValue)"
                            if state != lastValue {
                                note("system bars \(Int(1000 * (CACurrentMediaTime()-startTime)))ms \(state)")
                                lastValue = state
                            }
                            await wait(15)
                        }
                    }
                    BiliFullscreenPlayerManager.shared.enterFullscreen(controller: player, coverURL: current.video.coverURL, isLive:false, appStore:store, onSelectQuality:nil)
                    let requested = NSApp.presentationOptions
                    check(requested.contains(.autoHideDock) && requested.contains(.autoHideMenuBar), "system chrome requested at entry")
                    check(!player.fullscreenDockVisible && player.fullscreenDockHeight == 0, "entry has no dock or reserved space \(n)")
                    check(await until { player.fullScreenSettled }, "fullscreen \(n)")
                    await wait(230)
                    check(!player.fullscreenDockVisible, "no automatic dock reveal \(n)")
                    if let cinema = NSApp.windows.first(where: { $0.title == "全屏播放" && $0.isVisible }) {
                        for button in [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton] {
                            let view = cinema.standardWindowButton(button)
                            check(view != nil && view?.isHidden == false && view?.alphaValue == 1, "native fullscreen button \(button.rawValue) restored")
                            note("traffic light \(button.rawValue) enabled=\(view?.isEnabled == true) hiddenAncestor=\(view?.isHiddenOrHasHiddenAncestor == true)")
                        }
                    }
                    let originalDanmaku = store.danmakuSettings.isEnabled
                    if n == 1 { BiliFullscreenPlayerManager.shared.revealDock(for: player) }
                    else { BiliFullscreenPlayerManager.shared.controls.pointerMoved(to: CGPoint(x: 585, y: 85), bottom: 0) }
                    check(await until(1300) { toggleOverlay != nil }, "fullscreen danmaku button mounted \(n)")
                    toggleOverlay?()
                    await wait(250)
                    check(originalDanmaku != store.danmakuSettings.isEnabled, "fullscreen toggles live danmaku setting \(n)")
                    toggleOverlay?()
                    check(originalDanmaku == store.danmakuSettings.isEnabled, "restore danmaku setting \(n)")
                    if n == 2 {
                        let point = NSEvent.mouseLocation
                        let manager = BiliFullscreenPlayerManager.shared
                        manager.controls.pointerMoved(to: CGPoint(x: point.x + 90,y: 300), bottom: 0)
                        await wait(220)
                        manager.controls.pointerMoved(to: CGPoint(x: point.x + 90,y: 300), bottom: 0)
                        check(!player.fullscreenDockVisible, "stationary pointer ignored")
                        let lower = NSPoint(x: point.x + 15, y: 60)
                        manager.controls.pointerMoved(to: lower, bottom: 0)
                        check(player.fullscreenDockVisible, "lower zone reveals control dock")
                        player.scrubbing = true
                        manager.controls.pointerMoved(to: NSPoint(x: lower.x, y: 220), bottom: 0)
                        await wait(180)
                        check(player.fullscreenDockVisible, "controls retained while dragging")
                        player.scrubbing = false
                        await wait(210)
                        check(!player.fullscreenDockVisible, "upper zone hides dock")
                        manager.controls.pointerMoved(to: lower, bottom: 0)
                        check(player.fullscreenDockVisible, "reenter bottom zone")
                        // Finish the test motion at the real mouse position.
                        // Treat actual pointer use or playback changes as new
                        // activity instead of counting it as a period of idle.
                        manager.controls.pointerMoved(to: point)
                        let idle = await until(9800) {
                            CACurrentMediaTime() - manager.controls.lastActivity > 3.85
                        }
                        let elapsed = CACurrentMediaTime() - manager.controls.lastActivity
                        note("idle sample \(elapsed) playing=\(player.wantsPlayback) rate=\(player.player.rate)")
                        check(idle, "observed uninterrupted idle interval")
                        check(idle && !player.fullscreenDockVisible, "dock hides after inactivity")
                    }
                    await wait(460)
                    await presentationProbe.value
                    note("exit \(n)")
                    if n == 2 { player.togglePlayPause(); await wait(260) }
                    if let window = NSApp.windows.first(where: { $0.title == "全屏播放" && $0.isVisible }),
                       let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: n == 1 ? 0 : (player.inlineSurface?.window?.windowNumber ?? window.windowNumber),
                           context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                           isARepeat: false, keyCode: 53) {
                        note("key check active=\(NSApp.isActive) activeSpace=\(window.isOnActiveSpace) main=\(window.isMainWindow) inlineKey=\(player.inlineSurface?.window?.isKeyWindow == true) target=\(NSApp.keyWindow?.windowNumber ?? 0) window=\(window.windowNumber)")
                        check(window.isKeyWindow, "playback has keyboard focus")
                        if !green { note("send ESC paused=\(!player.wantsPlayback) destination=\(escape.windowNumber)") }
                        if green {
                            note("press native green")
                            window.standardWindowButton(.zoomButton)?.performClick(nil)
                            let left = await until(3800) { !player.isFullscreen }
                            check(left, "green button exits full screen")
                            if !left { NSApp.sendEvent(escape) }
                        } else {
                            NSApp.sendEvent(escape)
                        }
                    } else { check(false, "missing full screen event target") }
                    check(await until { !player.isFullscreen }, "desktop \(n)")
                    await wait(500)
                    check(NSApp.presentationOptions == originalOptions, "original system presentation restored")
                    if n == 2 {
                        check(!player.wantsPlayback && player.player.rate == 0, "pause retained through ESC")
                        player.togglePlayPause()
                        await wait(300)
                    }
                    check(player.player.currentItem === same && player.player.rate > 0 && player.picture.superlayer === player.inlineSurface?.layer, "same playing item and inline layer \(n)")
                }
            }
            note("close \(i)")
            store.hero.close()
            check(await until { store.hero.phase == .idle }, "close \(i)")
            current.hover(false)
            await wait(590)
            if edge {
                current.hover(true)
                await wait(260)
                current.open()
                store.hero.session?.player.toggleMute()
                await wait(120)
                store.hero.close()
                check(await until { store.hero.phase == .idle }, "interrupt in flight")
                await wait(460)
                InterfacePreferences.shared.animate = false
                current.open()
                store.hero.session?.player.toggleMute()
                check(store.hero.phase == .expanded, "instant open without animation")
                await wait(640)
                store.hero.close()
                check(store.hero.phase == .idle, "instant close without animation")
                InterfacePreferences.shared.animate = true
            }
        }
        if recordsGeometry, let card = cards.first(where: { $0.source.mounted }) {
            for delay in [12, 130, 245] {
                card.hover(true)
                await wait(275)
                expectedCard = actual(card.source.cover)
                expectedTarget = nil
                expectedStage = nil
                card.open()
                store.hero.session?.player.toggleMute()
                await wait(delay)
                store.hero.close()
                check(await until { store.hero.phase == .idle }, "cancel at \(delay) ms")
                await wait(200)
                check(store.hero.session == nil && !card.source.lifted && !card.source.tracking &&
                      !NSApp.windows.contains { $0 is WatchTransitionWindow && $0.isVisible }, "no orphan surfaces")
                card.hover(false)
            }
        }
        if appearance { InterfacePreferences.shared.restoreDefaults() }
        if focus || appearance { store.appearance = "system" }
        finish()
    }
    static func finish() -> Never {
        note("DONE \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}

extension ExperienceCheck {
    static func discovery(_ store: AppStore, _ main: NSWindow, _ root: NSView) async {
        let ui = InterfacePreferences.shared
        ui.restoreDefaults()
        store.appearance = "light"
        let start = main.frame
        defer { ui.restoreDefaults(); store.appearance = "system" }
        func grid() -> NSScrollView? {
            find(root, NSScrollView.self) { $0.visibleRect.width > 600 && $0.visibleRect.height > 400 }
        }
        await wait(450)
        let initial = homeColumnCount
        check(initial == 4, "four initial columns")
        for width in [960, 1177, 1440, 1280] {
            main.setFrame(NSRect(x: (1512-CGFloat(width))/2, y: start.minY, width: CGFloat(width), height: start.height), display:true)
            await wait(700)
            note("grid width \(width) columns \(homeColumnCount) grid \(grid()?.visibleRect.width ?? 0)")
            check((2...5).contains(homeColumnCount), "bounded columns")
        }
        check(HomeFeedView.columnCount(width: 2400, scale: 1) == 5, "wide grid cap")
        if let area = grid(), let document = area.documentView {
            let clip = area.contentView
            let initial = clip.bounds.minY
            let maxOffset = max(0, min(900, document.frame.height - clip.bounds.height - initial))
            note("scroll begin distance \(maxOffset)")
            for index in 0...200 {
                let phase = Double(index)/100
                clip.scroll(to: NSPoint(x: 0, y: initial + maxOffset * (1-abs(phase-1))))
                area.reflectScrolledClipView(clip)
                await wait(8)
            }
            note("scroll end")
            check(maxOffset > 300 && abs(clip.bounds.minY-initial)<5, "round trip scroll")
        } else { check(false,"feed scroll view missing") }
        note("refresh now")
        store.pageActions.refresh()
        await wait(1400)
        check(!cards.isEmpty && store.pageActions.refreshingID == nil,"refresh done")
        ui.actionStyle = .tinted
        await wait(500)
        for scheme in ["light","dark"] {
            store.appearance = scheme
            await wait(400)
            note("expand \(scheme)")
            withAnimation(BiliMotion.curve(.spring(duration: 0.46, bounce: 0.045))) { store.searchPresented = true }
            await wait(990)
            note("collapse \(scheme)")
            withAnimation(BiliMotion.curve(.spring(duration: 0.38, bounce: 0.02))) { store.searchPresented = false }
            await wait(720)
        }
        searchText?.wrappedValue = "西游"
        await wait(130)
        searchText?.wrappedValue = "三国演义"
        await wait(1120)
        check(!matches.isEmpty && matches.contains(where: { $0.contains("三国") }), "latest search suggestions")
        searchText?.wrappedValue = ""
        await wait(220)
        check(matches.isEmpty, "clear suggestions")
        if let first = cards.first {
            first.hover(true)
            await wait(230)
            for name in ["magnifyingglass","arrow.clockwise","arrow.up.to.line"] {
                hoverControls[name]?.wrappedValue = true
                await wait(180)
                check(!first.source.hovered, "card suppressed \(name)")
                hoverControls[name]?.wrappedValue = false
                await wait(220)
                check(first.source.hovered, "card restored \(name)")
            }
            first.hover(false)
        }
        store.selectedTab = .popular
        await wait(450)
        check(store.pageActions.scope?.isEmpty == false, "local search on popular")
        store.pageActions.term = "筛选"
        check(store.pageActions.matches(["示例","筛选测试"]) { $0 } == ["筛选测试"], "filter within active scope")
        store.selectedTab = .search
        await wait(400)
        check(store.pageActions.scope == nil && store.pageActions.term.isEmpty, "scope cleared on page change")
        store.returnToPreviousTab()
        check(store.selectedTab == .popular, "back search to popular")
        store.returnToPreviousTab()
        check(store.selectedTab == .home, "back popular to home")
        await wait(500)
    }
}

extension ExperienceCheck {
    /// Only target our own NSScrollView, never post CGEvents to the system.
    static func wheel(_ store: AppStore, _ main: NSWindow, _ root: NSView) async {
        let ui = InterfacePreferences.shared
        ui.restoreDefaults()
        let original = main.frame
        defer { ui.restoreDefaults(); store.appearance = "system" }
        for width in [1280,960,1440] {
            main.setFrame(NSRect(x:(1512-CGFloat(width))/2, y:original.minY, width: CGFloat(width),height: original.height),display:true)
            await wait(680)
            guard let area = find(root, NSScrollView.self,filter: { $0.visibleRect.width > 600 && $0.visibleRect.height > 400 }) else {
                check(false, "missing feed scroller")
                return
            }
            let before = area.contentView.bounds.minY
            var peak = before
            let screen = main.convertPoint(toScreen: CGPoint(x: main.frame.width/2,y:main.frame.height/2))
            let loc = CGPoint(x:screen.x, y:CGDisplayBounds(CGMainDisplayID()).height-screen.y)
            let paced = CommandLine.arguments.contains("paced")
            let start = ContinuousClock.now
            note("wheel start \(width)")
            for i in 0..<288 {
                let amount: Int32 = ((i / 72) % 2 == 0 ? -23 : 23)
                if let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,wheelCount: 1, wheel1: amount, wheel2: 0, wheel3: 0) {
                    e.location = loc
                    if let event = NSEvent(cgEvent:e) { area.scrollWheel(with: event) }
                }
                peak = max(peak, area.contentView.bounds.minY)
                if paced {
                    try? await Task.sleep(until: start.advanced(by: .seconds(Double(i + 1) / 120)), tolerance: .microseconds(150))
                } else { await wait(8) }
            }
            note("wheel end \(width) travel \(Int(peak-before))")
            check(peak - before > 400, "wheel moved grid \(width)")
            store.pageActions.toTop(in:main)
            await wait(620)
            check(area.contentView.bounds.minY < 1,"back after wheel \(width)")
        }
        main.setFrame(original,display:true)
        for (scheme,material,style) in [("light",FloatingMaterial.regular,ActionStyle.clear),
               ("light",.clear,.clear),("dark",.regular,.tinted),("dark",.clear,.tinted),
               ("dark",.clear,.clear),("light",.clear,.tinted)] {
            store.appearance = scheme
            ui.floatingMaterial = material
            ui.actionStyle = style
            await wait(520)
            note("tools \(scheme) \(material) \(style)")
            await wait(240)
            withAnimation(BiliMotion.curve(.spring(duration: 0.46,bounce:0.045))) { store.searchPresented = true }
            await wait(680)
            withAnimation(BiliMotion.curve(.spring(duration: 0.38,bounce:0.02))) { store.searchPresented = false }
            await wait(680)
        }
    }
}

/// The fixture cannot reach an account, the service or its image CDN.
private final class FolderFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url,
              let response = HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil) else { return }
        let result: String
        switch url.path {
        case "/x/web-interface/nav":
            result = #"{"code":0,"data":{"isLogin":true,"mid":1,"uname":"本地测试"}}"#
        case "/x/v3/fav/folder/created/list":
            result = #"{"code":0,"data":{"list":[{"id":1,"title":"测试收藏夹","media_count":4}],"has_more":false}}"#
        case "/x/v3/fav/resource/list":
            let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func field(_ name: String) -> String? { fields.first { $0.name == name }?.value }
            if field("keyword") == "直到" && field("type") == "1" {
                result = #"{"code":0,"data":{"has_more":false,"medias":[{"id":15,"bvid":"BVLocal15","title":"直到春日到来 · 跨收藏夹样本"}]}}"#
            } else if field("keyword") == "样本 2" && field("type") == "0" {
                result = #"{"code":0,"data":{"has_more":false,"medias":[{"id":2,"bvid":"BVLocal2","title":"本地样本 2"}]}}"#
            } else if field("keyword") != nil {
                result = #"{"code":0,"data":{"has_more":false,"medias":[]}}"#
            } else {
            result = #"{"code":0,"data":{"has_more":false,"medias":[{"id":1,"bvid":"BVLocal1","title":"本地样本 1"},{"id":2,"bvid":"BVLocal2","title":"本地样本 2"},{"id":3,"bvid":"BVLocal3","title":"本地样本 3"},{"id":4,"bvid":"BVLocal4","title":"本地样本 4"}]}}"#
            }
        default: result = #"{"code":-404,"message":"test only"}"#
        }
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(result.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
extension ExperienceCheck {
    static func folders(_ store: AppStore) async {
        let actions = store.pageActions
        check(await until { store.isLoggedIn && store.hero.host?.window != nil && actions.scope == "" }, "fixture account ready")
        guard let folders = try? await store.spaceService.fetchFavoriteLibrary(mid: 1),
              let first = folders.first else { check(false,"fixture folder missing");return }
        let ui = InterfacePreferences.shared
        ui.restoreDefaults()
        for (scheme,speed,animate) in [("light",1.0,true),("dark",1.5,true),("light",1.0,false)] {
            store.appearance = scheme
            ui.animate = animate
            ui.speed = speed
            await wait(630)
            note("fixture enter folders \(scheme) \(animate)")
            store.openLibrary(.favorites)
            check(await until { actions.scope == "收藏夹" }, "folder list active")
            await wait(580)
            favoriteSearch = nil
            withAnimation(BiliMotion.curve(.snappy)) { store.searchPresented = true }
            await wait(480)
            scopedQuery?.wrappedValue = "直"
            await wait(90)
            scopedQuery?.wrappedValue = "直到"
            check(await until { favoriteSearch?.0 == true && favoriteSearch?.1 == "直到" &&
                favoriteSearch?.2 == 1 && cards.count == 1 && cards.first?.video.aid == 15 },
                "live matches across all folders, no submit")
            await wait(640)
            scopedQuery?.wrappedValue = ""
            check(await until { actions.term.isEmpty && cards.isEmpty }, "clear restores folders")
            scopedQuery?.wrappedValue = first.title
            await wait(410)
            note("fixture enter folder detail")
            store.libraryPath.append(BiliRoute.favoriteFolder(first))
            check(await until { actions.scope == "收藏夹中的视频" && cards.count == 4 }, "four fixture cards")
            check(actions.term.isEmpty,"old list filter removed")
            await wait(650)
            favoriteSearch = nil
            store.searchPresented = true
            await wait(350)
            scopedQuery?.wrappedValue = "样本 2"
            check(await until { favoriteSearch?.0 == false && favoriteSearch?.1 == "样本 2" &&
                cards.count == 1 && cards.first?.video.aid == 2 }, "current folder local and remote deduplication")
            let detailID = actions.activeID
            actions.refresh()
            check(await until { actions.refreshingID == nil && actions.activeID == detailID && cards.count == 1 }, "refresh current folder with filter")
            await wait(350)
            note("fixture back to folder list")
            store.libraryPath.removeLast()
            check(await until { actions.scope == "收藏夹" && actions.term.isEmpty && actions.activeID != detailID }, "return restores folder actions")
            await wait(650)
            store.libraryPath.removeLast()
            check(await until { actions.scope == "" && store.libraryPath.isEmpty }, "return restores My page")
        }
        store.appearance = "system"
        ui.restoreDefaults()
    }
}

extension ExperienceCheck {
    static func verifyTabs(_ owner: NSWindow, _ store: AppStore, _ player: BiliPlayerController) async {
        guard let start = segmentProbes["简介"], let end = segmentProbes["评论"],
              start.window === owner, end.window === owner else { check(false,"missing segments"); return }
        func centre(_ view: NSView) -> NSPoint {
            view.convert(NSPoint(x: view.bounds.midX,y: view.bounds.midY), to:nil)
        }
        func send(_ type: NSEvent.EventType,_ p: CGPoint) {
            if let event = NSEvent.mouseEvent(with:type,location:p,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                   windowNumber:owner.windowNumber,context:nil,eventNumber:2,clickCount:1,pressure:1) {
                NSApp.sendEvent(event)
            }
        }
        func click(_ p: CGPoint) {
            send(.leftMouseDown,p)
            send(.leftMouseUp,p)
        }
        let a = centre(start), b = centre(end)
        let item = player.player.currentItem
        note("tabs click \(a) \(b)")
        click(b)
        await wait(580)
        check(commentsTab?.wrappedValue == true,"click selects comments")
        click(a)
        await wait(460)
        check(commentsTab?.wrappedValue == false,"click returns to overview")
        note("tabs drag")
        send(.leftMouseDown,a)
        await wait(330)
        for i in 1...20 {
            send(.leftMouseDragged,.init(x:a.x+(b.x-a.x)*CGFloat(i)/20,y:b.y))
            await wait(17)
        }
        send(.leftMouseUp,b)
        await wait(460)
        check(commentsTab?.wrappedValue == true,"drag selects comments")
        for point in [a,b,a,b,a] { click(point); await wait(86) }
        await wait(510)
        check(commentsTab?.wrappedValue == false,"interrupted selection resolves to last click")
        check(player.player.currentItem === item, "switching sections keeps current movie")
        let live = relatedProbes.values.filter { $0.0.window === owner && $0.0.bounds.height >= 40 }
        note("active related views \(live.count)")
        if let pair = live.first(where: {
            let rect = $0.0.convert($0.0.bounds, to: nil)
            return owner.contentLayoutRect.contains(rect) && rect.minY > 12 && rect.maxY < owner.contentLayoutRect.maxY - 68
        }) {
            let (view, hover) = pair
            note("related hover \(String(describing: actual(view)))")
            hover.wrappedValue = true
            await wait(650)
            let loc = view.convert(NSPoint(x:118,y:18),to:nil)
            click(loc)
            await wait(320)
            check(store.showLoginSheet && player.player.currentItem === item,"related watch later is independent")
            store.showLoginSheet = false
            hover.wrappedValue = false
            await wait(480)
        } else { note("SKIP no visible related video") }
        relatedProbes = [:]
    }
}
