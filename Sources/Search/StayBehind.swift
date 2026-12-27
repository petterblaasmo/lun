import AppKit

// A small window that leaves the app you are in where it is. A link clicked
// in Mail made Lun the app in front for the sake of one page: its menu bar,
// its browser windows over Mail's, and, with Mail in full screen, another
// desktop. So a small window opened over another app is a panel that takes
// the keys and nothing else, as the address field from any app is
// (LauncherPanel): Mail stays the app in front, and closing the panel hands
// nothing back, since nothing was taken.
//
// macOS doesn't wait to be asked. It brings an app in front about 40 ms
// before it hands it a link (Links.watchShowing), so most links find Lun in
// front already, with its windows. That is undone here: the browser's windows
// go back under the app you were in, that app is given the front again, and
// the panel comes in once it has it. In any other order it came in, was
// covered by that app coming back, and came in again.
//
// The panel, the app looked for in front and the windows put back under it
// are Search's (StayBehind.swift and Little.swift there), which makes a panel
// only over an app in full screen and comes forward over any other.
@MainActor
enum StayBehind {
    /// The app a small window opens over.
    struct Over: Equatable {
        /// Nil while no app is known to be in front: there is then nothing
        /// to give the front to, and nothing was taken.
        let app: pid_t?
    }

    /// The screen as a link finds it.
    struct Look {
        /// Lun has finished launching. A launch is in front by itself.
        var launched: Bool
        var active: Bool
        /// Lun is behind, or came in front a moment ago for the link
        /// (Links.broughtForward).
        var brought: Bool
        /// The app in front, or that was before Lun.
        var before: pid_t?
    }

    /// What is read of the screen and done to it: AppKit's, or a unit
    /// test's stand-in, with nothing brought forward.
    struct Stage {
        var look: () -> Look
        /// Over the app in front, with the keys, that app left in front.
        var raise: (NSWindow) -> Void
        /// Lun the app in front with this window, as before there were panels.
        var forward: (NSWindow) -> Void
        /// Lun the app in front for something such a window can't have
        /// (LittleWindow.takeFront), with the window it is about, if any.
        var take: (NSWindow?) -> Void
        /// The front given to that app. False when it can't be.
        var giveBack: (pid_t) -> Bool
        /// The browser's windows under that app's window.
        var under: (pid_t) -> Void
        /// Whether a key or a button went down since then.
        var pressed: (TimeInterval) -> Bool
        var hasKeys: (NSWindow) -> Bool
        /// Whether the window is where it should be: here, with the keys.
        var settled: (NSWindow) -> Bool
        var now: () -> TimeInterval
        var later: (TimeInterval, @escaping () -> Void) -> Void
    }
    static var stage = Stage.appKit

    // MARK: - over which app

    /// The app a small window opened now would be over, or nil while you are
    /// in Lun, when it is a window as any other of Lun's.
    static var over: Over? { over(stage.look()) }

    nonisolated static func over(_ look: Look) -> Over? {
        guard look.launched, look.brought else { return nil }
        // In front for the link, and no app known to give the front back to:
        // Lun keeps it, as it always did.
        return look.active && look.before == nil ? nil : Over(app: look.before)
    }

    // MARK: - coming in

    /// A small window on its way in, for as long as macOS may still be
    /// moving apps and desktops about for the link.
    private struct Arrival {
        weak var window: NSWindow?
        let app: pid_t?
        let since: TimeInterval
        /// On screen, or still waiting for the app to have the front again.
        var up = false
        /// The front was given back once for this link, and is not again.
        var gaveBack = false
    }
    private static var arrivals: [Arrival] = []

    /// How long that is: going back to an app in full screen takes the Mac
    /// most of a second.
    static let settling: TimeInterval = 1.5

    /// In over that app, with the keys.
    static func bring(_ window: NSWindow, over: Over) {
        prune()
        arrivals.removeAll { $0.window === window }
        var arrival = Arrival(window: window, app: over.app, since: stage.now())
        guard stage.look().active, let app = over.app else {
            arrival.up = true
            arrivals.append(arrival)
            return stage.raise(window)
        }
        arrivals.append(arrival)
        giveBack(to: app)
    }

    /// Made, and waiting to come in: the next one steps down from it as from
    /// one on screen.
    static func waits(_ window: NSWindow) -> Bool {
        arrivals.contains { $0.window === window && !$0.up }
    }

    /// Lun asks for the front itself from here on (Links.comeForward): what
    /// comes in front now is meant to.
    static func forget() { arrivals.removeAll(where: \.up) }

    private static func giveBack(to app: pid_t) {
        for index in arrivals.indices where arrivals[index].app == app { arrivals[index].gaveBack = true }
        stage.under(app)
        guard stage.giveBack(app) else { return raise(over: app) }
        // It says when it is in front (`cameForward`). Should it never, the
        // window isn't kept waiting; and one that came in before that app had
        // put its own windows in order comes in again.
        stage.later(0.25) { raise(over: app) }
    }

    /// Lun came in front. In the moment after a link, with nothing pressed
    /// since, it is macOS or the app that sent the link that did it, and the
    /// front goes back; after a click or ⌘Tab it is yours.
    static func tookFront() {
        prune()
        guard let late = arrivals.last(where: { !$0.gaveBack }), let app = late.app,
              stage.now() - late.since < 1, !stage.pressed(late.since) else { return }
        giveBack(to: app)
    }

    /// Another app came in front.
    static func cameForward(_ app: pid_t) { raise(over: app) }

    /// Another desktop came into view: that app's again, if it is in full
    /// screen and macOS had left it for Lun's. A window that came in while
    /// the Mac was still on its way came in on the desktop it was leaving.
    static func desktopChanged() {
        for app in Set(arrivals.compactMap(\.app)) { raise(over: app) }
    }

    private static func raise(over app: pid_t) {
        prune()
        var coming: [NSWindow] = []
        for index in arrivals.indices where arrivals[index].app == app {
            guard let window = arrivals[index].window else { continue }
            if arrivals[index].up {
                // In already. Something pressed since says where you want the
                // keys, and that they are not here is then as it should be.
                guard arrivals[index].gaveBack, !stage.settled(window), !stage.pressed(arrivals[index].since) else { continue }
            }
            arrivals[index].up = true
            coming.append(window)
        }
        for window in coming {
            // The front wasn't taken back: closed, the window hands it over.
            if stage.look().active { LittleWindow.owning(window)?.hasFront(from: app) }
            stage.raise(window)
        }
    }

    /// Those closed before they came in (a link handed on to another app),
    /// and those that have been here a while, are nobody's to move.
    private static func prune() {
        let now = stage.now()
        arrivals.removeAll { arrival in
            guard let window = arrival.window, LittleWindow.owning(window) != nil else { return true }
            return arrival.up && now - arrival.since > settling
        }
    }

    // MARK: - watching

    private static var watching: [NSObjectProtocol] = []
    /// The app in front, or that was before Lun, while it is one with
    /// windows: given the front, any other has nothing to show for it.
    private static var before: pid_t?

    static func start() {
        guard watching.isEmpty else { return }
        let own = ProcessInfo.processInfo.processIdentifier
        let workspace = NSWorkspace.shared
        func note(_ app: NSRunningApplication?) {
            guard let app, app.processIdentifier != own else { return }
            before = app.activationPolicy == .regular ? app.processIdentifier : nil
        }
        note(workspace.frontmostApplication)
        watching = [
            workspace.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated {
                    note(app)
                    if let app, app.processIdentifier != own { cameForward(app.processIdentifier) }
                }
            },
            workspace.notificationCenter.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
            ) { _ in MainActor.assumeIsolated { desktopChanged() } },
            NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { _ in MainActor.assumeIsolated { tookFront() } },
        ]
    }

    // MARK: - the browser's windows

    /// The front window of `app` in a window list as
    /// CGWindowListCopyWindowInfo gives it, front first: a plain window
    /// (layer 0), not its menu bar items or panels above.
    nonisolated static func frontWindow(of app: pid_t, in list: [[String: Any]]) -> Int? {
        list.first { info in
            (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == app
                && (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0
        }.flatMap { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue }
    }

    /// Each browser window here put just under that app's front window, in
    /// the order they had. The list holds no names and needs no permission.
    fileprivate static func putUnder(_ app: pid_t) {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]],
              let cover = frontWindow(of: app, in: list) else { return }
        let windows = NSApp.orderedWindows.filter {
            $0.isVisible && !$0.isMiniaturized && $0.isOnActiveSpace && !$0.styleMask.contains(.fullScreen)
                && Browsers.isBrowserWindow($0)
        }
        // The one furthest back first: each lands above the one before it.
        for window in windows.reversed() { window.order(.below, relativeTo: cover) }
    }

    fileprivate static func look() -> Look {
        Look(launched: Links.launched, active: NSApp.isActive, brought: Links.broughtForward, before: before)
    }

    /// What a test run would have done to the screen, which it never
    /// touches, in order. For the bench.
    private(set) static var did: [String] = []

    /// Whether the screen may be touched; written down when it may not.
    fileprivate static func acts(_ what: String) -> Bool {
        guard Store.testing else { return true }
        did.append(what)
        return false
    }
}

extension StayBehind.Stage {
    /// The screen itself.
    @MainActor static let appKit = StayBehind.Stage(
        look: { StayBehind.look() },
        raise: { window in
            guard StayBehind.acts("raise") else { return }
            // A link sent without bringing Lun forward finds it still hidden
            // (⌘H), and a hidden app shows none of its windows.
            if NSApp.isHidden { NSApp.unhideWithoutActivation() }
            // Regardless: ordered in the plain way, an app that isn't in
            // front gets its window behind the one that is.
            window.orderFrontRegardless()
            // The panel asking which space the next link goes to, up since
            // this one was sent on its way, keeps the keys (LinkChooserPanel).
            if let asking = NSApp.keyWindow as? LauncherPanel, asking.isVisible { return }
            window.makeKey()
            window.makeMain()
        },
        forward: { window in
            guard StayBehind.acts("forward") else { return }
            window.makeKeyAndOrderFront(nil)
            Links.comeForward(alone: window)
        },
        take: { window in
            guard StayBehind.acts("take") else { return }
            Links.comeForward(alone: window)
        },
        giveBack: { pid in
            guard StayBehind.acts("give back") else { return false }
            guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return false }
            NSApp.yieldActivation(to: app)
            return app.activate()
        },
        under: { pid in
            guard StayBehind.acts("under") else { return }
            StayBehind.putUnder(pid)
        },
        pressed: { since in
            let ago = ProcessInfo.processInfo.systemUptime - since
            return [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown].contains {
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < ago
            }
        },
        hasKeys: { $0.isKeyWindow },
        settled: { $0.isKeyWindow && $0.isOnActiveSpace },
        now: { ProcessInfo.processInfo.systemUptime },
        later: { delay, then in DispatchQueue.main.asyncAfter(deadline: .now() + delay) { then() } }
    )
}
