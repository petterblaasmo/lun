import AppKit
import os

// Links from elsewhere. A click in Mail, in Slack, in a PDF — macOS hands the
// address to whichever app owns http, and this is how that app takes it.
//
// The bundle says it owns http and https (build.sh writes that into the
// plist); this is the other half. Addresses can arrive before the window has
// been built, so they wait here until the browser says it is ready for them.

final class Links: NSObject, NSApplicationDelegate {
    /// Each step a link from another app takes, to Console and `log
    /// stream`: a link that brought the window forward and opened nothing
    /// could not be told apart from one that opened in a window out of
    /// sight. Addresses are kept private, as a hash of the host.
    static let log = Logger(subsystem: "com.lunbrowser.lun", category: "Links")

    /// A keeper's socket left from an earlier Lun (AppleKeeper.swift).
    private static var leftoverKeeper: Bool {
        guard #available(macOS 15.4, *) else { return false }
        return FileManager.default.fileExists(atPath: AppleKeeper.socket.path)
    }

    /// Whether links from other apps are taken, and the app and its windows
    /// brought forward for them: always in the browser people use. A test
    /// world takes none unless SEARCH_TAKES_LINKS asks, for trying the real
    /// paths by hand in a scratch build — handed its links by its process,
    /// never through Launch Services, which would find the real Lun.
    static var live: Bool { !Store.testing || getenv("SEARCH_TAKES_LINKS") != nil }

    /// What a link reads of the screen and does to it: AppKit's, or a unit
    /// test's stand-in, with windows in whatever state it needs and nothing
    /// brought forward (LinksStageTests).
    struct Stage {
        var look: (Browser) -> LinkWindow
        var app: () -> (active: Bool, hidden: Bool)
        /// Its window out of the Dock, key and in front.
        var present: (Browser) -> Void
        /// The app in front of the one the link came from, the window with it.
        var forward: (Browser) -> Void
        /// A window on another desktop brought to the one you are on.
        var bringHere: (Browser) -> Void
        /// A step of one more try at showing a link's page (see check), but
        /// for selecting its tab, which Links does itself.
        var heal: (LinkTarget.Step, Browser) -> Void
        var later: (TimeInterval, @escaping () -> Void) -> Void
        /// How a link's check ended, for a test.
        var report: (Tab.ID, LinkTarget.Outcome) -> Void
    }
    @MainActor static var stage = Stage.appKit

    /// Where an address goes once there is somewhere for it to go, with
    /// the bundle id of the app that handed it over, for a From app rule
    /// (SpaceRoutes.swift).
    private static var deliver: ((URL, String?) -> Void)?
    /// Addresses that arrived first, each with its app.
    private static var waiting: [(url: URL, app: String?)] = []
    /// The window in front's, or the first one's, once there is one.
    @MainActor static var window: NSWindow? { Browsers.front?.window ?? Browsers.primary?.window }
    /// Whether the window has been asked for on a link's behalf (summon).
    private static var summoned = false
    /// Whether the app has finished launching: a link that comes before
    /// then is what launched it (see keepWindowsAway).
    private(set) static var launched = false
    /// When the app was last shown after ⌘H, and last brought in front
    /// (see watchShowing).
    private static var shownAt: Date?
    private static var activatedAt: Date?
    /// The window a link went to, to be ordered front again once the app
    /// is (see comeForward), and since when.
    private static weak var pending: NSWindow?
    private static var pendingSince: Date?
    private static var watching: [Any] = []
    /// A first quit waits for an import worker to remove its temporary files.
    /// AppKit calls us again when that cleanup has finished.
    private var terminationPending = false

    @MainActor private static var askingToQuit = false

    /// Whether a download is coming in, the one time Quit asks first.
    @MainActor static var downloading: () -> Bool = { Shared.fetches.downloading }

    /// What can't be saved, and so goes with a quit: Quit says so too.
    @MainActor static var unsaved: () -> Disk.Trouble? = { Disk.unsaved() }

    /// The user's Quit command (⌘Q or Quit Lun) always asks, so a stray ⌘Q
    /// beside ⌘W doesn't close the browser: Lun decides, where a switch
    /// asked every time or never (RetiredSettings). Updater and system
    /// termination still go straight through the existing cleanup below.
    @MainActor static func shouldQuit() -> Bool {
        guard !askingToQuit else { return false }
        askingToQuit = true
        defer { askingToQuit = false }
        let losses = [unsaved()?.loss, downloading() ? "A download is still coming in. Quitting stops it." : nil].compactMap { $0 }
        guard !losses.isEmpty else {
            return Question("Quit Lun?", detail: "Your windows and tabs open again next time.",
                            confirm: "Quit").run()
        }
        // Return and Escape both keep Lun open: only a click on Quit stops
        // the download, or lets go of what isn't saved.
        return Question("Quit Lun?", detail: losses.joined(separator: " "),
                        confirm: "Quit", destructive: true, returnCancels: true).run()
    }

    /// Quitting closes every window on the way out; that isn't a window
    /// closed for good, whose tabs would go (see Browsers.closing).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let waiting = MainActor.assumeIsolated { Browser.cancelAllFileImports() }
        guard waiting else {
            terminationPending = false
            // Session cookies a page's fetch set since the last look, which
            // WebKit announced to nobody: read once more, three seconds at most,
            // and the quit asked for again (a few ms measured). Not
            // .terminateLater, whose wait runs no MainActor work nor
            // WebKit's reply, so the read never ended. A logout, restart or
            // shutdown isn't held up: cancelled, it would be cancelled too;
            // the stores are read every few seconds while in use anyway.
            if !Links.systemQuit {
                let saving = MainActor.assumeIsolated {
                    SessionCookies.saveBeforeQuit { sender.terminate(nil) }
                }
                if saving { return .terminateCancel }
            }
            // Only once the quit goes ahead: while it waits on an import,
            // a window closed is closed for good.
            MainActor.assumeIsolated { Browsers.quitting = true }
            return .terminateNow
        }
        if !terminationPending {
            terminationPending = true
            Task { @MainActor in
                // Five seconds at most: an import stuck on a slow disk
                // doesn't keep Search from quitting.
                let until = Date().addingTimeInterval(5)
                while Browser.hasActiveFileImports, Date() < until {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                self.terminationPending = false
                sender.terminate(nil)
            }
        }
        // Returning from AppKit's first terminate call lets MainActor finish
        // the worker continuation and remove it from Browser's registry.
        return .terminateCancel
    }

    /// A quit sent by macOS for a logout, restart or shutdown: its Apple
    /// Event says why ('why?'), one from a menu, ⌘Q or a script doesn't.
    static var systemQuit: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == AEEventClass(kCoreEventClass), event.eventID == AEEventID(kAEQuitApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(0x7768_793F)) != nil  // 'why?'
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Every window, and windows.json (see Windows.swift).
        Browsers.flush()
        // And the bookmarks or downloads list saved a moment ago, still on
        // their way to the disk.
        Disk.drain()
        // A quit is no launch that died, however soon it came (LaunchMark.swift).
        Launch.arrived(now: true)
        // And a change iCloud hasn't been offered yet (see ICloudSync.flush).
        ICloudSync.shared.flush()
        // No picture of a page is left behind: a sleeping tab's was for
        // waking it, and next time it wakes without.
        KeptPicture.clear(now: true)
        // No app an extension started stays running once Lun has gone,
        // as with Chrome (idea 1549).
        if #available(macOS 15.4, *) { ExtensionNative.stopAll() }
    }

    /// The nearest thing to a crash reporter a browser with no server can
    /// have: nothing is sent anywhere, but a beta with no record of what
    /// went wrong is a beta nobody can fix. One line, appended, so it
    /// survives the crash that is about to end the process. The next launch
    /// offers it with macOS's own report (CrashReport.swift).
    static func watchForTrouble() {
        NSSetUncaughtExceptionHandler { exception in
            let line = "\(Date()) — \(exception.name.rawValue): \(exception.reason ?? "?")\n"
                + exception.callStackSymbols.joined(separator: "\n") + "\n\n"
            let file = Store.file("crash.log")
            if let handle = FileHandle(forWritingAtPath: file.path) {
                handle.seekToEndOfFile()
                handle.write(line.data(using: .utf8) ?? Data())
                handle.closeFile()
            } else {
                try? FileManager.default.createDirectory(at: Store.folder, withIntermediateDirectories: true)
                try? line.write(to: file, atomically: true, encoding: .utf8)
            }
        }
    }

    /// Addresses come in as Apple Events, one each. Taking them straight
    /// from the event manager keeps them out of SwiftUI's hands: left to it,
    /// every address handed at launch had the window presented afresh, and
    /// five of them meant five rebuilds of the content before the window
    /// had shown once.
    func applicationWillFinishLaunching(_ notification: Notification) {
        // --profile given wrongly: said, and nothing opened, rather than a
        // window of some other profile (LaunchProfile.swift).
        if let problem = MainActor.assumeIsolated({ LaunchProfile.error }) {
            fputs("Lun: \(problem)\n", stderr)
            // A hidden test run has nobody to click OK: stderr is its answer.
            if !Store.testing {
                let alert = NSAlert()
                alert.messageText = "Lun couldn't open the profile asked for"
                alert.informativeText = problem
                alert.alertStyle = .warning
                alert.runModal()
            }
            exit(EXIT_FAILURE)
        }
        // The proxy, before anything can fetch. It is read when BrowserProxy
        // is first asked for, and until then Search's own requests would go
        // out directly: making a store happens to ask for it early on
        // macOS 15.4, but on 14 the first update check can beat it.
        MainActor.assumeIsolated { PerfLog.install(); _ = BrowserProxy.shared }
        Links.watchForTrouble()
        // Sleeping tabs' pictures a run that didn't end well left behind.
        KeptPicture.clearLeft()
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handle(getURL:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL)
        )
        Links.watchShowing()
        // Which app you were in, for a small window opened over it.
        MainActor.assumeIsolated { StayBehind.start() }
        // A test run takes no links from outside (see handle), so it is
        // handed one this way to launch with, taken where the Apple Event
        // would be (Tests/little_window.py).
        if Store.testing, let text = ProcessInfo.processInfo.environment["SEARCH_LINK"], let url = Address.link(text) {
            Links.take(url)
        }
    }

    /// A launch macOS doesn't call a plain one — started hidden, as `open -j`
    /// or anything asking for a hidden launch does — SwiftUI treats like the
    /// launch a link makes below: it leaves its window to whatever the launch
    /// came for, and nothing comes. The app ran with no window at all. The
    /// window is asked for here instead; started hidden, it stays hidden
    /// with the app until the app is shown.
    func applicationDidFinishLaunching(_ notification: Notification) {
        // SwiftUI opens its window at launch, a link's launch included, and
        // asks nobody first (applicationShouldOpenUntitledFile isn't
        // consulted). A launch made for a small window came to read it alone,
        // and one made for the panel that asks which space, to choose one
        // (see little), so the browser's windows are put away as they come:
        // here, before the first is drawn, once more a turn later, and as
        // each is dressed. Open, with their tabs, and written down as they
        // were, until one is wanted (see Browsers.keepAway).
        MainActor.assumeIsolated { PerfLog.mark("didFinishLaunching"); Browsers.putAway() }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                Browsers.putAway()
                Links.launched = true
                LinkChooserPanel.shared.launched()
                // This launch got here, and what the last ones came to (LaunchMark.swift).
                Launch.finished()
                // Web addresses after --profile: in that profile's window,
                // the one this launch opened (LaunchProfile.swift).
                if let profile = LaunchProfile.profileID {
                    let links = ProfileLaunchArguments.links(CommandLine.arguments)
                    if !links.isEmpty { Links.onceShown { for url in links { Links.quietly(url, profile: profile) } } }
                }
            }
        }
        // What an import left in the temporary folder when Search stopped
        // in the middle of it — a Safari export's passwords in the clear
        // among it — goes (Security).
        DispatchQueue.global(qos: .utility).async {
            ImportFile.sweepScratch()
            Disk.clearLeftovers(in: Store.folder)
        }
        Trim.start()
        MainActor.assumeIsolated {
            Store.networkOnFirstInput()
            Shared.prefs.followFile()
            // The app icon chosen in Settings, in the Dock (AppIcons.swift).
            AppIconKeeper.shared.start(Shared.prefs)
            // The address field from any app, once asked for (Launcher.swift).
            Launcher.shared.start()
            // Live folders fetched, and kept fresh (LiveFolders.swift).
            LiveFolders.start()
            // The pages you asked to be told about (PageWatch.swift).
            PageWatches.start()
            // Its actions in Shortcuts and Spotlight (LunIntents.swift).
            LunIntents.start()
            // Back to a page's full screen after ⌘Tab (FullScreenReturn.swift).
            FullScreenReturn.start()
            // The Mac's screenshots in Downloads, once asked for (Screenshots.swift).
            if Shared.prefs.screenshotsInDownloads { Screenshots.shared.watch(true) }
            // A week to try Lun as the default browser, and what is asked
            // after it (DefaultForAWeek.swift).
            DefaultForAWeek.shared.start()
            // The pairing with Apple Passwords the last Lun kept, picked up
            // with no code while its helper still runs (AppleKeeper.swift),
            // or let go if Apple Passwords has been turned off since.
            if Shared.prefs.applePasswords || Self.leftoverKeeper {
                Task { await ApplePasswords.shared.resume(); MadePasswords.shared.pickUpIfEntitled() }
            } else {
                MadePasswords.shared.pickUpIfEntitled()
            }
        }
        let plain = notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool ?? true
        if !plain {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { Links.recoverLaunchWindow(plain: false, allowFollowUp: false) }
            }
        }
        // Quit in native full screen, macOS's state restoration can finish
        // the launch with no browser window in sight until the Dock icon is
        // clicked (#2003). Looked at once AppKit's restoration has settled:
        // a window made or brought forward if none came.
        if !Store.testing {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                MainActor.assumeIsolated { Links.recoverLaunchWindow(plain: plain, allowFollowUp: true) }
            }
        }
    }

    @objc private func handle(getURL event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        // A test run takes nothing from outside it: an address from another
        // app would bring a window forward. The bench hands links in itself.
        guard Links.live else { return }
        // One a second Lun sent on for a profile (Handover.toProfile):
        // there, with nothing brought forward.
        if let profile = event.paramDescriptor(forKeyword: Handover.profileKeyword)?.stringValue {
            guard let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
                  let url = Address.link(text) else { return }
            MainActor.assumeIsolated { Links.quietly(url, profile: UUID(uuidString: profile)) }
            return
        }
        guard let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = Address.link(text), Links.takes(url)
        else { return }
        // A page is coming: WebKit's network process starts before its tab
        // is made (Store.network).
        MainActor.assumeIsolated { Store.network() }
        let sender = Self.sender(of: event)
        MainActor.assumeIsolated {
            Links.log.notice("""
                link \(url.host() ?? "", privacy: .private(mask: .hash)) from \(sender?.bundleIdentifier ?? "?", privacy: .public); \
                app hidden=\(NSApp.isHidden) active=\(NSApp.isActive) launched=\(Links.launched)
                """)
        }
        Links.take(url, sender: sender?.localizedName, pid: sender?.processIdentifier, app: sender?.bundleIdentifier)
    }

    /// A link for a profile, by its id: from `--profile NAME <url>` on a
    /// command line, this launch's or a second Lun's passed on (#1479). A
    /// tab of a window of that profile, the one already open or one made
    /// out of sight, as a small window's is: in front there only when that
    /// window isn't on screen, so a window you are looking at keeps its
    /// tab. Its page loads, with the profile's sign-ins. Nothing comes
    /// forward, neither the app nor the window, and nothing asks: a script
    /// sends these, unattended. Only a web address, and only into a profile
    /// there is: one gone since it was sent opens nowhere, not elsewhere.
    @MainActor
    static func quietly(_ url: URL, profile id: UUID?) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let id, Profiles.shared.list.contains(where: { $0.id == id }) else {
            log.notice("link for a profile Lun hasn't got; opened nowhere")
            return
        }
        // Before the first window, there is no telling yet whether that
        // window is the profile's.
        guard launched else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { quietly(url, profile: id) }
            return
        }
        Store.network()
        let browser = Browsers.outOfSight(profile: id)
        let seen = browser.window.map { $0.isVisible && !$0.isMiniaturized } ?? false
        browser.open(url, foreground: !seen, atEnd: true).errand.link = true
        log.notice("link for a profile lands \(seen ? "behind" : "in front", privacy: .public); window \(describe(browser), privacy: .public)")
    }

    /// The app a link was clicked in, for the panel that asks which space it
    /// opens in: its name, and where Esc goes back to. Nil when the event
    /// doesn't say.
    private static func sender(of event: NSAppleEventDescriptor) -> NSRunningApplication? {
        guard let pid = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value, pid > 0
        else { return nil }
        return NSRunningApplication(processIdentifier: pid)
    }

    /// macOS shows a hidden app (⌘H), and brings it in front, about 40 ms
    /// before it hands it a link: by the time the link comes the app is
    /// neither hidden nor behind, so when it last was is kept here.
    private static func watchShowing() {
        let center = NotificationCenter.default
        watching = [
            center.addObserver(forName: NSApplication.didUnhideNotification, object: nil, queue: .main) { _ in
                shownAt = Date()
            },
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                activatedAt = Date()
                MainActor.assumeIsolated { frontPending() }
            },
        ]
    }

    /// Whether a link came while the app was hidden, or behind another app:
    /// it is so now, or stopped being so less than a second ago.
    static func cameWhile(_ now: Bool, endedAgo seconds: TimeInterval?) -> Bool {
        now || (seconds ?? .infinity) < 1
    }

    /// A link that came while the app was hidden (⌘H).
    @MainActor static var cameWhileHidden: Bool {
        cameWhile(NSApp.isHidden, endedAgo: since(shownAt))
    }

    /// A link that brought the app in front: one that launched it, or came
    /// while another app was in front.
    @MainActor static var broughtForward: Bool {
        !launched || cameWhile(!NSApp.isActive, endedAgo: since(activatedAt))
    }

    private static func since(_ date: Date?) -> TimeInterval? {
        date.map { Date().timeIntervalSince($0) }
    }

    /// Files and anything else the system opens with the app: an address, or
    /// a page on this Mac — an .html or .xhtml double-clicked in the Finder
    /// once Search is the Mac's browser (it says it can open them, see
    /// build.sh), which this used to drop without a word.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard Links.live else { return }
        for url in urls where url.isFileURL || Links.takes(url) {
            // A Boost someone gave you: asked about in the front window.
            if url.isFileURL, url.pathExtension.lowercased() == BoostFile.fileExtension {
                Browsers.front?.receiveBoost(from: url)
                continue
            }
            Links.take(url)
        }
    }

    /// A page handed off from your iPhone or another Mac, Search being the
    /// default browser: opened as a link from another app is, and only an
    /// http or https address (see Handoff.incoming). A test run takes none.
    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard !Store.testing, let url = Handoff.incoming(userActivity) else { return false }
        Links.take(url)
        return true
    }

    /// The Dock icon clicked with the window closed: bring the window back
    /// rather than doing nothing, which is what a hidden-title-bar SwiftUI
    /// window does by default.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // A test run started hidden stays so: another launch of the same app
        // (`open -n` of a second probe) can reach it as a reopen, and nothing
        // is brought back, made or brought forward for it.
        guard !Store.testing else { return false }
        if Browsers.reopening(anyShown: flag) { Browsers.reopen(anyShown: flag) }
        return true
    }

    /// Closing the last window leaves the app running, as Safari and Chrome
    /// do (#327): the Dock icon, ⌘N or a link brings a window back, with its
    /// tabs. Its session is written as it closes (see Browsers.closing).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// The Dock icon's menu: a window and a private one, as every browser has
    /// them, and the last one closed while there is one to bring back.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        add("New Window", #selector(newWindow))
        add("New Private Window", #selector(newPrivateWindow))
        if MainActor.assumeIsolated({ Browsers.lastClosedAt != nil }) {
            add("Reopen Closed Window", #selector(reopenClosedWindow))
        }
        return menu
    }

    @objc private func newWindow() {
        MainActor.assumeIsolated { Browsers.newWindow() }
    }

    @objc private func newPrivateWindow() {
        MainActor.assumeIsolated { _ = Browsers.newPrivateWindow() }
    }

    /// The window, whatever has been closed since: File's Reopen Closed Tab
    /// weighs the two. Any kept out of sight come back first, as for a new one.
    @objc private func reopenClosedWindow() {
        MainActor.assumeIsolated {
            Browsers.bringBack()
            _ = Browsers.reopenWindow()
        }
    }

    /// The browser, once it has a window. Anything that came earlier is
    /// handed over now — but none of it before the window is on screen.
    ///
    /// Five addresses at launch used to mean five web views built before the
    /// first frame, and a window that took a second to appear instead of a
    /// third of one. Now the window comes first; the first page goes into
    /// the blank tab that is already there, and the others fill in behind
    /// it, a few frames apart, in the order they came.
    @MainActor
    static func hand(to browser: Browser) {
        // Only the first window's arrival starts the delivery; the others
        // find it running.
        guard deliver == nil else { return }
        deliver = { url, app in
            stage.forward(land(url, from: app))
        }
        let early = waiting
        waiting = []
        guard let first = early.first else { return }
        onceShown { [weak browser] in
            guard let browser else { return }
            let target = browser.routed(first.url, from: first.app) ?? browser
            log.notice("link that waited lands; window \(describe(target), privacy: .public)")
            target.arrive(first.url)
            if let tab = target.activeID { check(tab, in: target) }
            stage.forward(target)
            for (n, (url, app)) in early.dropFirst().enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15 * Double(n + 1)) { [weak browser] in
                    guard let browser else { return }
                    // One a rule sends to a space opens there, in front.
                    if let routed = browser.routed(url, from: app) {
                        routed.open(url, foreground: true).errand.link = true
                    } else {
                        browser.open(url, foreground: false, atEnd: true, mayWait: true).errand.link = true
                    }
                }
            }
        }
    }

    /// An address from outside the window — a link from another app, or what
    /// was typed into the address field raised from one (Launcher.swift) —
    /// into the window in front, or one brought back for it: it lands where
    /// you are, not in the first window. Or the window, in its space, a rule
    /// of Settings › Spaces & Pins › Send links to a space sends it to (see
    /// SpaceRoutes.swift), by the address or by `app`, the bundle id of the
    /// app it came from. The window it went to, which is left for the
    /// caller to bring the app forward to.
    @MainActor
    @discardableResult
    static func land(_ url: URL, from app: String? = nil, typed: Bool = false) -> Browser {
        let front = landing()
        let browser = front.routed(url, from: app) ?? front
        arrive(url, in: browser, typed: typed)
        return browser
    }

    /// The window a link lands in (LinkTarget.landing), with the windows
    /// kept away back first, as Browsers.ensureWindow brings them: one on
    /// the desktop you are on, or brought there, or one in full screen.
    @MainActor
    private static func landing() -> Browser {
        Browsers.bringBack()
        let all = Browsers.all
        let front = Browsers.front.flatMap { front in all.firstIndex { $0 === front } }
        switch LinkTarget.landing(all.map(stage.look), front: front, appHidden: stage.app().hidden) {
        case .window(let index)?:
            return all[index]
        case .moveHere(let index)?:
            log.notice("link's window brought to this desktop; was \(describe(all[index]), privacy: .public)")
            stage.bringHere(all[index])
            return all[index]
        case nil:
            return Browsers.ensureWindow()
        }
    }

    /// A link in the space chosen for it (see LinkChooser), with that
    /// space's sign-ins from its first request: in a small window, or a tab
    /// of a window showing that space. False when the space is gone or no
    /// window can show it: it opens nowhere else. `over`: the app it was
    /// clicked in, for a small window over it, as the link found it: asked
    /// once the space is chosen, that is too long ago to tell.
    @MainActor
    static func open(_ url: URL, in space: UUID, little: Bool, over: StayBehind.Over? = nil) -> Bool {
        if little {
            guard let profile = Spaces.known[space]?.profileID else { return false }
            let front = Browsers.frontBrowser
            let browser = front.profileID == profile ? front : Browsers.outOfSight(profile: profile)
            LittleWindow.show(url, for: browser, space: space, over: over)
            return true
        }
        guard let browser = Browsers.window(showing: space) else { return false }
        arrive(url, in: browser)
        stage.forward(browser)
        return true
    }

    /// In a tab of `browser`, with its window in front.
    @MainActor
    private static func arrive(_ url: URL, in browser: Browser, typed: Bool = false) {
        let reuses = browser.active.map { $0.isBlank && !$0.floating } == true && browser.typed.isEmpty
        log.notice("""
            link lands in \(reuses ? "the blank tab" : "a new tab", privacy: .public); \
            window \(describe(browser), privacy: .public); of \(Browsers.all.count) windows
            """)
        browser.arrive(url, typed: typed)
        if let tab = browser.activeID { check(tab, in: browser) }
        stage.present(browser)
    }

    /// Runs once a window is actually showing, and one turn of the run loop
    /// after that, so the frame is on the screen before the work starts.
    /// Gives up waiting after a second or so and runs anyway — a launch
    /// started hidden has a window nobody can see yet.
    @MainActor
    static func onceShown(_ then: @escaping () -> Void, tries: Int = 0) {
        let shown = NSApp.windows.contains { $0.isVisible && $0.contentView != nil }
        if shown || tries > 40 {
            DispatchQueue.main.async(execute: then)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { onceShown(then, tries: tries + 1) }
        }
    }

    /// In front of the app the link was clicked in, the way a browser comes
    /// forward for Mail. Since macOS 14 an app is let in front when the app
    /// it is asked by hands the front over, and asks with `activate()`.
    /// Not every app hands it over: a link clicked in Notion, and in other
    /// apps built on Electron, left Search behind them. So if Search still
    /// isn't in front a moment later, it asks again the way it did before
    /// macOS 14.
    ///
    /// `lookedAt`: a test world opened to be looked at (./fresh.sh, with no
    /// script driving it) comes forward too — the launcher's Return there is
    /// how the launcher is tried by hand. Never one the bench drives.
    ///
    /// `showing`: the window a link went to. Ordered front while the app was
    /// still behind another — and with an app that doesn't hand the front
    /// over, it is — a window on another desktop or in a full screen of its
    /// own stayed there: the app came forward to whichever of its windows
    /// was on this desktop, or to none, and the page wasn't seen. It is
    /// ordered front again once the app is in front, which takes the Mac
    /// to it.
    @MainActor
    static func comeForward(lookedAt: Bool = false, showing browser: Browser? = nil) {
        // Never a test run's: a probe started hidden stays off every screen.
        guard live || (lookedAt && !Launcher.benchDriven) else { return }
        StayBehind.forget()
        if let window = browser?.window {
            pending = window
            pendingSince = Date()
            // In front already, as a link that unhid the app finds it.
            if NSApp.isActive { DispatchQueue.main.async { frontPending() } }
        }
        guard #available(macOS 14, *) else {
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        NSApp.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            guard !NSApp.isActive else { return }
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// Lun in front with only `window` forward: a small window that isn't
    /// left over the app you are in (StayBehind), or what such a one needs
    /// Lun in front for. NSApp's activation brings every window the app has
    /// (the browser's came up behind the small one); NSRunningApplication's,
    /// without activateAllWindows, only the key and main window, which this
    /// one is made. Nil: whichever has the keys, a sheet of it included, left
    /// with them.
    @MainActor
    static func comeForward(alone window: NSWindow?) {
        guard live else { return }
        StayBehind.forget()
        func forward() {
            window?.makeKeyAndOrderFront(nil)
            window?.makeMain()
        }
        NSRunningApplication.current.activate(options: [])
        forward()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            guard !NSApp.isActive, window?.isVisible != false else { return }
            NSRunningApplication.current.activate(options: [.activateIgnoringOtherApps])
            forward()
        }
    }

    /// The window a link went to, ordered front again now that the app is
    /// in front (see comeForward): only for two seconds after the link.
    @MainActor
    private static func frontPending() {
        guard let window = pending, let since = pendingSince, Date().timeIntervalSince(since) < 2 else { return }
        pending = nil
        let was = window.isOnActiveSpace
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        log.notice("""
            link's window ordered front again with the app in front, \
            \(Int(Date().timeIntervalSince(since) * 1000)) ms on; was on this desktop=\(was)
            """)
    }

    /// A link as another app hands one over, for the bench: `app` its
    /// bundle id.
    static func arrived(_ url: URL, sender: String? = nil, app: String? = nil) { take(url, sender: sender, app: app) }

    /// What another app may hand over: a web address, an email link once
    /// Search is the Mac's email app (build.sh declares mailto), or a page on
    /// this Mac as an address. Python's webbrowser, and the apps built on it
    /// that open their local page through a file that sends you on to
    /// localhost (Jupyter's way), hands a file:// address to the default
    /// browser with "open location", not as a file to open: dropped here,
    /// nothing opened (#775), where Safari and Firefox open it.
    private static func takes(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased() ?? ""
        return scheme.hasPrefix("http") || scheme == "mailto" || url.isFileURL
    }

    private static func take(_ url: URL, sender: String? = nil, pid: pid_t? = nil, app: String? = nil) {
        // An email link: the webmail's compose page, which then goes where
        // any link from another app goes — a tab, or a small window for
        // whoever chose that. With no webmail chosen, the next app that
        // takes email links, never Search again (see Mail.handToSystem).
        if url.scheme?.lowercased() == "mailto" {
            MainActor.assumeIsolated {
                if let compose = Mail.compose(for: url) {
                    if Store.testing { Mail.seen.append("app: " + compose.absoluteString) }
                    take(compose, sender: sender, pid: pid, app: app)
                } else {
                    Mail.handToSystem(url)
                }
            }
            return
        }
        if MainActor.assumeIsolated({ little(url, sender: sender, pid: pid, app: app) }) { return }
        if let deliver {
            deliver(url, app)
        } else {
            log.notice("link waits for a window")
            waiting.append((url, app))
            DispatchQueue.main.async { summon() }
        }
    }

    /// In a small window of its own, for whoever chose that (see
    /// Little.swift), and nothing else: the browser's window stays where it
    /// is — closed, in the Dock, behind another app, or never opened by a
    /// launch this link made. It went through `deliver`, which brings a
    /// window back first, so the browser came up behind the small window
    /// every time. Open in Search is what brings it now.
    ///
    /// Or, for whoever turned on asking which space (see
    /// LinkChooserPanel.swift), nowhere yet: the panel asks first, and the
    /// window stays where it is unless a tab is chosen there.
    @MainActor
    private static func little(_ url: URL, sender: String?, pid: pid_t?, app: String?) -> Bool {
        let prefs = Shared.prefs
        // A link a rule sends to a space opens there, with that space's
        // sign-ins.
        if SpaceRoutes.space(for: url, from: app) != nil {
            log.notice("link goes to a space by a rule")
            return false
        }
        if prefs.linksFindTabs, goToOpen(url) { return true }
        if asksSpace(for: url) {
            log.notice("link asks which space")
            keepWindowsAway()
            LinkChooserPanel.shared.ask(url, sender: sender, pid: pid)
            return true
        }
        guard prefs.littleLinks else { return false }
        log.notice("link opens in a small window")
        openLittle(url, from: pid)
        return true
    }

    /// Which space a web address opens in, asked before anything loads, for
    /// whoever turned that on: while there is more than one space, in all
    /// the profiles, to choose from. With one, the link goes as it always did.
    @MainActor
    private static func asksSpace(for url: URL) -> Bool {
        let prefs = Shared.prefs
        // The count last: it reads every profile's spaces from disk.
        return prefs.asksSpaceForLinks && prefs.usesSpaces && ["http", "https"].contains(url.scheme?.lowercased() ?? "")
            && LinkChooserPanel.allRows.count > 1
    }

    /// A small window for `url`, and the browser's windows left where they
    /// are: for a link from another app, and for the address field from
    /// any app with its small window asked for (Launcher.submit). `from`:
    /// the app the link came from, which closing it goes back to.
    @MainActor
    static func openLittle(_ url: URL, for asked: Browser? = nil, from pid: pid_t? = nil) {
        keepWindowsAway()
        // The space and sign-ins of the window in front, on screen or not.
        let browser = asked.flatMap { !$0.isPopup ? $0 : nil } ?? Browsers.frontBrowser
        LittleWindow.show(url, for: browser, from: pid, over: StayBehind.over, typed: asked != nil)
    }

    /// The browser's windows kept away for a link that launched the app, as
    /// a launch's are, or one that came while it was hidden (⌘H): the app is
    /// shown again with every window it had (see watchShowing), and the
    /// browser's came up beside the small window or the panel, as if the
    /// link had opened twice.
    @MainActor
    private static func keepWindowsAway() {
        guard !launched || cameWhileHidden else { return }
        Browsers.keepAway()
        Browsers.putAway()
    }

    /// The page already open, for whoever asked for that in Settings, with
    /// links opening in tabs or in small windows: a small window that has
    /// it comes forward, or a tab that has it, in its window, the window in
    /// front looked in first. Only each window's
    /// space on screen, as the address field's open pages are. False when
    /// none has it.
    ///
    /// Which window, when more than one has it, is LinkTarget.tabWindow's:
    /// one on this desktop first. One that can't be brought on screen is
    /// passed over, and the page opens where any link lands.
    @MainActor
    private static func goToOpen(_ url: URL) -> Bool {
        if let little = LittleWindow.all.last(where: { Browser.samePage(url, $0.tab.address) }) {
            log.notice("link already open in a small window")
            little.front(over: StayBehind.over)
            return true
        }
        let all = Browsers.all
        let having = all.indices.filter { all[$0].tabs.contains { Browser.samePage(url, $0.address) } }
        guard !having.isEmpty else { return false }
        let front = Browsers.front.flatMap { front in all.firstIndex { $0 === front } }
        guard let index = LinkTarget.tabWindow(all.map(stage.look), having: having, front: front,
                                               appHidden: stage.app().hidden),
              let tab = all[index].tabs.first(where: { Browser.samePage(url, $0.address) })
        else {
            log.notice("link already open in a tab, of no window that can be shown: opens anew")
            return false
        }
        let browser = all[index]
        log.notice("link already open in a tab; window \(describe(browser), privacy: .public)")
        // Windows a small window's launch kept off screen come back
        // first, all of them, as Open in Search brings them.
        Browsers.bringBack()
        browser.showTab(tab.id)
        stage.present(browser)
        stage.forward(browser)
        check(tab.id, in: browser)
        return true
    }

    /// A link that launches the app arrives as an Apple Event, taken above,
    /// and SwiftUI — seeing a launch that came to open something rather than
    /// a plain one — leaves its window for that event to open. It never sees
    /// the event, so nothing opened it: every link clicked in another app
    /// while Search was closed launched it with no window and the page
    /// nowhere. SwiftUI's delegate is asked instead for what a plain launch
    /// gets, its window; a single window, so asking twice can't make two.
    @MainActor
    private static func summon() {
        guard deliver == nil, window == nil, !summoned else { return }
        summoned = true
        _ = NSApp.delegate?.applicationOpenUntitledFile?(NSApp)
    }

    /// A launch ends with a browser window in sight: one macOS's state
    /// restoration left out (after quitting in full screen, #2003), or one
    /// a launch that came to open something never asked for, is made or
    /// brought forward.
    @MainActor
    private static func recoverLaunchWindow(plain: Bool, allowFollowUp: Bool) {
        let windows = NSApp.windows
        let action = Browsers.launchRecovery(
            plain: plain,
            keptAway: Browsers.keptAway,
            hidden: NSApp.isHidden,
            testing: Store.testing,
            hasLittle: !LittleWindow.all.isEmpty,
            hasBrowserWindow: !Browsers.browserWindows(in: windows).isEmpty,
            hasShownBrowserWindow: Browsers.hasShownBrowserWindow(in: windows),
            everShown: Browsers.everShown
        )
        switch action {
        case .none:
            return
        case .summon:
            if deliver == nil, window == nil {
                summon()
            } else if window == nil {
                _ = NSApp.delegate?.applicationOpenUntitledFile?(NSApp)
            }
            if !NSApp.isHidden, !Store.testing { comeForward() }
            if allowFollowUp {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    MainActor.assumeIsolated { recoverLaunchWindow(plain: plain, allowFollowUp: false) }
                }
            }
        case .front:
            _ = Browsers.frontLaunchWindow()
        }
    }

    /// The Help menu and Settings › About both come here: an email or an
    /// issue on GitHub, each a draft that already knows what build this is
    /// (Report.swift). The person still reads it and sends it themselves;
    /// nothing here sends anything.
    static func writeFeedback() {
        MainActor.assumeIsolated {
            Feedback.question().ask(over: Feedback.asking) { email in
                guard email else { return }
                Feedback.write(Feedback.email(version: Updater.version, build: Updater.build, system: Machine.system,
                                              chip: Machine.chip, extensions: Machine.extensions))
            }
        }
    }

    /// A window as the log tells it: whether it can be seen where you are.
    @MainActor
    static func describe(_ window: NSWindow?) -> String {
        guard let window else { return "none" }
        return "#\(window.windowNumber) visible=\(window.isVisible) key=\(window.isKeyWindow) "
            + "minimised=\(window.isMiniaturized) fullScreen=\(window.styleMask.contains(.fullScreen)) "
            + "onThisDesktop=\(window.isOnActiveSpace) away=\(Browsers.isAway(window))"
    }

    /// A browser's window as the log tells it, as a link sees it.
    @MainActor
    static func describe(_ browser: Browser) -> String {
        "#\(browser.window?.windowNumber ?? 0) " + stage.look(browser).said
    }

    /// Half a second on, whether the link is on screen: the app in front,
    /// its key window the one the link went to, on this desktop, with the
    /// link's tab still the one in front. By the tab rather than its
    /// address, which a redirect moves. When it isn't, said as a fault with
    /// what stood in the way, and one more try at showing it (see
    /// LinkTarget.healing); then whether that worked, so the log says which
    /// cases are left.
    ///
    /// `waited`: a window in front on another desktop, with the app in
    /// front, is on its way: the Mac takes most of a second to switch
    /// desktops, and says the window is on this one only once it has. It is
    /// looked at again before anything is tried.
    @MainActor
    private static func check(_ tab: Tab.ID, in browser: Browser, waited: Bool = false) {
        stage.later(waited ? 0.75 : 0.5) { [weak browser] in
            let was = missing(tab, in: browser)
            guard !was.isEmpty else {
                log.notice("link shown\(waited ? " once on its desktop" : "", privacy: .public)")
                stage.report(tab, .shown)
                return
            }
            if !waited, LinkTarget.switching(was), let browser {
                check(tab, in: browser, waited: true)
                return
            }
            let steps = LinkTarget.healing(was)
            log.fault("""
                link not shown: \(said(was), privacy: .public); \
                its window \(browser.map { describe($0) } ?? "none", privacy: .public); \
                key window \(describe(NSApp.keyWindow), privacy: .public); \
                trying \(steps.isEmpty ? "nothing" : steps.map(\.rawValue).joined(separator: ", "), privacy: .public)
                """)
            guard let browser, !steps.isEmpty else {
                stage.report(tab, .lost(was))
                return
            }
            for step in steps {
                if step == .selectTab { browser.showTab(tab) } else { stage.heal(step, browser) }
            }
            // Long enough for a window out of the Dock, or a switch to
            // another desktop, to have finished.
            stage.later(1) { [weak browser] in
                let now = missing(tab, in: browser)
                if now.isEmpty {
                    log.notice("link recovered from: \(said(was), privacy: .public)")
                    stage.report(tab, .recovered(from: was))
                } else {
                    log.fault("""
                        link still not shown: \(said(now), privacy: .public); \
                        it was: \(said(was), privacy: .public); \
                        its window \(browser.map { describe($0) } ?? "none", privacy: .public); \
                        key window \(describe(NSApp.keyWindow), privacy: .public)
                        """)
                    stage.report(tab, .stillNotShown(was: was, now: now))
                }
            }
        }
    }

    /// What keeps the link's tab from being seen, as the stage tells it.
    @MainActor
    private static func missing(_ tab: Tab.ID, in browser: Browser?) -> [LinkTarget.Reason] {
        guard let browser else { return [.gone] }
        let place: LinkTarget.TabPlace = browser.activeID == tab ? .front
            : browser.tabs.contains { $0.id == tab } ? .behind : .gone
        let app = stage.app()
        return LinkTarget.missing(stage.look(browser), tab: place, active: app.active, hidden: app.hidden)
    }

    private static func said(_ reasons: [LinkTarget.Reason]) -> String {
        reasons.map(\.rawValue).joined(separator: ", ")
    }

    /// A window as AppKit has it: what a link reads of the screen.
    @MainActor
    static func look(_ browser: Browser) -> LinkWindow {
        let window = browser.window
        return LinkWindow(
            open: browser.isOpen, popup: browser.isPopup, isPrivate: browser.isPrivate,
            visible: window?.isVisible == true, key: window?.isKeyWindow == true,
            minimised: window?.isMiniaturized == true,
            fullScreen: window?.styleMask.contains(.fullScreen) == true,
            onThisDesktop: window?.isOnActiveSpace == true, away: Browsers.isAway(window)
        )
    }

    /// A window on another desktop ordered in on the one you are on, as a
    /// profile's window is (OneWindow.onActiveSpace). Moved only once it is
    /// made key with the app in front, which may wait on the app the link
    /// came from (comeForward), so the window keeps to the desktop it is
    /// made key on for as long as the link's window is ordered front again.
    @MainActor
    private static func bringHere(_ window: NSWindow) {
        let kept = window.collectionBehavior
        let joining = OneWindow.joiningActiveSpace(kept)
        window.collectionBehavior = joining
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if window.collectionBehavior == joining { window.collectionBehavior = kept }
        }
    }

    /// A step of one more try at showing a link's page, on the screen. A
    /// test world's windows stay off it, unless it takes links (see live).
    @MainActor
    fileprivate static func perform(_ step: LinkTarget.Step, on browser: Browser) {
        guard live else { return }
        let window = browser.window
        switch step {
        case .unhide: NSApp.unhideWithoutActivation()
        case .bringBack: Browsers.bringBack()
        case .deminiaturize: window?.deminiaturize(nil)
        case .selectTab: break
        case .orderFront:
            window?.makeKeyAndOrderFront(nil)
            window?.orderFrontRegardless()
        case .activate: NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: - being the browser

    private static let probe = URL(string: "https://example.com")!

    /// The app links from other apps go to now.
    static var opener: URL? { NSWorkspace.shared.urlForApplication(toOpen: probe) }

    /// True when this app is where links from other apps go.
    static var isDefault: Bool {
        guard let handler = opener else { return false }
        return handler.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
    }

    /// Asks macOS to send http and https here.
    static func becomeDefault(_ done: @escaping (Bool) -> Void) { makeDefault(Bundle.main.bundleURL, done) }

    /// Asks macOS to send http and https to `app`. The system puts up its
    /// own confirmation; the answer arrives through `done`, on the main
    /// thread. Never from a test run, whichever button was pressed: the
    /// dialog and the default browser are the real Mac's.
    static func makeDefault(_ app: URL, _ done: @escaping (Bool) -> Void) {
        guard !Store.testing else { done(false); return }
        let group = DispatchGroup()
        var worked = true
        for scheme in ["http", "https"] {
            group.enter()
            NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: scheme) { error in
                if error != nil { worked = false }
                group.leave()
            }
        }
        group.notify(queue: .main) { done(worked) }
    }
}

extension Links.Stage {
    /// The screen itself.
    @MainActor static let appKit = Links.Stage(
        look: { Links.look($0) },
        app: { (NSApp.isActive, NSApp.isHidden) },
        present: { browser in
            guard let window = browser.window else { return }
            // Put away in the Dock, it stayed there: bringing a window to the
            // front doesn't take it out (#95).
            if window.isMiniaturized { window.deminiaturize(nil) }
            // A hidden probe's window stays out of sight.
            if Links.live || !NSApp.isHidden { window.makeKeyAndOrderFront(nil) }
        },
        forward: { Links.comeForward(showing: $0) },
        bringHere: { browser in
            guard Links.live, let window = browser.window else { return }
            Links.bringHere(window)
        },
        heal: { step, browser in Links.perform(step, on: browser) },
        later: { delay, then in DispatchQueue.main.asyncAfter(deadline: .now() + delay) { then() } },
        report: { _, _ in }
    )
}
