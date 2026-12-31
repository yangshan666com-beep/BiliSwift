import AppKit
import OSLog
import BiliCore
import SwiftUI

/// AppKit normally fits new titled windows between the menu bar and Dock.
/// A staging window must occupy the exact same display rect as its Space.
private final class PlaybackSpaceWindow: NSWindow {
    var leave: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { if !event.isARepeat { leave?() }; return }
        super.keyDown(with: event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 && event.type == .keyDown && attachedSheet == nil {
            if !event.isARepeat { leave?() }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func cancelOperation(_ sender: Any?) { leave?() }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53, attachedSheet == nil {
            if !event.isARepeat { leave?() }
            return
        }
        super.sendEvent(event)
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    static func playbackFrame(on screen: NSScreen) -> CGRect {
        let bounds = screen.frame, insets = screen.safeAreaInsets
        return CGRect(x: bounds.minX + insets.left, y: bounds.minY + insets.bottom,
                      width: bounds.width - insets.left - insets.right,
                      height: bounds.height - insets.top - insets.bottom)
    }
}

/// The hosting view stays at its final resolution. Only a uniform transform
/// and a clip interpolate, so the video and danmaku do not re-layout at 120 Hz.
@MainActor @Observable
private final class SpaceTransition {
    var expanded = false
    var start = CGRect.zero

    func move(to expanded: Bool, duration: TimeInterval = 0.195, completion: @escaping @MainActor () -> Void) {
        let seconds = BiliMotion.duration(duration)
        let animation: Animation? = seconds > 0 ? .smooth(duration: seconds, extraBounce: 0.025) : nil
        withAnimation(animation, completionCriteria: .removed) {
            self.expanded = expanded
        } completion: {
            Task { @MainActor in completion() }
        }
    }
}

private struct PlayerSpace: ViewModifier {
    let transition: SpaceTransition
    let controller: BiliPlayerController

    func body(content: Content) -> some View {
        GeometryReader { proxy in
            let target = CGRect(origin: .zero, size: proxy.size)
            let amount: CGFloat = transition.expanded ? 1 : 0
            let start = transition.start
            let rect = CGRect(x: start.minX * (1 - amount), y: start.minY * (1 - amount),
                              width: start.width + (target.width - start.width) * amount,
                              height: start.height + (target.height - start.height) * amount)
            let dock = controller.fullscreenDockHeight
            let video = controller.videoSize
            let aspect = video.height > 0 ? video.width / video.height : 16.0 / 9.0
            let sourceHeight = min(start.height, start.width / aspect)
            let destinationHeight = min(target.height - dock, target.width / aspect)
            let initialScale = sourceHeight / max(destinationHeight, 1)
            let scale = initialScale + (1 - initialScale) * amount
            ZStack {
                // Fade the owner's title and transport at takeoff. Only the
                // video needs the full duration of the geometry transition.
                // AppKit controls the system bars. Fade behind them first,
                // then move both shaded edges away from the video vertically.
                Color.black.opacity(amount)
                    .animation(BiliMotion.curve(transition.expanded
                        ? .easeOut(duration: 0.085)
                        : .easeIn(duration: 0.145)), value: transition.expanded)
                ForEach([false, true], id: \.self) { top in
                    LinearGradient(colors: [.black, .black.opacity(0.88), .clear],
                                   startPoint: top ? .top : .bottom, endPoint: top ? .bottom : .top)
                        .frame(height: max(100, target.height * 0.25))
                        .offset(y: (top ? -1 : 1) * amount * target.height * 0.24)
                        .frame(maxHeight: .infinity, alignment: top ? .top : .bottom)
                        .opacity(amount)
                        .animation(BiliMotion.curve(.easeOut(duration: 0.065)), value: transition.expanded)
                        .allowsHitTesting(false)
                }
                content
                    .frame(width: target.width, height: target.height)
                    .scaleEffect(scale)
                    .offset(y: (1 - amount) * dock * initialScale / 2)
                    .frame(width: rect.width, height: rect.height)
                    .clipShape(RoundedRectangle(cornerRadius: (1 - amount) * 16))
                    .position(x: rect.midX, y: rect.midY)
            }
            .allowsHitTesting(amount == 1)
        }
    }
}

/// All entry paths start without a dock. Hiding owns no geometry and old
/// work cannot toggle the controls of a new player after a Space change.
@MainActor
final class FullscreenControls {
    private weak var activeController: BiliPlayerController?
    private var lastPointer: NSPoint?
    private(set) var lastActivity: TimeInterval = 0
    private var hideDockTask: Task<Void, Never>?
    private var aboveControls = false
    private var exitTask: Task<Void, Never>?

    func begin(_ controller: BiliPlayerController) {
        reset()
        activeController = controller
        hide()
    }
    func settled(at point: NSPoint) {
        lastPointer = point
        activeController?.fullScreenSettled = true
    }
    func hide() {
        exitTask?.cancel()
        aboveControls = false
        hideDockTask?.cancel()
        hideDockTask = nil
        activeController?.fullscreenDockVisible = false
        activeController?.fullScreenSettled = false
    }
    func reset() {
        hide()
        activeController = nil
        lastPointer = nil
        lastActivity = 0
    }

    // Moving a window underneath a stationary pointer can emit hover
    // callbacks. Only real movement in screen coordinates reveals the dock.
    func pointerMoved(to point: NSPoint, bottom: CGFloat? = nil) {
        guard let controller = activeController, controller.fullScreenSettled else { return }
        if let previous = lastPointer, hypot(point.x - previous.x, point.y - previous.y) < 2 { return }
        lastPointer = point
        let distance = point.y - (bottom ?? controller.cinemaSurface?.window?.frame.minY ?? 0)
        // Two thresholds keep a moving glass bar from retriggering itself.
        if distance > 158 {
            guard controller.fullscreenDockVisible, !aboveControls else { return }
            aboveControls = true
            lastActivity = CACurrentMediaTime()
            exitTask?.cancel()
            exitTask = Task { @MainActor [weak self, weak controller] in
                do { try await Task.sleep(for: .milliseconds(65)) } catch { return }
                guard let self, let controller else { return }
                while controller.scrubbing || controller.optionsVisible {
                    do { try await Task.sleep(for: .milliseconds(65)) } catch { return }
                }
                guard self.activeController === controller, self.aboveControls, controller.fullScreenSettled else { return }
                withAnimation(BiliMotion.curve(.easeOut(duration: 0.12))) { controller.fullscreenDockVisible = false }
                self.aboveControls = false
            }
            return
        }
        guard distance <= 118 || controller.fullscreenDockVisible else { return }
        aboveControls = false
        exitTask?.cancel()
        let now = CACurrentMediaTime()
        guard !controller.fullscreenDockVisible || now - lastActivity > 0.24 else { return }
        revealDock(for: controller)
    }

    func revealDock(for controller: BiliPlayerController) {
        guard controller === activeController, controller.fullScreenSettled else { return }
        lastActivity = CACurrentMediaTime()
#if BILI_TEST
        ExperienceCheck.note("dock activity playing=\(controller.wantsPlayback) front=\(NSApp.isActive)")
#endif
        if !controller.fullscreenDockVisible {
            withAnimation(BiliMotion.curve(.easeOut(duration: 0.115))) { controller.fullscreenDockVisible = true }
        }
        hideDockTask?.cancel()
        hideDockTask = Task { @MainActor [weak self, weak controller] in
            do { try await Task.sleep(for: .seconds(3.5)) } catch { return }
            guard let self, let controller, self.activeController === controller,
                  controller.fullScreenSettled, controller.wantsPlayback, !controller.scrubbing, !controller.optionsVisible else { return }
            withAnimation(BiliMotion.curve(.easeOut(duration: 0.18))) { controller.fullscreenDockVisible = false }
        }
    }
}

@MainActor
public final class BiliFullscreenPlayerManager: NSObject, NSWindowDelegate {
    public static let shared = BiliFullscreenPlayerManager()

    private var fullscreenWindow: NSWindow?
    private weak var activeController: BiliPlayerController?
    private var keyMonitor: Any?
    private var acceptMotionAfter: TimeInterval = 0
    private var recovery: Task<Void, Never>?
    private var enteredFromKeyWindow = false
    private var entryTime: TimeInterval = 0
    private var focusRepair: Task<Void, Never>?

    // WindowServer may hand activation to the desktop on completion of
    // the Space move. Repair that one specific race. Never follow someone
    // who deliberately clicked away, changed Spaces or switched apps.
    private func settleKeyboard(in window: NSWindow) {
        focusRepair?.cancel()
        guard enteredFromKeyWindow else { return }
        focusRepair = Task { @MainActor [weak self, weak window] in
            for delay in [40, 100, 160] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, let window, window === self.fullscreenWindow,
                      !self.leaving, window.isOnActiveSpace, window.isVisible,
                      window.styleMask.contains(.fullScreen), window.attachedSheet == nil,
                      !self.exitAfterEntry else { return }
                if !NSApp.isActive {
                    let sinceRequest = ProcessInfo.processInfo.systemUptime - self.entryTime
                    guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder",
                          [.leftMouseDown, .rightMouseDown, .keyDown].allSatisfy({
                              CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) >= sinceRequest
                          }) else { return }
                    NSApp.activate()
                }
                if NSApp.isActive && !window.isKeyWindow && (NSApp.keyWindow == nil || NSApp.keyWindow === self.parent) {
                    window.makeKeyAndOrderFront(nil)
                    window.makeFirstResponder(window.contentView)
                }
            }
        }
    }
    /// A bare Escape sometimes targets a titlebar overlay, the previous
    /// responder, or no window at all during an AppKit Space transition.
    func handleEscape(from source: NSWindow?, repeating: Bool) -> Bool {
        guard let space = fullscreenWindow, space.attachedSheet == nil else { return false }
        let current = source ?? NSApp.keyWindow
        guard current === space || current === parent || current?.parent === space ||
                current == nil || entering || leaving ||
                (space.isOnActiveSpace && (space.isKeyWindow || space.isMainWindow || current is NSPanel))
        else { return false }
        if !repeating { exitFullscreen() }
        return true
    }

    // Returning to the playback Space may leave AppKit with no key window.
    // Never activate the process or displace a different editor or sheet.
    @objc private func recoverPlaybackFocus(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let space = self.fullscreenWindow, NSApp.isActive,
                  !self.entering, !self.leaving, space.isOnActiveSpace, space.isVisible,
                  space.attachedSheet == nil, NSApp.keyWindow == nil,
                  space.styleMask.contains(.fullScreen) else { return }
            space.makeKey()
            space.makeFirstResponder(space.contentView)
        }
    }

    private func watchTransition(_ space: NSWindow) {
        recovery?.cancel()
        recovery = Task { @MainActor [weak self, weak space] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            guard let self, let space, self.fullscreenWindow === space else { return }
            if self.entering {
                guard space.styleMask.contains(.fullScreen) else { self.cleanupWindow(); return }
                self.windowDidEnterFullScreen(Notification(name: NSWindow.didEnterFullScreenNotification, object: space))
            } else if self.leaving {
                if space.styleMask.contains(.fullScreen) { self.windowDidFailToExitFullScreen(space) }
                else { self.cleanupWindow() }
            }
        }
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === fullscreenWindow else { return true }
        exitFullscreen()
        return false
    }
    let controls = FullscreenControls()
    private weak var parent: NSWindow?
    private var transition = SpaceTransition()
    private let logger = Logger(subsystem: "com.biliswift.app", category: "PlayerSpace")
    private var entering = false
    private var leaving = false
    private var exitAfterEntry = false
    private var savedPresentation: NSApplication.PresentationOptions?

    // Start the system's own menu bar and Dock transition on the click,
    // before laying out the destination window or requesting a Space.
    private func beginPresentation() {
        let previous = NSApp.presentationOptions
        guard savedPresentation == nil, !previous.contains(.fullScreen) else { return }
        var options = previous
        if !options.contains(.hideDock) { options.insert(.autoHideDock) }
        if !options.contains(.hideMenuBar) { options.insert(.autoHideMenuBar) }
        guard options != previous else { return }
        savedPresentation = previous
        NSApp.presentationOptions = options
    }

    private func restorePresentation() {
        guard let original = savedPresentation else { return }
        savedPresentation = nil
        NSApp.presentationOptions = original
    }

    public func enterFullscreen(
        controller: BiliPlayerController,
        coverURL: URL?,
        isLive: Bool,
        appStore: AppStore,
        onSelectQuality: ((Int, Bool) -> Void)?
    ) {
        guard fullscreenWindow == nil else { return }
        guard let source = controller.inlineSurface, let owner = source.window else { return }
        let initialFrame = owner.convertToScreen(source.convert(source.bounds, to: nil))
        guard initialFrame.width > 1, initialFrame.height > 1 else { return }
        enteredFromKeyWindow = NSApp.isActive && owner.isKeyWindow
        entryTime = ProcessInfo.processInfo.systemUptime
        parent = owner
        guard let screen = owner.screen ?? NSScreen.main else { return }
        beginPresentation()
        transition = SpaceTransition()
        controller.holdFrame()
        entering = true
        controls.begin(controller)
        let targetFrame = PlaybackSpaceWindow.playbackFrame(on: screen)
        let window = PlaybackSpaceWindow(
            contentRect: targetFrame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.leave = { [weak self] in self?.exitFullscreen() }
        window.title = "全屏播放"
        window.titleVisibility = .hidden
        window.tabbingMode = .disallowed
        window.isRestorable = false
        window.toolbarStyle = .unifiedCompact
        window.titlebarSeparatorStyle = .none
        window.appearance = NSAppearance(named: .darkAqua)
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isOpaque = false
        window.animationBehavior = .none
        window.setFrame(targetFrame, display: false)
        transition.start = CGRect(x: initialFrame.minX - window.frame.minX, y: window.frame.maxY - initialFrame.maxY,
                                  width: initialFrame.width, height: initialFrame.height)
        window.collectionBehavior = [.fullScreenPrimary, .managed]
        window.delegate = self

        let rootView = BiliPlayerStageView(
            controller: controller,
            isLive: isLive,
            coverURL: coverURL,
            isFullscreenPresentation: true,
            onSelectQuality: onSelectQuality,
            onToggleFullscreen: { [weak self] in
                self?.exitFullscreen()
            }
        )
        .modifier(PlayerSpace(transition: transition, controller: controller))
        .onExitCommand { [weak self] in self?.exitFullscreen() }
        .environment(appStore)
        .environment(\.colorScheme, .dark)
        .tint(BiliTheme.pink)
        .ignoresSafeArea()

        let host = NSHostingView(rootView: rootView)
        host.sizingOptions = []
        host.safeAreaRegions = []
        // The window owns its size. Prevent NSHostingView from driving
        // NSWindow.updateConstraints as the dock and the mask animate.
        let canvas = NSView(frame: CGRect(origin: .zero, size: targetFrame.size))
        window.contentView = canvas
        host.frame = canvas.bounds
        host.autoresizingMask = [.width, .height]
        canvas.addSubview(host)
        // Fade only the staging chrome. AppKit must be free to reveal
        // its real standard buttons at the top edge of the new Space.
        setChrome(window, visible: false)
        self.fullscreenWindow = window
        self.activeController = controller
        controller.isFullscreen = true

        host.layoutSubtreeIfNeeded()
        // Keep the owner key until the movie covers it. AppKit can then
        // update glass and focus rings behind an opaque frame.
        watchTransition(window)
        window.orderFront(nil)
        window.displayIfNeeded()
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.fullscreenWindow === window else { return }
            self.transition.move(to: true) { [weak self, weak window] in
                guard let self, let window, self.fullscreenWindow === window else { return }
                guard !self.exitAfterEntry else { self.cleanupWindow(); return }
                guard !window.isMiniaturized else { self.cleanupWindow(); return }
                window.makeKeyAndOrderFront(nil)
                window.makeMain()
                window.makeFirstResponder(window.contentView)
                // Let the incoming window own a committed main/key transaction
                // before AppKit transfers it to a separate Space.
                DispatchQueue.main.async { [weak self, weak window] in
                    guard let self, let window, window === self.fullscreenWindow else { return }
                    guard !self.exitAfterEntry else { self.cleanupWindow(); return }
                    window.toggleFullScreen(nil)
                }
            }
        }

        NotificationCenter.default.addObserver(self, selector: #selector(recoverPlaybackFocus(_:)),
            name: NSApplication.didBecomeActiveNotification, object: NSApp)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(recoverPlaybackFocus(_:)),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        // Keep transport shortcuts available after the controls auto-hide.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .mouseMoved]) { [weak self] event in
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, let active = self.activeController, let window = self.fullscreenWindow,
                      window.attachedSheet == nil else { return false }
                // NSApp may address the owner or nil while switching Spaces.
                if event.type == .keyDown, event.keyCode == 53,
                   event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                    return self.handleEscape(from: event.window, repeating: event.isARepeat)
                }
                let destination = event.window ?? NSApp.keyWindow
                guard destination === window || (destination === self.parent && window.isOnActiveSpace)
                        || (destination == nil && self.entering) else { return false }
                if event.type == .mouseMoved {
                    // Resizing/reparenting can deliver a zero-delta move at
                    // the current screen point. It must not restart idle time.
                    if NSApp.isActive, window.isOnActiveSpace, window.isKeyWindow,
                       !self.entering, !self.leaving, event.timestamp >= self.acceptMotionAfter,
                       event.deltaX != 0 || event.deltaY != 0 {
                        self.controls.pointerMoved(to: NSEvent.mouseLocation)
                    }
                    return false
                }
                if event.keyCode != 53, let editor = destination?.firstResponder as? NSTextView, editor.isEditable { return false }
                guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
                switch event.keyCode {
                case 3:
                    if !event.isARepeat { self.exitFullscreen() }
                case 49:
                    if !event.isARepeat { active.togglePlayPause() }
                case 123: if !isLive { active.skip(by: -5) }
                case 124: if !isLive { active.skip(by: 5) }
                default: return false
                }
                return true
            }
            return handled ? nil : event
        }
    }

    func revealDock(for controller: BiliPlayerController) {
        guard !entering, !leaving else { return }
        controls.revealDock(for: controller)
    }

    public func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions) -> NSApplication.PresentationOptions {
        proposedOptions.subtracting([.hideMenuBar, .hideDock])
            .union([.fullScreen, .autoHideToolbar, .autoHideMenuBar, .autoHideDock])
    }

    public func exitFullscreen() {
        guard let window = fullscreenWindow, !leaving else { return }
        if entering { exitAfterEntry = true; return }
        leaving = true
        watchTransition(window)
        if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        else { cleanupWindow() }
    }

    // Keep the cinema fully opaque through the system Space animation.
    // A transparent stage during this interval exposes a moving desktop or
    // the inactive titlebar for a frame before the desktop is restored.
    public func customWindowsToEnterFullScreen(for window: NSWindow) -> [NSWindow]? { [window] }
    public func customWindowsToExitFullScreen(for window: NSWindow) -> [NSWindow]? { [window] }
    public func window(_ window: NSWindow, startCustomAnimationToEnterFullScreenWithDuration duration: TimeInterval) {
        window.styleMask.insert(.fullScreen)
        if let screen = window.screen { window.setFrame(PlaybackSpaceWindow.playbackFrame(on: screen), display: true) }
    }
    public func window(_ window: NSWindow, startCustomAnimationToExitFullScreenWithDuration duration: TimeInterval) {
        logger.notice("Begin desktop transition, duration \(duration, privacy: .public)")
        window.styleMask.remove(.fullScreen)
        if let screen = window.screen { window.setFrame(PlaybackSpaceWindow.playbackFrame(on: screen), display: true) }
    }

    private func setChrome(_ window: NSWindow, visible: Bool) {
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(type)?.alphaValue = visible ? 1 : 0
        }
    }
    public func windowDidEnterFullScreen(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === fullscreenWindow else { return }
        recovery?.cancel()
        setChrome(window, visible: true)
        logger.notice("Entered full screen")
        // Ignore already queued pointer events at the end of the Space zoom.
        // Mouse clicks, exit keys and explicit playback commands are immediate.
        acceptMotionAfter = ProcessInfo.processInfo.systemUptime + 0.15
        entering = false
        if let window = fullscreenWindow, NSApp.isActive {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(window.contentView)
        }
        if exitAfterEntry { exitFullscreen() }
        else {
            controls.settled(at: NSEvent.mouseLocation)
            settleKeyboard(in: window)
        }
    }

    public func windowWillExitFullScreen(_ notification: Notification) {
        if let window = fullscreenWindow {
            setChrome(window, visible: false)
            watchTransition(window)
        }
        logger.notice("Leaving full screen")
        leaving = true
        withAnimation(BiliMotion.curve(.easeOut(duration: 0.10))) { controls.hide() }
    }
    public func windowDidFailToEnterFullScreen(_ window: NSWindow) { cleanupWindow() }
    public func windowDidFailToExitFullScreen(_ window: NSWindow) {
        guard window === fullscreenWindow else { return }
        recovery?.cancel()
        setChrome(window, visible: true)
        window.makeKeyAndOrderFront(nil)
        leaving = false
        transition.expanded = true
        controls.settled(at: NSEvent.mouseLocation)
    }
    public func windowDidExitFullScreen(_ notification: Notification) {
        logger.notice("Space restored")
        // Restore desktop chrome with the return motion, while the cinema
        // still occludes the old window. All failure paths also restore it.
        restorePresentation()
        guard let window = fullscreenWindow, let parent, parent.isVisible, let controller = activeController
        else { cleanupWindow(); return }
        controller.holdFrame()
        if window.isKeyWindow { parent.makeKey() }
        parent.contentView?.layoutSubtreeIfNeeded()
        parent.displayIfNeeded()
        if let source = controller.inlineSurface, source.window === parent {
            let rect = parent.convertToScreen(source.convert(source.bounds, to: nil))
            transition.start = CGRect(x: rect.minX - window.frame.minX, y: window.frame.maxY - rect.maxY,
                                      width: rect.width, height: rect.height)
        }
        transition.move(to: false, duration: 0.17) { [weak self, weak window] in
            guard let self, self.fullscreenWindow === window else { return }
            self.cleanupWindow()
        }
    }
    public func windowWillClose(_ notification: Notification) { cleanupWindow() }

    private func cleanupWindow() {
        recovery?.cancel()
        recovery = nil
        focusRepair?.cancel()
        enteredFromKeyWindow = false
        NotificationCenter.default.removeObserver(self, name: NSApplication.didBecomeActiveNotification, object: NSApp)
        NSWorkspace.shared.notificationCenter.removeObserver(self, name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        restorePresentation()
        if let monitor = keyMonitor { NSEvent.removeMonitor(monitor) }
        keyMonitor = nil
        controls.reset()
        entering = false
        leaving = false
        exitAfterEntry = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        activeController?.isFullscreen = false
        parent?.contentView?.layoutSubtreeIfNeeded()
        parent?.displayIfNeeded()
        if let window = fullscreenWindow {
            fullscreenWindow = nil
            window.delegate = nil
            window.orderOut(nil)
            window.contentView = nil
        }
        activeController?.releaseFrame()
        activeController = nil
        if let parent, parent.isVisible, !parent.isKeyWindow, NSApp.isActive { parent.makeKey() }
        parent = nil
        CATransaction.commit()
    }
}
