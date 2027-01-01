import Combine
import ImageIO
import SwiftUI
import WebKit

// One web view per tab, kept alive for as long as the tab is. Switching tabs
// takes the old view out of the window and puts the new one in — the page does
// not reload, does not lose its scroll position, and does not forget what you
// typed into it. That is the whole trick behind switching feeling instant.
//
// Kept alive, that is, while it is worth what it costs. A tab nobody has
// looked at for half an hour gives its view back (see `sleep(picture:)`) and
// keeps what it takes to come back exactly where it was.

enum Web {
    /// Where Search's own page scripts run, and where their messages come
    /// from: a world of their own beside the page's. They see the same page,
    /// and the page sees none of them — no variable of theirs, and no
    /// `window.webkit`, which Safari never shows a page and which sites read
    /// as an app's embedded web view rather than a browser. Google answered
    /// that with a CAPTCHA every few searches, and refused sign-ins as "not
    /// secure" (24 Sep 2026). Only Search's passkey patch has to stand in
    /// the page's own world, and nothing there leads back to it. From macOS
    /// 27 it sees into the page's closed shadow roots too (OwnWorlds.swift).
    @MainActor static let world = OwnWorlds.make("Search", closedRoots: true)

    /// The kinds of address a tab's page can have. Any other is a link for
    /// another app, and is handed to it (Browser.handOff).
    static func shows(scheme: String?) -> Bool {
        ["http", "https", "file", "about", "data", "blob", "chrome-extension", "webkit-extension"].contains(scheme?.lowercased() ?? "")
    }

    /// Called first thing in a `_doAfterNextPresentationUpdate:` block: the
    /// view outlives WebKit's call by one turn of the run loop. WebKit keeps
    /// the view for as long as the call is waiting and lets go of it as the
    /// call returns, which is inside its display link telling its observers
    /// of a refresh. A view closed meanwhile (a tab gone a moment after it
    /// drew) was freed right there, its own observer taken out of the list
    /// being walked, and the process died in
    /// DisplayLink::notifyObserversDisplayDidRefresh (issue 98: 1 run in 4
    /// of HandoffTests to WakeLatencyTests, 0 in 30 with this).
    @MainActor static func keepPastCallback(_ web: WKWebView) {
        DispatchQueue.main.async { withExtendedLifetime(web) {} }
    }

    /// Every handler of Search's taken off a controller: in its own world,
    /// and in the page's, where they all were before 24 Sep 2026 — a tab
    /// opened by a link inherits its opener's configuration, handlers
    /// included, and registering a name twice is a hard crash.
    @MainActor static func release(_ controller: WKUserContentController) {
        for name in [ScrollRelay.name, VeilRelay.name, FormRelay.name, ImageRelay.name, MediaKeys.name,
                     StoreRelay.name, PasskeyRelay.name, MiddleRelay.name, IconRelay.name, PopupGestureRelay.name, DuskRelay.name,
                     TranslateRelay.name, PageDrafts.name, MeetPiPRelay.name, CardRelay.name, DataRelay.name, SelectionRelay.name, PlayerTrack.name,
                     LateCopy.name] {
            controller.removeScriptMessageHandler(forName: name, contentWorld: world)
            controller.removeScriptMessageHandler(forName: name, contentWorld: .page)
        }
        controller.removeScriptMessageHandler(forName: HoveredLink.name, contentWorld: .defaultClient)
        controller.removeScriptMessageHandler(forName: Autoconsent.name, contentWorld: Autoconsent.world)
    }

    /// What every view says it is after "AppleWebKit … (KHTML, like Gecko)"
    /// — web tabs and extension views alike (see Extensions.init).
    ///
    /// The version is the Safari this Mac's WebKit belongs to. A fixed number
    /// went out of date with every macOS, and the installed Safari's isn't it
    /// either: on the two macOS before the newest, Safari is updated on its
    /// own, with a WebKit of its own inside, while every other app keeps the
    /// one macOS came with. On macOS 26 with Safari 27.3, a page told "Safari
    /// 27.3" by an engine that is Safari 26's sent what the engine can't run:
    /// Google Sheets broke at the first cell edited (#1437).
    static let userAgentName = "Version/\(safariVersion) Safari/605.1.15"

    /// Read once a run, not for each tab, extension view or agent's device.
    static let safariVersion: String = {
        // The WebKit this app runs on, wherever macOS keeps it.
        let webKit = Bundle(for: WKWebView.self).infoDictionary?["CFBundleVersion"] as? String
        let os = ProcessInfo.processInfo.operatingSystemVersion
        for path in ["/System/Cryptexes/App/System/Applications/Safari.app", "/Applications/Safari.app"] {
            if let info = Bundle(path: path)?.infoDictionary, let version = info["CFBundleShortVersionString"] as? String {
                return safariVersion(installed: version, build: info["CFBundleVersion"] as? String, webKit: webKit, os: os)
            }
        }
        return safariVersion(installed: nil, build: nil, webKit: webKit, os: os)
    }()

    /// The installed Safari's version while macOS's own WebKit is as new as
    /// the one it was built with; otherwise, or where Safari can't be read,
    /// the Safari this macOS came with. That can be a little under what the
    /// WebKit is: a page then sends older code that still runs, where saying
    /// too much breaks it.
    static func safariVersion(installed: String?, build: String?, webKit: String?, os: OperatingSystemVersion) -> String {
        // 21624.4.5.11.5 is WebKit 624.4, with macOS 26's 21 before it (20
        // for macOS 15, 22 for macOS 27: WebKit's Version.xcconfig). That
        // says which macOS a build is for, not how new it is, so it is left
        // out; and what follows 624.4 differs between builds of one release.
        func release(_ build: String?) -> [Int]? {
            let parts = (build ?? "").split(separator: ".").prefix(2).compactMap { Int($0) }
            return parts.count == 2 ? [parts[0] % 1000, parts[1]] : nil
        }
        if let installed, let safari = release(build), let engine = release(webKit), !engine.lexicographicallyPrecedes(safari) {
            return installed
        }
        // From macOS 26 Safari shares its number; before, it was 3 ahead
        // (14 -> 17, 15 -> 18). The point release is macOS's, up to .6: the
        // ones after bring security fixes and no newer Safari.
        let major = os.majorVersion >= 26 ? os.majorVersion : os.majorVersion + 3
        return "\(major).\(min(os.minorVersion, 6))"
    }

    /// One pool for every tab. The property is deprecated and said to do
    /// nothing now, but a configuration without it gets a pool of its own
    /// when its view is made — so every new tab started a web process from
    /// cold, fonts registered and all, on the main thread, before its page
    /// could begin: 41 to 59 ms from a bookmark or Return to the load
    /// starting, the window stuck meanwhile. Sharing one lets WebKit have
    /// the next process ready: 9 to 10 ms, for the same memory and the same
    /// number of processes (measured with ./bench bookmark URL new, 24 Sep 2026).
    /// It also carries Search's geolocation provider (see SiteLocation),
    /// which asks macOS nothing until a page you allowed wants a position.
    static let pool: WKProcessPool = {
        let pool = WKProcessPool()
        SiteLocation.provide(pool)
        // Reach Servers on This Mac's scheme, secure for every page process
        // (LocalServers.swift).
        MainActor.assumeIsolated { LocalServers.register(pool) }
        return pool
    }()

    /// `space`: the space the tab belongs to, when it is not the one on
    /// screen — a parked row made ahead of time (see Spaces.swift).
    /// `store`: a shy tab's own, for one opened from it — a link followed
    /// out of a private page is still signed in to whatever that page was.
    /// `extensions`: false for a coding agent's headless page, which none of
    /// your extensions, and what they know of you, ever sees.
    /// `applePay`: whether this copy is signed for Apple Pay on websites; the
    /// tests stand in for one that is (ApplePay.swift).
    static func configuration(shy: Bool = false, space: UUID? = nil, store: WKWebsiteDataStore? = nil,
                              extensions: Bool = true, applePay: Bool = ApplePay.entitled) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        // The real store, not the ephemeral one: staying signed in between
        // launches is the difference between a browser and a preview pane. A
        // shy tab gets its own store, which exists only while it does — its own
        // cookies, its own sign-ins, and nothing left behind when it closes.
        // With spaces on, each space's tabs share a store of that space's.
        config.websiteDataStore = store ?? (shy ? .nonPersistent() : MainActor.assumeIsolated { Spaces.store(for: space ?? Spaces.current) })
        // A private tab's store is made right here and is in no list, so the
        // proxy is put on it here too, or a private tab alone would go direct.
        // It goes the way of the space it was opened in (SpaceProxy).
        if shy {
            let own = config.websiteDataStore
            MainActor.assumeIsolated {
                BrowserProxy.shared.attach(own, private: true, route: SpaceProxy.key(for: space ?? Spaces.current))
            }
        }
        // Web notifications go through the store (see Notifications.swift);
        // a private tab's is left without, and a page there is refused.
        if !shy { let kept = config.websiteDataStore; MainActor.assumeIsolated { SiteNotifications.shared.attach(kept) } }
        config.processPool = Web.pool
        // A site always allowed the camera can list the cameras (see CaptureDevices).
        CaptureDevices.apply(to: config.preferences)
        // A test run's pretend camera and microphone (see ExtensionCapture).
        if #available(macOS 15.4, *), Store.testing { ExtensionCapture.mockDevices(config.preferences) }
        // Chrome extensions see every page but a private one, unless Settings
        // › Extensions lets one in, and WebKit then lets in only that one.
        // The controller has to be there when the view is made; it can't be
        // added after.
        if #available(macOS 15.4, *), extensions {
            MainActor.assumeIsolated {
                let id = space.map(Spaces.profile(of:))
                    ?? store.flatMap(Profiles.profile(of:))
                    ?? store?.identifier.map(Spaces.profile(of:))
                    ?? Spaces.profile(of: Spaces.current)
                let owner = Extensions.of(id)
                if !shy || owner.contexts.values.contains(where: \.hasAccessToPrivateData) { owner.attach(config) }
            }
        }
        // Left alone, WKWebView says only "AppleWebKit … (KHTML, like Gecko)" —
        // no browser, no version. Google reads that as something it doesn't
        // recognise and serves the stripped-back page from a decade ago:
        // no side panel, no dark mode, none of the modern tabs. Naming a
        // version turns it into the same string Safari sends, and the modern
        // page comes back.
        config.applicationNameForUserAgent = Web.userAgentName
        config.allowsAirPlayForMediaPlayback = true
        // Off by default on macOS, which is why a full-screen button on a video
        // did nothing at all: the page asks, and WebKit refuses without a word.
        config.preferences.isElementFullscreenEnabled = true
        // WebKit's synchronous popup check rejects async POST sign-ins.
        // The UI delegate instead consumes a recent trusted interaction
        // recorded in Search's isolated world (see PopupGesture.swift).
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        // Sound waits for a click, as everywhere; video too when Settings
        // says videos wait (Never Auto-Play, in Safari's words).
        config.mediaTypesRequiringUserActionForPlayback = Web.playback
        MainActor.assumeIsolated {
            PrivacySignal.apply(to: config, shy: shy)
            ClickIDs.apply(to: config.preferences, shy: shy)
        }
        HTTPSFirst.apply(to: config)
        ApplePay.apply(to: config, entitled: applePay)
        // Answers only a site with Reach Servers on This Mac on (LocalServers.swift).
        MainActor.assumeIsolated { LocalServers.attach(config) }
        if Store.testing, !Store.measuring { config.preferences.inactiveSchedulingPolicy = .none }
        inspector(config.preferences)
        backspaceStays(config.preferences)
        tabLinks(config.preferences)
        NativePiP.allow(config.preferences)
        SoundBuffer.keepShort(config.preferences)
        return config
    }

    /// What a page may not play until it is clicked or a key pressed, as
    /// Settings › Auto-play says: sound (Stop Media with Sound), video as
    /// well (Never Auto-Play), or nothing (Allow All Auto-Play).
    static var playback: WKAudiovisualMediaTypes {
        if Store.settings.bool(forKey: Preferences.waitsKey) { return .all }
        return Store.settings.bool(forKey: Preferences.soundKey) ? [] : .audio
    }

    /// Every live page view, for preferences that apply across windows and for the bench.
    @MainActor static let pages = NSHashTable<PageView>.weakObjects()

    /// Closes a view's page now, as freeing the view would. The name is
    /// outside the public framework, so it is asked first.
    @MainActor static func close(_ web: WKWebView) {
        let close = NSSelectorFromString("_close")
        if web.responds(to: close) { web.perform(close) }
    }

    /// How long a view a tab let go of may stay in memory before its page
    /// is closed by hand (#1806): time for WebKit's own answers to the
    /// view's last calls, which hold it, to come back.
    static let heldGrace: TimeInterval = 2

    /// Closes the page of a view nobody should be using any more, if
    /// something still holds the view after `delay` (#1806). The view is
    /// never shown again: a tab builds a new one when it wakes.
    ///
    /// Held here until then, and let go here. Left to whatever held it last,
    /// a view could be freed inside one of WebKit's own callbacks, a picture
    /// or a presentation update coming back, and the process died in
    /// DisplayLink::notifyObserversDisplayDidRefresh (see keepPastCallback).
    /// An extension's new tab page that sends the tab straight on to a
    /// website has its view let go a moment after it drew (#451).
    @MainActor static func close(_ web: WKWebView, ifHeldFor delay: TimeInterval) {
        weak let held = web
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [web] in
            MainActor.assumeIsolated { withExtendedLifetime(web) {} }
            // A turn later, once this block has let go of it: still there,
            // something else holds it.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let held { close(held) }
                }
            }
        }
    }

    /// Ends `web`'s page process if WebKit says it has stopped answering (its
    /// own timer, the one behind Safari's "This webpage is not responding").
    /// True if it was ended. Pages of the same site sharing that process were
    /// stuck with it, and load again as they are next shown
    /// (Browser.pageProcessEnded).
    @MainActor static func endIfHung(_ web: WKWebView) -> Bool {
        let ask = "_webProcessIsResponsive"
        guard web.responds(to: end), !closed(web) else { return false }
        let answering: Bool
        if let told = answersInTest {
            answering = told(web)
        } else {
            guard web.responds(to: NSSelectorFromString(ask)) else { return false }
            answering = web.value(forKey: ask) as? Bool ?? true
        }
        guard !answering else { return false }
        web.perform(end)
        return true
    }
    private static let end = NSSelectorFromString("_killWebContentProcessAndResetState")

    /// Has WebKit take the page's process for ended, and say so, as after a
    /// crash: for one ended behind its back (ExtensionCosts).
    @MainActor static func ended(_ web: WKWebView) {
        if web.responds(to: end), !closed(web) { web.perform(end) }
    }

    /// What WebKit's timer would say, for the unit tests.
    @MainActor static var answersInTest: ((WKWebView) -> Bool)?

    /// Whether a view's page has been closed: it has no process any more.
    /// For the bench (Tests/closed_process.py).
    @MainActor static func closed(_ web: WKWebView) -> Bool {
        let key = "_webProcessIdentifier"
        guard web.responds(to: NSSelectorFromString(key)) else { return false }
        return (web.value(forKey: key) as? Int ?? 0) <= 0
    }

    /// Whether WebKit counts the page as unseen once its window is covered.
    /// The name is outside the public framework, so it is asked first.
    @MainActor static func occlusionDetection(_ web: WKWebView) -> Bool {
        let get = NSSelectorFromString("_windowOcclusionDetectionEnabled")
        guard web.responds(to: get) else { return false }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(web.method(for: get), to: Getter.self)(web, get)
    }

    @MainActor static func occlusionDetection(_ web: WKWebView, enabled: Bool) {
        let set = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        guard web.responds(to: set) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(web.method(for: set), to: Setter.self)(web, set, enabled)
    }

    /// WebKit's "developer extras": Inspect Element in a page's right-click
    /// menu, and the Web Inspector the View menu opens (see Inspector.swift).
    /// isInspectable alone only lets Safari's Develop menu reach the page.
    /// The name is outside the public framework, so it is asked first.
    /// A page the Web Inspector reaches, as every tab's is: Safari's Develop
    /// menu and Inspect Element both. The side panel's website follows the
    /// same rule through this.
    @MainActor static func inspectable(_ web: WKWebView) {
        if #available(macOS 13.3, *) { web.isInspectable = true }
        inspector(web.configuration.preferences)
    }

    static func inspector(_ preferences: WKPreferences, on: Bool = true) {
        let set = NSSelectorFromString("_setDeveloperExtrasEnabled:")
        guard preferences.responds(to: set) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(preferences.method(for: set), to: Setter.self)(preferences, set, on)
    }

    /// WebKit's ⌫ as Back and ⇧⌫ as Forward, off as in Safari (#1161).
    /// Back is ⌘[, or what Settings gives it. Settings › Keyboard & Mouse ›
    /// Backspace goes back turns it on (idea 1120): WebKit then goes back
    /// only for a ⌫ nothing in the page took — not in a field or editable
    /// text, not one the page stopped — with no ⌘, ⌥ or ⌃ held.
    static func backspaceStays(_ preferences: WKPreferences) {
        backspace(preferences, goesBack: Store.settings.bool(forKey: Preferences.backspaceKey))
    }

    static func backspace(_ preferences: WKPreferences, goesBack: Bool) {
        let set = NSSelectorFromString("_setBackspaceKeyNavigationEnabled:")
        guard preferences.responds(to: set) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(preferences.method(for: set), to: Setter.self)(preferences, set, goesBack)
    }

    /// The switch turned: every page open now follows it, without a reload.
    /// A page's preferences are its configuration's, shared, and WebKit
    /// hands a change on to the page.
    @MainActor static func backspaceEverywhere() {
        for page in pages.allObjects { backspaceStays(page.configuration.preferences) }
    }

    /// Tab goes to every link on a page too, not only to fields and
    /// buttons: Safari's "Press Tab to highlight each item on a webpage",
    /// off there as here (#2107). ⌥Tab does the other one either way, which
    /// WebKit decides. Buttons and other controls also follow the Mac's own
    /// System Settings › Keyboard › Keyboard navigation, as in Safari.
    static func tabLinks(_ preferences: WKPreferences) {
        preferences.tabFocusesLinks = Store.settings.bool(forKey: Preferences.tabLinksKey)
    }

    /// The switch turned: every page open now follows it, without a reload.
    @MainActor static func tabLinksEverywhere() {
        for page in pages.allObjects { tabLinks(page.configuration.preferences) }
    }
}

/// WKWebView can pause a page's media, but not mute it and let it keep
/// playing, the one thing a tab's own speaker does everywhere else. WebKit
/// has that mute one call down from the public framework: the one Safari's
/// own tabs use, the page's JavaScript none the wiser. The names are asked
/// for first, the way `inspector(_:on:)` above asks, and a WebKit without
/// them leaves the tab heard rather than falling over.
enum Muter {
    /// `_mediaMutedState` is a bitmask. Its low bit is the page's own
    /// sound, the only one a tab's speaker should touch: the others are the
    /// camera and the microphone, someone else's to turn off.
    static func set(_ muted: Bool, on web: WKWebView) {
        let set = NSSelectorFromString("_setPageMuted:")
        guard let state = state(of: web), web.responds(to: set) else { return }
        typealias Write = @convention(c) (AnyObject, Selector, UInt) -> Void
        unsafeBitCast(web.method(for: set), to: Write.self)(web, set, muted ? state | 1 : state & ~UInt(1))
    }

    static func state(of web: WKWebView) -> UInt? {
        let get = NSSelectorFromString("_mediaMutedState")
        guard web.responds(to: get) else { return nil }
        typealias Read = @convention(c) (AnyObject, Selector) -> UInt
        return unsafeBitCast(web.method(for: get), to: Read.self)(web, get)
    }
}

/// Sites you let play sound by themselves, from the site card: Safari's
/// per-site Allow All Auto-Play (#223). Every other site follows Settings ›
/// Auto-play: Stop Media with Sound, the default, keeps sound waiting for a
/// click; Allow All Auto-Play lets every site play with its sound; Never
/// Auto-Play lets no site play by itself, whatever its card says. A site's
/// switch is remembered, as its zoom is, and never from a private tab.
///
/// WebKit takes it for each page as it loads, through the page's own
/// preferences, under a name outside the public framework — asked for
/// first, as `Muter` asks, so a WebKit without it only leaves the site
/// waiting for a click. Its values, checked on macOS 26: 0 the default,
/// 1 allow, 2 allow without sound, 3 deny.
enum Autoplay {
    private static func key(_ host: String) -> String { "autoplay." + host }

    static func allowed(_ host: String) -> Bool {
        Store.settings.bool(forKey: key(host))
    }

    /// Off keeps nothing, as a site at the usual zoom keeps nothing.
    static func set(_ on: Bool, for host: String) {
        if on {
            Store.settings.set(true, forKey: key(host))
        } else {
            Store.settings.removeObject(forKey: key(host))
        }
    }

    /// For a page about to load at `url`, in a view made with `made`:
    /// allowed to play, held to what Settings › Auto-play says now, or left
    /// alone. WebKit fixes `made` when the view is made, so a tab open
    /// before the choice moved — and a link opened from it, with a copy of
    /// its configuration — kept the old answer until it slept. The page's
    /// own policy says what the choice says instead, from its next load.
    static func apply(to preferences: WKWebpagePreferences, for url: URL, shy: Bool,
                      made: WKAudiovisualMediaTypes) {
        let waits = Store.settings.bool(forKey: Preferences.waitsKey)
        let all = !waits && Store.settings.bool(forKey: Preferences.soundKey)
        let policy: Int
        if all || (!waits && !shy && url.host().map(allowed) == true) {
            policy = 1
        } else if waits, !made.contains(.video) {
            policy = 3
        } else if !waits, made != .audio {
            // Made under Never or Allow All: sound waits again.
            policy = 2
        } else {
            return
        }
        let set = NSSelectorFromString("_setAutoplayPolicy:")
        guard preferences.responds(to: set) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Int) -> Void
        unsafeBitCast(preferences.method(for: set), to: Setter.self)(preferences, set, policy)
    }
}

/// How far down its page a tab is. Its own object, watched by the fill in
/// the tab's pill alone: as part of the tab, every percent scrolled re-ran
/// everything that watches the tab — the page's stage, the buttons, the
/// row — two to four milliseconds of the window's time each, while WebKit
/// needed that thread to put the scrolled page on screen.
@MainActor
final class Reading: ObservableObject {
    @Published var value: Double = 0
}

/// Whether a tab's page is on its way, and whether it has somewhere to go
/// back or forward to (`Tab.nav`). Its own object, watched by what shows it:
/// a page loading turns these two to four times, and as part of the tab each
/// turn drew again everything that watches the tab, for a ring in its row and
/// the arrows.
///
/// A view that reads them through the tab alone is not drawn again when they
/// change: `tab.loading` is for asking now, as a key or an agent does. A view
/// watches this (`@ObservedObject var nav: Navigation`, given `tab.nav`), and
/// so does one that shows what turns with a load but says nothing itself: the
/// page's view (`tab.built`), its certificate.
@MainActor
final class Navigation: ObservableObject {
    @Published fileprivate(set) var loading = false
    @Published fileprivate(set) var canGoBack = false
    @Published fileprivate(set) var canGoForward = false
}

/// A tab's sideways swipe, for its disc alone (see `Tab.pulling`).
final class Pulling: ObservableObject {
    @Published var pull: Pull?
}

/// The fill itself: the grey that grows from the left of the tab you are on
/// as you read down its page, in a width it is given.
struct ReadingFill: View {
    @ObservedObject var meter: Reading
    let width: CGFloat

    var body: some View {
        Rectangle()
            .fill(Palette.ink.opacity(0.055))
            .frame(width: width * meter.value)
            .animation(Motion.quick, value: meter.value)
    }
}

@MainActor
final class Tab: ObservableObject, Identifiable, HandsKeysBack {
    let id = UUID()

    /// The page. Built the first time anyone asks for it, not when the tab
    /// is — a session of twenty tabs coming back is twenty objects, not
    /// twenty web views and their processes fighting the first frame.
    var web: PageView {
        if let built { return built }
        let view = build()
        built = view
        return view
    }
    /// Closed for good. What still draws it on its way out, a peek fading,
    /// asks for no page: that built an empty one in the place of the one
    /// that had just gone.
    private(set) var closed = false
    /// The web view if there is one yet, for the callers that must not be
    /// the reason there is.
    private(set) var built: PageView? {
        didSet { contentController = built?.configuration.userContentController }
    }
    /// The page's scripts and rules, kept from when it was built: a web
    /// view's `configuration` is a copy made afresh at every reading, which
    /// cost more than everything else done at a link followed.
    private(set) var contentController: WKUserContentController?
    /// How its page is to be made. A tab brought back from the last
    /// session has none until it is built: each configuration is a few
    /// WebKit objects (preferences, a content controller, the page's own
    /// preferences), and with hundreds of tabs that sleep all day they were
    /// most of what a tab cost. Only the store is decided at once, because
    /// it says where the tab's sign-ins are (see `store`).
    private var made: WKWebViewConfiguration?
    private var configuration: WKWebViewConfiguration {
        get {
            if let made { return made }
            let config = Web.configuration(shy: shy, store: store)
            made = config
            return config
        }
        set {
            made = newValue
            store = newValue.websiteDataStore
        }
    }
    let extensionReturn = ExtensionReturnNavigation()

    /// The address typed to get here, until its page is in (TypedVisit.swift).
    var typedVisit: TypedVisit?

    /// Whether its page was made with the extension controller in it — every
    /// ordinary tab, and a private one only when extensions were allowed
    /// there as it was made (a controller can't be added to a page later).
    @available(macOS 15.4, *)
    @MainActor var extensionOwner: Extensions {
        if let owner = made?.webExtensionController?.delegate as? Extensions { return owner }
        let id = (delegate as? Browser)?.profileID ?? Profiles.profile(of: store)
            ?? store.identifier.map(Spaces.profile(of:)) ?? Profile.personalID
        return Extensions.of(id)
    }
    @available(macOS 15.4, *)
    var carriesExtensions: Bool { configuration.webExtensionController != nil }
    /// Where its cookies and sign-ins are kept.
    private(set) var store: WKWebsiteDataStore
    /// Whoever handles navigation and windows for this page; applied when
    /// the page is built, whenever that is.
    weak var delegate: (WKNavigationDelegate & WKUIDelegate)? {
        didSet {
            built?.navigationDelegate = delegate
            built?.uiDelegate = uiDelegate(delegate)
        }
    }
    /// An extension's page answers WebKit's question about recording the
    /// screen itself (see ExtensionCapture); held here, as WebKit doesn't.
    private var pageDelegate: NSObject?

    private func uiDelegate(_ delegate: (WKNavigationDelegate & WKUIDelegate)?) -> WKUIDelegate? {
        guard #available(macOS 15.4, *), let config = made, MainActor.assumeIsolated({ Extensions.ownsPages(config.userContentController) }) else { return delegate }
        let made = pageDelegate as? ExtensionPageDelegate ?? ExtensionPageDelegate()
        made.next = delegate
        pageDelegate = made
        return made
    }
    /// The stylesheet a page not yet built is to be armed with.
    private var veils = ""
    /// What a private tab took off its page, written down nowhere and kept
    /// for that page only: a new document, a reload of it too, starts with
    /// none, and one that only changes its own address (#, pushState) keeps
    /// them. Kept by the tab in its window, they were put on the next page
    /// too as soon as something was taken off there, where the same name can
    /// mean another thing (upstream Search #2593).
    var passingVeils: [Veil] = []
    var passingCSS: String { passingVeils.map { "\n" + $0.rule }.joined() }

    @Published private(set) var title = ""
    @Published private(set) var address: URL? { didSet { settleSound() } }
    /// The address of the page that is actually on screen. `address` moves
    /// to where the tab is going as soon as a load starts, while the page
    /// and its certificate are still the old one's: what is said about the
    /// connection, and which passwords a sign-in box is offered, go by this
    /// one, set when the new page has arrived.
    @Published private(set) var committed: URL?
    var pageAddress: URL? { committed ?? address }
    /// What the tab says at rest about where its page is (AtRest.swift):
    /// the document that arrived, never one only on its way. A page that
    /// opened this tab can write into it while the address it asked for is
    /// still loading, and that address must not vouch for what it wrote.
    /// A tab with no view (asleep, restored) has only its address to say.
    var restAddress: URL? {
        if failure != nil, let failedAt { return failedAt }
        return built == nil ? address : committed
    }

    /// Where the last load was going when it failed before arriving — a
    /// refused connection, a host that isn't there, a broken certificate —
    /// as WebKit's error names it (NSURLErrorFailingURLErrorKey), never as
    /// the page says it. WebKit puts its own address back to the page still
    /// underneath; the tab says, copies and reloads this one instead, as
    /// Safari and Chrome do (idea 1080): an OAuth code sent to a localhost
    /// port nothing listens on can be copied out. Only while the failure is
    /// up over the page: anything else that moves the tab lets it go.
    private(set) var failedAt: URL? {
        didSet { steps() }
    }

    /// The failure that `Browser.fail` has just put up was a load to `url`.
    func failed(at url: URL?) {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
        failedAt = url
        address = url
    }

    private(set) var documentGeneration: UInt64 = 0

    /// The colour along its page's top, for the row above it.
    let tint = PageTint()

    /// The page on screen didn't all arrive: the connection broke, or it was
    /// stopped. Until the next page.
    var brokeOff = false

    /// The page on screen was only asked for, not the answer to something
    /// sent: it can be asked for again (SlowPage.swift).
    private(set) var arrivedByGET = false

    func didCommit() {
        documentGeneration &+= 1
        arrivedByGET = dnsRetryMade && dnsRetry.asksByGET
        passingVeils = []
        brokeOff = false
        if showingPDF { showingPDF = false }
        showsData = nil
        lastHeard = nil
        built?.draftFrames.removeAll()
        built?.standUp()
        built?.wheelZoom.forget()
        built?.smartZoom.stop()
        popupGesture.clear()
        // A woken page has its sessionStorage and its place back; later
        // ones don't get them.
        let session = KeptSession.committed(self), place = KeptPlace.committed(self)
        if session || place { arm(hiding: veils) }
        // What the old page was refused went with it.
        if !blockedPopups.isEmpty { blockedPopups = [] }
        // A translated page is gone; its frames with it.
        if translator != nil || translation != nil || !translateFrames.isEmpty { translationGone(sleeping: false) }
        // A new document: whatever the old one waited for under its field
        // went with it.
        if let built { Passkeys.shared.forget(built) }
        // Its sign-in frame too: the new page speaks for its own boxes.
        signInFrameLeft()
        // What was paused from the tab went with the old page's tracks, and
        // what it waited for with the old page. Its marks too: a page that
        // had stopped both and only waited has no state of WebKit's left to
        // change, and stayed marked as paused on every page after it.
        dropWaiting()
        cameraPaused = false
        microphonePaused = false
        showCapture()
        // Its videos too: the new one says when one of its own plays.
        playingVideo = false
        inPictureInPicture = false
        // And what it said it plays.
        track.left()
        // about:blank too: a document another page wrote into (an opener
        // sending its window there, then writing) is that page's, not the
        // one before it, and is offered nothing that belonged to it.
        if let url = built?.url { committed = url }
        soundArrived()
        // A link followed out of an article is a page, not an article: ⇧⌘R
        // reads it rather than reloading it, and the article's corner goes.
        reader = false
        // Whatever failed before it, this page is the one on screen now.
        if failedAt != nil {
            failedAt = nil
            if let url = built?.url, url.absoluteString != "about:blank" { address = url }
        }
        // A page arrived after all: the address is its own again.
        if held != nil, let url = built?.url, url.absoluteString != "about:blank" {
            held = nil
            address = url
        }
    }

    /// An address the tab shows, and reports to extensions, without loading
    /// it (see ExtensionAuth.handOver). The page on screen stays. WebKit
    /// going back to that page's address as the cancelled load unwinds is not
    /// a move, so the observer below lets it pass. The page is WebKit's own
    /// current item, not `committed`, which a same-site load in progress has
    /// already moved on.
    private(set) var held: URL?
    private var heldOver: URL?

    func hold(_ url: URL) {
        held = url
        heldOver = built?.backForwardList.currentItem?.url
        address = url
        failure = nil
    }
    /// Watched by the views that show these, which reading them here does
    /// not do (see Navigation). Told only of a change: WebKit says the same
    /// again and again as a page loads.
    let nav = Navigation()
    private(set) var loading: Bool {
        get { nav.loading }
        set { if nav.loading != newValue { nav.loading = newValue } }
    }
    private(set) var canGoBack: Bool {
        get { nav.canGoBack }
        set { if nav.canGoBack != newValue { nav.canGoBack = newValue } }
    }
    private(set) var canGoForward: Bool {
        get { nav.canGoForward }
        set { if nav.canGoForward != newValue { nav.canGoForward = newValue } }
    }
    /// Set when the page never arrived — no host, no network, a refused
    /// connection, a process that kept dying. Shown in place of the page
    /// rather than in a dialog.
    @Published var failure: String? {
        didSet {
            // Lun's own words are over the page, on the window's ground.
            if failure != nil { tint.clear() }
            if failure == nil {
                failureCode = 0
                dead = false
                if wifiSignIn != nil { wifiSignIn = nil }
                if failedAt != nil { failedAt = nil }
                // A page came, or the tab went elsewhere: no more tries.
                if dnsRetryMade { dnsRetry.stop() }
                if devWaitMade { devWait.stop() }
            }
        }
    }
    /// The load's own error code, for the page that says what went wrong
    /// (Trouble); 0 when it wasn't a load.
    var failureCode = 0
    /// The failure up is the Wi-Fi holding the page until you sign in, and
    /// this is where to (CaptivePortal.swift). Goes with the failure.
    @Published var wifiSignIn: URL?
    /// Opened to sign in to the Wi-Fi: a bad certificate here is asked
    /// about as ever, since the gateway's own page is where it is.
    var forWiFiSignIn = false
    /// An address typed with no scheme that the field sent to https://
    /// (Address.url): tried over http:// once if https:// can't connect
    /// (HTTPSGuess, #1653). Cleared once used or replaced.
    var httpsGuess: URL?
    /// The name and password last sent to a server asking for them, until a
    /// page comes (HTTPAuthentication.swift).
    var signInSent: SentSignIn?
    /// Tries at a page that failed on its lookup (DNSRetry.swift).
    private(set) lazy var dnsRetry: DNSRetry = {
        dnsRetryMade = true
        return DNSRetry(tab: self)
    }()
    private var dnsRetryMade = false
    /// The wait for a dev server on this Mac that isn't answering
    /// (DevServerWait.swift).
    private(set) lazy var devWait: DevServerWait = {
        devWaitMade = true
        return DevServerWait(tab: self)
    }()
    private var devWaitMade = false
    /// How far down the page you are, nought to one. The tab's own pill fills
    /// with it. Kept apart from the rest of the tab (see Reading): it changes
    /// all the way down a page, and only the fill has any use for it.
    let meter = Reading()
    /// How long the page is, in screens of it: one for a page that doesn't
    /// scroll. Read with the meter, from the same report; nothing is drawn
    /// from it as it changes (see TabSwitcher's moons). None before the page
    /// has said.
    private(set) var screens: Double?
    var reading: Double {
        get { meter.value }
        set { if meter.value != newValue { meter.value = newValue } }
    }

    /// True while the page has been stripped back to its article.
    @Published private(set) var reader = false

    /// Asking the site for its markdown, which can take a moment; a second
    /// ⇧⌘R meanwhile is the same request, not another.
    private var seekingTwin = false

    /// Leaving reading mode reloads rather than putting the old markup back:
    /// restoring the HTML gives you a page that looks right and does nothing,
    /// because every listener the page had was thrown away with it.
    func toggleReader(_ done: @escaping (Bool) -> Void) {
        guard isWeb, showsData == nil else {
            done(false)
            return
        }
        guard !reader else {
            reader = false
            web.reload()
            done(true)
            return
        }
        guard !seekingTwin else { return }
        guard Shared.prefs.readsTwins else {
            guess(done)
            return
        }
        seekingTwin = true
        let view = web
        let token = loadGeneration
        let page = view.url
        view.callAsyncJavaScript(Reader.twin, arguments: [:], in: nil, in: Web.world) { [weak self, weak view] result in
            guard let self, let view, self.loadGeneration == token, self.built === view, self.seekingTwin else { return }
            self.seekingTwin = false
            // Gone somewhere else while the twin was on its way: it belongs
            // to a page that isn't there any more, and so does the guess.
            guard view.url == page else { return }
            guard let found = try? result.get() as? [String: Any],
                  let text = found["text"] as? String,
                  let address = (found["url"] as? String).flatMap(URL.init(string:)) else {
                self.guess(done)
                return
            }
            let twin = Markdown.page(text, base: address)
            guard !twin.html.isEmpty else {
                self.guess(done)
                return
            }
            let from = (found["from"] as? String).map { $0.isEmpty ? "markdown" : "\($0) · markdown" } ?? "markdown"
            let arguments: [String: Any] = [
                "html": twin.html,
                "title": twin.title ?? found["title"] as? String ?? "",
                "from": from,
                "sheet": Reader.sheet,
            ].merging(Reader.worn) { own, _ in own }
            view.callAsyncJavaScript(Reader.show, arguments: arguments, in: nil, in: Web.world) { [weak self, weak view] result in
                let worked = (try? result.get()) as? String == "read"
                if worked { self?.reader = true }
                done(worked)
                if worked, let view, Diagrams.wanted(twin.html) { Diagrams.draw(in: view) }
            }
        }
    }

    /// The page's own article, worked out from the page (see Reader.script).
    private func guess(_ done: @escaping (Bool) -> Void) {
        let arguments = Reader.worn.merging(["sheet": Reader.sheet]) { _, own in own }
        web.callAsyncJavaScript(Reader.script, arguments: arguments, in: nil, in: .page) { [weak self] result in
            let worked = (try? result.get()) as? String == "read"
            if worked { self?.reader = true }
            done(worked)
        }
    }

    /// The site's icon, for tabs set to wear one. From the cache the moment
    /// the tab has an address, and from the page a moment after it loads.
    @Published var icon: NSImage?

    /// The letter a pinned tab is reduced to, and what a tab shows in place of
    /// an icon it doesn't have yet.
    var monogram: String {
        if let page { return String(page.title.prefix(1)) }
        // A file on this Mac has no host: its name's first letter.
        if let address, address.isFileURL {
            let name = address.lastPathComponent.trimmingCharacters(in: CharacterSet(charactersIn: "/."))
            return name.first.map { String($0).uppercased() } ?? "•"
        }
        let host = address?.host()?.replacingOccurrences(of: "www.", with: "") ?? ""
        return host.first.map { String($0).uppercased() } ?? "•"
    }

    func adoptIcon() {
        // Set only when it is another picture: each setting draws this tab's
        // row again, and an icon arriving for a site sets it on every tab of
        // that site in every window.
        //
        // `worn`, not `cached`: with nothing kept for this look, the page's
        // own icon from the other look stays on rather than its letter.
        let new = page.map(\.glyph) ?? declared ?? Favicons.shared.worn(for: address, shy: shy, account: account)
        if icon !== new { icon = new }
    }

    /// Whose icons this tab wears: the account it is signed in to.
    var account: String? { Favicons.account(of: store) }

    /// The icon this tab's own page showed this run, for which page, look
    /// and store, and whether the page drew it itself after loading. The one
    /// kept for a page is the last that any tab on it showed, and a mailbox
    /// draws its unread count into its icon: with Gmail pinned in several
    /// profiles, each one's count went to them all (#1234). A tab wears its
    /// own page's while it is on that page.
    private var ownIcon: (site: String, page: String, dark: Bool, store: ObjectIdentifier, drew: Bool, image: NSImage)?
    /// How many times its page was asked for its icon: an answer that comes
    /// after a later question is out of date.
    var iconAsks = 0

    func declare(_ image: NSImage, site: String, page: String, dark: Bool, drew: Bool = false) {
        // The answer may come after the tab has gone to another page.
        ownIcon = (site, page, dark, ObjectIdentifier(store), drew, image)
    }

    /// Whether the tab is on the page its own icon came from, signed in as
    /// it was then.
    private var ownIconHolds: Bool {
        guard let own = ownIcon, let address, own.store == ObjectIdentifier(store) else { return false }
        return Favicons.site(address) == own.site && Favicons.page(address) == own.page
    }

    /// `ownIcon`, while the tab is still on the page that declared it, in
    /// the look it was declared in.
    var declared: NSImage? {
        guard ownIconHolds, let own = ownIcon, own.dark == Favicons.dark else { return nil }
        return own.image
    }

    /// Whether that page drew its icon itself, in either look.
    var drew: Bool { ownIconHolds && ownIcon?.drew == true }

    /// True while the caret is in something on the page that takes typing.
    @Published var typing = false
    /// True while the page has taken over the screen: from the moment
    /// WebKit has the page in its own full-screen window until it starts
    /// giving it back (see the fullscreenState watch in `build`), so the
    /// window's chrome steps aside and comes back while that window covers
    /// ours, and the page comes home once, at its own size.
    @Published var immersed = false {
        didSet { if immersed != oldValue { immersion.send(immersed) } }
    }
    /// `immersed`, once it has changed: $immersed speaks before the value
    /// is set, and what the window works out from it has to see the new one.
    let immersion = PassthroughSubject<Bool, Never>()

    /// True while this tab's page is out in the little window.
    @Published var floating = false

    /// With Same tabs in every window, this tab's page is live in another
    /// window and on screen there (PageHandover.swift): its window shows a card
    /// in the page's place, over the page's last picture, rather than
    /// loading a second copy. Woken here, the card goes.
    @Published var elsewhere: Elsewhere?

    struct Elsewhere: Equatable {
        /// The page as the other window last showed it, once pictured.
        var picture: NSImage?
    }

    /// A sideways swipe in progress, for the disc that shows it. Kept apart
    /// from the rest of the tab, as the meter is: it changes with every event
    /// of the swipe, and only the disc has any use for it.
    let pulling = Pulling()
    var pull: Pull? {
        get { pulling.pull }
        set { pulling.pull = newValue }
    }

    /// What going back from the first page does, for a tab where it does
    /// anything (see PageView.leave).
    var leave: (() -> Void)? {
        didSet { built?.leave = leave }
    }

    /// What a site opens at until you zoom it yourself: Settings › General ›
    /// Page zoom. Read from the file, not from the one object the window holds.
    static var defaultZoom: CGFloat {
        CGFloat(Store.settings.object(forKey: "pageZoom") as? Double ?? 1)
    }

    /// Remembered for the site, not for the tab: setting a paper's type to
    /// 125% once should be the last time you think about it. A site at the
    /// size every site starts at keeps nothing, and follows that size.
    func rememberZoom() {
        guard let host = address?.host(), !shy else { return }
        if abs(zoom - Tab.defaultZoom) < 0.01 {
            Store.settings.removeObject(forKey: "zoom." + host)
        } else {
            Store.settings.set(Double(zoom), forKey: "zoom." + host)
        }
    }

    func applyRememberedZoom() {
        guard let host = address?.host() else { return }
        let kept = (Store.settings.object(forKey: "zoom." + host) as? Double).map { CGFloat($0) }
            ?? Tab.defaultZoom
        guard abs(kept - web.pageZoom) > 0.004 else { return }
        web.pageZoom = kept
        zoom = kept
    }

    /// How much bigger the page is being drawn. Not a magnifying glass over
    /// the rendered page — the page is laid out again at this size, so text
    /// stays as sharp at 200% as it was at 100%.
    @Published private(set) var zoom: CGFloat = 1

    var onZoom: ((Tab, CGFloat) -> Void)?
    /// The page went up or down by this much under your hand, or by itself:
    /// never as the page beside it in a split took it along (see
    /// Browser.scrollTogether).
    var onScrollBy: ((Tab, Double) -> Void)?
    /// Where the page last said it was scrolled to; nil until this
    /// document's first word.
    private var lastScroll: Double?
    /// In a pair with Scroll Together on (Browser.splits): its page says
    /// where it is as it scrolls, as it does for the reading fill, and
    /// otherwise keeps quiet (ScrollRelay.script).
    var scrollsTogether = false {
        didSet {
            guard scrollsTogether != oldValue else { return }
            built?.evaluateInSearch(ScrollRelay.listen(together: scrollsTogether))
        }
    }
    /// The resolved address under the pointer, or nil when it leaves a link.
    var onLink: ((Tab, String?) -> Void)?
    /// The page took the keys (see PageView.onKeys).
    var onKeys: ((Tab) -> Void)?

    /// True while something on the page is making noise, so the row can say
    /// which tab it is coming from.
    @Published var noisy = false
    /// When this page's sound last stopped, or last started: a player left
    /// paused in the middle of a track waits longer to sleep (see
    /// Browser.leftLongEnough). Dropped with the document.
    var lastHeard: Date?
    /// A video of the page's own document is playing, as the page last
    /// said (see MediaKeys.watch). Sound or none: a muted one counts.
    var playingVideo = false
    /// Paused from the player at the foot of the sidebar, to be played again
    /// from there (see Player.swift).
    @Published var stilled = false
    /// WebKit's media suspension, put on by the player's pause for what a
    /// script can't reach, and lifted by its play or `handPause` (Player.swift).
    private var suspended = false
    /// A video of its page is in macOS's picture in picture, as WebKit says
    /// (Browser): the system's window has the pause, and the player no row.
    var inPictureInPicture = false
    /// What its page says it plays, for the player's row (PlayerTrack.swift).
    let track = PlayerTrack()
    /// Darkened by Search, as its page last said (see Dusk.swift).
    @Published var dusked = false
    /// What the page measured: true, dark by itself; nil, not yet measured.
    var duskNative: Bool?
    /// The page is a feed, XML or JSON that Lun draws, as it said (see
    /// DataPages.swift): it has light and dark colours of its own, nothing
    /// for Reading Mode or a translation, and is saved as the file it is.
    var showsData: DataPages.Kind?
    /// What the document on its way is to be drawn as, from its answer until
    /// the tab goes somewhere else (see Browser's decidePolicyFor).
    var drawsData: DataPages.Start?
    /// The page's frames that asked whether it is darkened, to be told
    /// when that changes. Let go of with the page (see Browser's
    /// decidePolicyFor).
    var duskFrames: [WKFrameInfo] = []
    /// Silenced by hand from its speaker or its menu, or by its site
    /// (MutedSites.swift): the page plays on and is not heard. WebKit keeps
    /// the mute on the view from one page to the next, so it is set on a view
    /// built new before that view begins loading the tab's page (see build()).
    @Published private(set) var sound = TabSound() {
        didSet { if sound.muted != oldValue.muted { tellSound() } }
    }
    var muted: Bool { sound.muted }
    /// The part of it the session keeps.
    var mutedByHand: Bool {
        get { sound.byHand }
        set { sound.byHand = newValue }
    }
    /// Where its page is allowed to go and hasn't arrived.
    private var headed: URL?
    /// The site whose page opened this tab: a blank window that page writes
    /// into is as quiet as the site is.
    var openerSite: String?
    /// Its view has been muted at some time (see soundArrived).
    private var silenced = false
    /// An extension is recording from this tab's page (see RecordingIndicator).
    @Published var recording = false
    /// A coding agent is working in this tab now (AgentControl): a dot on
    /// its icon's corner, gone once it moves on, goes idle or disconnects.
    @Published var agentWorking = false

    /// Not `web`: a tab asleep is muted without being woken, and hears of
    /// it when its page is built again.
    func toggleMute() { sound.press() }

    private func tellSound() {
        guard let built else { return }
        silenced = true
        Muter.set(muted, on: built)
    }

    /// Its site's mute, by the page it is on and the one it is going to.
    func settleSound() {
        guard !MutedSites.all.isEmpty || sound.site != nil || sound.letIn != nil else { return }
        func site(_ url: URL?) -> String? {
            MutedSites.site(of: url) ?? (["", "about:blank"].contains(url?.absoluteString ?? "") ? openerSite : nil)
        }
        var now = sound
        now.at(built == nil ? nil : site(committed), goingTo: site(headed ?? address), muted: MutedSites.all)
        if now != sound { sound = now }
    }

    /// Its page may go to `url`: asked at every step of a redirect too, and
    /// before WebKit gives the next site a process of its own, which starts
    /// as muted as the view is then.
    func heading(to url: URL?) {
        headed = url
        settleSound()
    }

    /// The new page is in. The view is told again, changed or not: Back can
    /// bring in a page kept in a process of its own, as muted as it was when
    /// it was left.
    private func soundArrived() {
        headed = nil
        settleSound()
        if silenced { tellSound() }
    }

    /// A load that ended with no page, a file or a link stopped, leaves the
    /// tab where it was. A turn later: a page given up for the next one says
    /// the same, just before that begins.
    private func soundStayed() {
        guard headed != nil, built?.isLoading != true else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.headed != nil, self.built?.isLoading != true else { return }
            self.headed = nil
            self.settleSound()
        }
    }

    /// What the page hands back when you point at something and click it.
    var onPick: ((Tab, Veil) -> Void)?
    /// What the page hands back when you drag it instead: moved or resized.
    var onShape: ((Tab, Veil) -> Void)?
    /// The page has a sign-in on it; the page has just sent one.
    var onSignIn: ((Tab) -> Void)?
    /// The caret has entered or left one of the sign-in boxes; where the box
    /// is, in the web view's points, or nil when it has left. Then whether
    /// it goes with a password, and whether it is a first step's name box,
    /// which takes the name alone.
    /// Then whether it is a box for a verification code.
    /// Last, what else the box takes that Search can fill (Fill), if not a
    /// sign-in.
    var onField: ((Tab, CGRect?, Bool, Bool, Bool, Bool, Fill?) -> Void)?
    /// What is typed in the sign-in name box the caret is in, as the page
    /// last said; empty in any other box, a password's above all. The list
    /// under the box keeps the accounts whose name starts with it. In
    /// memory only.
    private(set) var fieldTyped = ""
    /// A box that takes something other than a sign-in.
    enum Fill: Equatable {
        /// A new password: one made up for it (StrongPassword).
        case generate(NewPasswordBox)
        /// A detail on your own card in Contacts (MeCard): its kind, as
        /// autocomplete names it ("email", "postal-code"…), and the page's
        /// number for the box, which a pick has to find the caret still in.
        case contact(String, box: Int)
        /// A payment card's box (CardRelay.core): its kind ("cc-number",
        /// "cc-exp"…) and the page's number for it.
        case card(String, box: Int)
    }
    /// The site the sign-in was sent from — not the one it landed on —
    /// then the name and the password, and whether that page came over
    /// plain http.
    var onCredentials: ((Tab, String, String, String, Bool) -> Void)?
    var onPickEnd: ((Tab) -> Void)?
    var onPickTrouble: ((Tab, String) -> Void)?
    /// Right-click landed on an image. WebKit's own menu offers to copy or
    /// download it and then, on at least some sites, does neither — see
    /// ImageMenu.swift for why this is built rather than patched.
    var onImageMenu: ((Tab, URL) -> Void)?
    /// WebKit's Copy Image or Download Image, or Add Image to Photos beside
    /// them, chosen over a picture that is also a link: done as the image
    /// menu does them.
    var onImageItem: ((Tab, URL, ImageAction) -> Void)?
    /// The picture menu's items, in place of WebKit's menu over a picture
    /// that is no link (PictureMenu).
    var onPictureItems: ((Tab, URL) -> [NSMenuItem])?
    /// Where the last image right-clicked came from (see ImageMenu.swift).
    var imageFrame: WKFrameInfo? { images.frame }
    var searchName: (() -> String?)?
    var onSearch: ((Tab, String) -> Void)?
    /// Go to a selected address, from the page's right-click menu.
    var onGoTo: ((Tab, URL) -> Void)?
    /// "Add to Search" was pressed on the Chrome Web Store page this tab shows.
    var onStoreAdd: ((Tab) -> Void)?
    /// The middle button was let go over a link. The browser opens it in a
    /// tab of its own beside this one, without leaving the page you are on.
    /// ⌘-click on a link the page would have kept for itself: the same,
    /// in front when ⇧ was held too (see MiddleRelay).
    var onMiddleClick: ((Tab, URL, Bool) -> Void)?
    /// A page of its history swiped to with ⌘ held, to open in a new tab
    /// (in front with ⇧).
    var onOpenStep: ((Tab, URL, Bool) -> Void)?
    /// A page on this Mac's link to another file, clicked: here, or in a
    /// tab of its own for target="_blank" (see MiddleRelay).
    var onFileLink: ((Tab, URL, Bool) -> Void)?
    /// Sent where this tab's view can't go: from an extension's page to the
    /// web or another extension, or from the web to an extension's page.
    /// WebKit keeps each kind of view to its own pages, so the tab has to be
    /// swapped for one built for the address (see Browser.replace).
    var onCross: ((Tab, URL) -> Void)?
    /// The extension whose store page has its own "Add to Search" button in
    /// place — so the bar at the bottom of the window doesn't offer it twice.
    @Published var storePlaced: String?

    private let relay = ScrollRelay()
    private let veils_ = VeilRelay()
    private let forms = FormRelay()
    private let cardRelay = CardRelay()
    private let images = ImageRelay()
    private let media = MediaKeys()
    /// The frames below the page's own that have played something, latest
    /// last: where an embedded player's video is (Browser.picture).
    var playedFrames: [WKFrameInfo] { media.frames }

    /// Whatever is in macOS's picture in picture back into the page, from
    /// the page itself or a frame below it (NativePiP.off).
    func pictureOff() {
        guard let web = built else { return }
        web.evaluateInSearch(NativePiP.off)
        for frame in playedFrames { web.evaluateJavaScript(NativePiP.off, in: frame, in: Web.world) }
    }

    /// Counting down once the page's sound stops, to give the media keys
    /// back (see MediaKeys.swift). One at most.
    private var quiet: Timer?
    /// For the bench.
    var hushing: Bool { quiet != nil }
    /// Its hidden page kept running at full pace (keepPace): while it plays,
    /// and for `paceGrace` after.
    private(set) var pacing = false
    private var paceLeft: Timer?
    /// The scheduling a hidden page had before keepPace took it over.
    private var paceKept: WKPreferences.InactiveSchedulingPolicy?
    private let shop = StoreRelay()
    private let iconChanges = IconRelay()
    private let middles = MiddleRelay()
    private let dusk = DuskRelay()
    private let data = DataRelay()
    private let meetPiP = MeetPiPRelay()
    /// Google Meet's own little window (MeetPiP.swift): the page gave
    /// mediaSession the handler Chrome calls on a tab switch; it asked for
    /// its window just now; and when Search's tab switch asked for one.
    var meetPiPArmed = false
    var meetPiPAsk: (at: TimeInterval, width: Double, height: Double)?
    var meetPiPAuto: TimeInterval?
    var popupGesture = PopupGesture()
    /// Where this page may go on to, just after a press on a framed player
    /// brought it here (PopUnders.swift).
    var playerTrip: PlayerTrip?
    /// Windows this page asked for and was refused, newest last, a few at
    /// most: the quiet sign beside its title offers them (BlockedPopups.swift).
    /// Gone with the page.
    @Published var blockedPopups: [BlockedPopup] = []
    /// A private tab's own Always Allow: only for as long as the tab, never
    /// written anywhere, as its Keep This Site Awake.
    var popupSites: Set<String> = []
    /// A private tab's own Always allow to open an app (AppSites.swift):
    /// only for as long as the tab, never written anywhere.
    var appSites: [String: Set<String>] = [:]
    /// Translate Page (Translate.swift): what the sign beside the title
    /// shows, the run while there is one, the frames that said they're
    /// there, a private tab's own Always Translate, and the page a tab put
    /// to sleep translated was on. All in memory, gone with the tab.
    @Published var translation: TranslationMark?
    var translator: PageTranslator?
    var translateFrames: [WKFrameInfo] = []
    var translateLanguages: Set<String> = []
    var translateOnWake: (url: URL, to: String)?
    private let translateRelay = TranslateRelay()
    private let passkeyRelay = PasskeyRelay()
    private let hovered = HoveredLink()
    private let ears = AudioWatch()
    /// Whether the page is using the camera, the microphone or the screen
    /// (StageView.onCall), kept current by `callWatch`.
    private(set) var onCall = false
    /// The camera and the microphone the page holds, each live, paused or
    /// not in use: what the tab's marks show (CaptureSign), kept current by
    /// `callWatch` with `onCall`.
    @Published private(set) var capture = Capture() {
        didSet {
            if capture.any != (callHold != nil) { callHold = capture.any ? Calls.shared.hold() : nil }
        }
    }
    /// Kept while the page has either (Calls.swift).
    private var callHold: Calls.Hold?
    private var callWatch: CallWatch?

    struct Capture: Equatable {
        var camera: WKMediaCaptureState = .none
        var microphone: WKMediaCaptureState = .none
        var any: Bool { camera != .none || microphone != .none }
    }

    /// The camera paused, or live again: the page keeps it, its picture
    /// black meanwhile, as a call's own camera button does. Only a camera
    /// the tab shows.
    ///
    /// A pause holds until it is undone from the tab: the page asking for
    /// the camera or the microphone again waits meanwhile (holdWhilePaused),
    /// and never has a live frame or sound. It goes with the document, as
    /// the page's tracks do.
    func pauseCamera(_ paused: Bool) {
        guard let built, built.cameraCaptureState != .none || capture.camera != .none else { return }
        cameraPaused = paused
        if built.cameraCaptureState != .none { built.setCameraCaptureState(paused ? .muted : .active) {} }
        if !paused { resumed() }
    }

    /// The microphone paused, or live again, the same way.
    func pauseMicrophone(_ paused: Bool) {
        guard let built, built.microphoneCaptureState != .none || capture.microphone != .none else { return }
        microphonePaused = paused
        if built.microphoneCaptureState != .none { built.setMicrophoneCaptureState(paused ? .muted : .active) {} }
        if !paused { resumed() }
    }

    /// The marks, with what WebKit has rather than what it was just asked
    /// for: `capture` calls a device paused a moment before it is.
    var devices: Capture {
        guard let built else { return Capture() }
        return Capture(camera: built.cameraCaptureState == .none ? capture.camera : built.cameraCaptureState,
                       microphone: built.microphoneCaptureState == .none ? capture.microphone : built.microphoneCaptureState)
    }

    /// Paused from its floating window, or asked for by the page while paused,
    /// and not come back to since.
    var pausedAway = false

    /// What to say as it is come back to with something still paused. The
    /// call's own buttons know nothing of it, and a pinned square has no
    /// room for the marks.
    func pausedLine() -> String? {
        guard pausedAway else { return nil }
        pausedAway = false
        switch (capture.microphone == .muted, capture.camera == .muted) {
        case (true, true): return "Microphone and camera are paused. Right-click the tab to resume them"
        case (true, false): return "Microphone is paused. Right-click the tab to resume it"
        case (false, true): return "Camera is paused. Right-click the tab to resume it"
        case (false, false): return nil
        }
    }

    /// Paused from the tab, and not resumed there yet.
    private var cameraPaused = false
    private var microphonePaused = false
    /// What the page asked for meanwhile: asked again once nothing is
    /// paused, or refused when the page goes.
    private var waiting: [(again: () -> Void, drop: () -> Void)] = []

    /// The page asking for the camera or the microphone (the same again, or
    /// either after stopping what it had) while either is paused from the
    /// tab: held until both are resumed there. WebKit's yes makes every
    /// device of the page live again at once, the paused ones included, so
    /// muting them after would let the page have them live meanwhile.
    func holdWhilePaused(again: @escaping () -> Void, drop: @escaping () -> Void) -> Bool {
        guard cameraPaused || microphonePaused else { return false }
        waiting.append((again, drop))
        showCapture()
        return true
    }

    private func resumed() {
        if !cameraPaused, !microphonePaused, !waiting.isEmpty {
            let asked = waiting
            waiting = []
            asked.forEach { $0.again() }
        }
        showCapture()
    }

    private func dropWaiting() {
        let asked = waiting
        waiting = []
        asked.forEach { $0.drop() }
    }

    private func showCapture() {
        guard let built else { return }
        let held = keepPaused(built)
        if capture != held { capture = held }
    }

    /// The marks: WebKit's states, with what is paused from the tab kept
    /// paused. A paused device live again by some other way is muted again
    /// at once; one the page waits for shows paused, to be resumed.
    private func keepPaused(_ web: WKWebView) -> Capture {
        var held = Capture(camera: web.cameraCaptureState, microphone: web.microphoneCaptureState)
        if cameraPaused, held.camera == .active {
            web.setCameraCaptureState(.muted) {}
            held.camera = .muted
        }
        if microphonePaused, held.microphone == .active {
            web.setMicrophoneCaptureState(.muted) {}
            held.microphone = .muted
        }
        if !waiting.isEmpty {
            if cameraPaused, held.camera == .none { held.camera = .muted }
            if microphonePaused, held.microphone == .none { held.microphone = .muted }
        }
        return held
    }

    /// Held while on a call (settleCall), so App Nap leaves the page be.
    private var callActivity: NSObjectProtocol?
    /// Occlusion detection turned off for a call (settleCall), so only what
    /// was turned off is turned back on.
    private var pausedOcclusion = false

    // Private exceptions belong only to this tab, never its session record.
    @Published var awakeSites: Set<String> = []

    var awakeHost: String? {
        guard let address, ["http", "https"].contains(address.scheme?.lowercased()) else { return nil }
        return address.host()?.lowercased()
    }

    /// A tab that keeps nothing: its own cookies, no history, no place in the
    /// session. Signed in as nobody, and forgotten when it goes.
    let shy: Bool

    /// The account last filled here from Apple's Passwords app, so sending
    /// it isn't offered a second place in Search's keychain. A keyed hash of
    /// the password, never the password.
    var appleFill: AppleFill?
    /// The password last made up for this page (StrongPassword), so the one
    /// it sends is known for it. A keyed hash, never the password.
    var madePassword: MadePassword?

    /// A tab a script opened through the bench, beside yours. Signed in as
    /// you, so it sees what you see — but never selected for you, never in
    /// the session or the history, and gone when the script is done.
    let bench: Bool

    /// A bench tab a coding agent opened (AgentControl): marked as its own
    /// in the row, and kept to the web.
    var agent = false
    /// An agent's page signed in as you (open_tab with live): in your
    /// space's store rather than one of its own, so none of the tools that
    /// read or write a page's storage, or run its own script, reach it.
    var asYou = false
    /// The space an agent's page is in: whose sign-ins a live one has, and
    /// where its card is (AgentStatus).
    var agentSpace: UUID?

    /// The tab whose page opened this one, when a script did. Sign-in flows
    /// hand you back to it when they are done.
    var opener: Tab.ID?
    /// The link it was opened for, if it was (LeftoverTabs.swift).
    var errand = Errand()

    /// The pin ⌘T was pressed on to make this tab, for closing it to go
    /// back to (see Browser.close). Kept while the window is, not in the
    /// session.
    var overPin: Tab.ID?

    /// A window a page opened at a size of its own, or without a toolbar:
    /// a pop-up, not a link. It is named by its site, never by its title — a
    /// page that opens one can call it anything, "Sign in with Google" over
    /// somebody else's address included.
    var popup = false

    /// One letter, when the tab has been pinned. A pinned tab keeps its place
    /// at the head of the row and gives up its title for that letter — which
    /// is all you need for the five or six pages you keep open all day.
    @Published var pin: String? {
        didSet {
            if pin == nil, oldValue != nil { letGo = Date() }
            if (pin == nil) != (oldValue == nil) { Tab.membership &+= 1 }
        }
    }
    /// Counts every change of any tab's group or of whether it is a pin:
    /// what the row worked out by group stays good until it moves
    /// (Browser.grouped).
    static var membership: UInt64 = 0
    /// For a pin, the page it was pinned at: a double-click on it goes back
    /// there (Browser.goHome).
    var home: URL?
    /// For a pin, which of the pins it is, in every window (see Pins.swift).
    var pinID: UUID?
    /// For a pin, the title it is kept with in pins.json (PinDef.title), and
    /// what its row says at rest on its pinned page: the page's title when
    /// it was pinned, or the name a pin renamed in Arc or Zen was brought in
    /// with. Never the title of wherever the pin wandered since: written
    /// from that, a name brought in was lost the first time the pin was
    /// browsed in, and ⌘W with Pins go back home left the host in its
    /// place, the row saying 127.0.0.1 or mail.google.com (idea 937).
    var pinTitle: String?
    /// For a pin, one every space shows (see Pins.shared). Set when the row
    /// is built; pins.json, not the session, says which pins these are.
    var everywhere = false
    /// For a pin, the site a link from it was just peeked at, and when: the
    /// page's own script sending the pin there after all is turned away
    /// (see Browser.peek).
    var peeked: (site: String, at: Date)?
    /// For a pin, kept as a row under the squares rather than as a square:
    /// Arc's pinned list, below its favourites. Still a pin in every other
    /// way: put down by ⌘W, the same in every window, never in a group.
    /// Drawn as a square while Settings › Tabs › Pinned rows is off, or
    /// with the tabs across the top.
    @Published var listed = false
    /// For a pinned row, the folder among the rows that holds it (see
    /// PinFolders.swift). Set when the row is built, from pins.json.
    var pinFolder: UUID?

    /// For an open tab that isn't a pin, which of the open tabs it is, in
    /// every window, while Settings › Tabs › Same tabs in every window is on
    /// (see Twins.swift). Each window holds its own tab for it, as for a pin.
    var twinID: UUID?

    /// The group that holds this ordinary tab in the sidebar.
    @Published var groupID: UUID? {
        didSet {
            if groupID == nil, oldValue != nil { letGo = Date() }
            if groupID != oldValue { Tab.membership &+= 1 }
        }
    }

    /// A name you gave it, in place of whatever the page calls itself. It
    /// stays through navigation: a tab you named is a tab you are keeping for
    /// a job, not for a page.
    ///
    /// Pinned, grouped and named are the three ways of keeping a tab when
    /// tabs close themselves (see Closing.swift). A tab let go from any of
    /// them starts its time from then (letGo), not from whenever it was
    /// last left.
    @Published var name: String? {
        didSet { if name == nil, oldValue != nil { letGo = Date() } }
    }

    /// When you last looked at it. The summon lists pages by this, because
    /// what you were just reading is what you are most likely to want back.
    /// Written into the session, so a tab's time away counts across quits.
    private(set) var touched = Date()
    /// What the window it is in listens to in it (Browser.listen(to:)): it
    /// goes with the tab.
    var listeners = Set<AnyCancellable>()
    /// Whether `touched` says a look at all: a tab made this run and never
    /// looked at has only the time it was made there (see FolderPeek).
    private(set) var looked = false
    /// The document a look for sleep last found something typed in and not
    /// sent (Browser.sleep). A page is only asked as it is about to be let
    /// go, so this is what the tab's menu has to say why it stayed awake.
    var typedIn: UInt64?
    /// Whether that look was at the page the tab still shows.
    var holdsTyped: Bool { built != nil && typedIn == documentGeneration }
    /// The same, for the document whose sessionStorage a look for sleep
    /// could not get kept (KeptSession): it would have been lost.
    var unkeptIn: UInt64?
    var holdsUnkept: Bool { built != nil && unkeptIn == documentGeneration }
    /// When it was last let go of: unpinned, taken out of its group, its
    /// name taken away. Kept apart from `touched`, which says when you last
    /// looked, for ⌃Tab and for where ⌘W on a pin lands; letting go of a
    /// tab isn't looking at it. In the session too (see Closing.swift).
    var letGo: Date?
    /// Since when a tab that closes itself counts as left: the later of the
    /// last look and the last letting go.
    var leftSince: Date { max(touched, letGo ?? .distantPast) }

    /// What was typed into this blank tab's field and not sent, kept while
    /// another tab is in front: the field is one for every tab. Only ever in
    /// memory, and gone once the tab goes somewhere or closes.
    var draft = ""

    /// Set on a tab brought back from the last session and not yet opened. It
    /// has a name and an address in the row, and costs nothing until you go to
    /// it — which is the difference between a browser that starts in half a
    /// second with twenty tabs and one that doesn't.
    private(set) var pending: URL?

    /// For a tab put to sleep for not being looked at: the page's own history
    /// — the back list, the page, where it was scrolled to — handed to the
    /// view built to wake it, so it opens exactly where this one was left.
    private var memory: Any?

    /// What that history leaves out: the page's sessionStorage (KeptSession)
    /// and its place where WebKit doesn't put it back (KeptPlace). Set
    /// and dropped with `memory`, but for a wake: these stay until the woken
    /// page has arrived. On the tab, not in a list of every sleeping tab's:
    /// another window's tab going to sleep once took this one's with it.
    var sleepingSession: KeptSession.Kept?
    var sleepingPlace: String?

    /// The tab goes somewhere of its own: nothing of the page it slept on
    /// comes back.
    private func forgetSleep() {
        memory = nil
        sleepingSession = nil
        sleepingPlace = nil
    }

    /// The same, for a tab about to close: what ⇧⌘T hands back, so the tab
    /// comes back with Back and Forward and its place on the page, not as
    /// its address typed in again (see Browser.Ghost). Nothing while a page
    /// is still arriving, as `rehome` has it: the state then still holds the
    /// page being left, and the tab would come back there. Nor where no page
    /// ever came: a state with nothing in it wakes as a white page that asks
    /// for nothing, where its address is asked for again.
    var keepsake: Any? {
        guard let built else { return memory }
        return built.isLoading || unloaded || built.backForwardList.currentItem == nil ? nil : built.interactionState
    }
    /// The last picture of that page, compressed, for the moment it wakes:
    /// in a file, so the hundreds a long run leaves cost Lun none of its
    /// memory (KeptPicture).
    private var picture: KeptPicture?
    /// Whether there is one, without reading it: asked for every card the
    /// tab switcher draws.
    var hasKeptPicture: Bool { picture != nil }
    /// The picture itself, for the bench.
    var keptPicture: Data? { picture?.bytes }
    /// That picture, over the stage while the page is rebuilt underneath it:
    /// coming back to a tab that slept starts from what you left, not white.
    @Published private(set) var cover: NSImage?

    private var watch: [NSKeyValueObservation] = []

    /// A tab that has never been anywhere shows the address field instead of a
    /// page. It still owns a web view — built now, warm by the time it's needed.
    var isBlank: Bool { address == nil && page == nil }
    /// On the deep ground (PageGround): one of Lun's own pages, or blank.
    var liesDeep: Bool { page != nil || isBlank }
    /// A tab with a web page — loaded, on its way or asleep — as opposed to
    /// an empty one or one of Search's own pages.
    var isWeb: Bool { address != nil }

    // MARK: - Search's own pages (see InternalPages.swift)

    /// Settings, History and the rest, shown in this tab in place of a web
    /// page. Never with a web view behind it.
    @Published private(set) var page: InternalPage? {
        didSet { if page != nil { tint.clear() } }
    }
    /// The pages Back and Forward go to, between Search's own pages.
    private var trail: [InternalPage] = []
    private var ahead: [InternalPage] = []
    /// The page this tab left for the web: Back from the first web page
    /// comes back to it, as Back from a link in chrome://history does.
    private var behind: InternalPage?

    /// What the field shows for this tab, and what is copied.
    var shownURL: URL? { page?.url ?? address }

    /// Go to one of Search's own pages. `stepping`: whether the page it
    /// leaves is one Back comes back to — not for another section of the
    /// same page, which only moves the address.
    func show(_ next: InternalPage, stepping: Bool = true) {
        if let page, page != next, stepping, page.kind != next.kind {
            trail.append(page)
            ahead = []
        }
        // A web page in this tab is let go of: these pages have no web view
        // behind them, and a tab with both would have two things to go back to.
        if address != nil || built != nil {
            discard()
            address = nil
            committed = nil
            held = nil
            pending = nil
            forgetSleep()
            picture = nil
            cover = nil
            failure = nil
            loading = false
            reader = false
            behind = nil
            trail = []
            ahead = []
        }
        draft = ""
        page = next
        title = next.title
        adoptIcon()
        steps()
    }

    /// Back and Forward as this tab has them now.
    private func steps() {
        let back = page != nil ? !trail.isEmpty : (built?.canGoBack ?? false) || behind != nil || (failedAt != nil && committed != nil)
        let forward = page != nil ? !ahead.isEmpty : built?.canGoForward ?? false
        canGoBack = back
        canGoForward = forward
    }

    /// The title if the page has offered one, the address until it does. A tab
    /// that says nothing at all for the first second of every load is a tab you
    /// can't find your way back to.
    var label: String {
        if let name, !name.isEmpty { return name }
        if let page { return page.title }
        if atPinnedPage, let pinTitle, !pinTitle.isEmpty { return pinTitle }
        if popup, let host = address?.host(), !host.isEmpty {
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        if !title.isEmpty { return title }
        if let address { return Address.pretty(address) }
        return "New Tab"
    }

    init(shy: Bool = false, bench: Bool = false, configuration: WKWebViewConfiguration? = nil) {
        self.shy = shy
        self.bench = bench
        let configuration = configuration ?? Web.configuration(shy: shy)
        made = configuration
        store = configuration.websiteDataStore
        if Store.testing { Tab.live.add(self) }
    }

    /// A tab of space `space` whose configuration is made only when its
    /// page is: one brought back from the last session, most of which are
    /// never opened before the next quit.
    init(space: UUID) {
        shy = false
        bench = false
        store = Spaces.store(for: space)
        if Store.testing { Tab.live.add(self) }
    }

    /// Every tab still in memory, on a test run, for the bench's `alive`
    /// (Tests/memory_close.py): a tab closed and still counted here is
    /// held by something, and so may be its page.
    static let live = NSHashTable<Tab>.weakObjects()

    private func build() -> PageView {
        // Here rather than in Web.configuration: a tab's configuration is
        // made with the tab, often long before its page, and a site or an
        // extension can hand over one of its own.
        FrameRate.apply(to: configuration.preferences)
        ClickIDs.apply(to: configuration.preferences, shy: shy)
        // Made at the size pages last had in a window, not at none: WebKit's
        // PDF viewer fits the pages to the width it first lays them out at
        // and keeps that scale, so a PDF opened in a tab behind stayed a thin
        // strip (#1560).
        let web = PageView(frame: NSRect(origin: .zero, size: PageView.lastSize), configuration: configuration)
        // The trackpad pinch is WebKit's own: it magnifies what is on screen
        // and lets you move around inside it, the way pinching does everywhere
        // else on a Mac. ⌘+ and ⌘- are the other thing — they lay the page out
        // again at a bigger size — and both are worth having.
        web.allowsMagnification = true
        // WebKit's own two-finger swipe stays off. It drags the page across
        // the window with a picture of the last one behind it; ours is in
        // PageView, and it moves a disc, and the page a few points.
        web.allowsBackForwardNavigationGestures = false
        Swipe.calm(web)
        web.onPull = { [weak self] pull in self?.pull = pull }
        web.onOpenStep = { [weak self] url, front in if let self { self.onOpenStep?(self, url, front) } }
        web.leave = leave
        web.wheelZoom.tab = self
        web.pullToRefresh.tab = self
        web.onTouch = { [weak self] in
            self?.errand.used = true
            self?.uncover()
        }
        web.onMenuClosed = { [weak self] in self?.popupGesture.menuClosed() }
        web.onKeys = { [weak self] in if let self { self.onKeys?(self) } }
        web.searchName = { [weak self] in self?.searchName?() }
        web.translating = { [weak self] in self.map { $0.translator != nil && $0.translation?.failed != true } ?? false }
        web.onTranslate = { [weak self] in self?.toggleTranslation() }
        web.onImage = { [weak self] url, action in
            guard let self else { return }
            self.onImageItem?(self, url, action)
        }
        web.pictureItems = { [weak self] url in
            guard let self else { return [] }
            return self.onPictureItems?(self, url) ?? []
        }
        web.agentItems = { [weak self] in
            guard let self else { return [] }
            return AgentPicks.shared.items(for: self)
        }
        web.onSearch = { [weak self] text in
            guard let self else { return }
            self.onSearch?(self, text)
        }
        web.onGoTo = { [weak self] url in if let self { self.onGoTo?(self, url) } }
        web.onSeen = { [weak self] in self?.tint.refresh(self?.built) }
        web.onLook = { [weak self] in self?.tint.changesSoon(self?.built) }
        web.onFirstFrame = { [weak self] in
            self?.tint.changed(self?.built)
            // A tab waking from sleep: this view is the page coming back.
            // WebKit puts a page back where it was scrolled to as it first
            // lays it out, which is ahead of this, so nothing moves under the
            // picture of the old page once it goes. It goes when the page has
            // faded in under it, not as that starts: both would be part
            // see-through, and the window's ground would show between them.
            // The half second after the commit (see Browser.didCommit) is
            // for a page that never says.
            self?.uncover(after: Motion.duration(.reveal))
        }
        web.holdForFirstFrame()
        if web.unpainted { web.hearth = HearthKeeper(web, of: self) }
        // Pages follow the appearance of the window they are drawn in, and the
        // window follows Settings › Appearance — so a site that honours
        // prefers-color-scheme goes dark with the frame, and not otherwise.
        // Safari's Develop menu can reach it, and so can the page's own
        // Inspect Element — a configuration handed over by an opener included.
        Web.inspectable(web)
        Web.pages.add(web)
        NativePiP.allow(web.configuration.preferences)
        web.navigationDelegate = delegate
        web.uiDelegate = uiDelegate(delegate)
        if #available(macOS 15.4, *) { ExtensionCapture.shared.watchScreen(web) }
        callWatch?.stop()
        callWatch = CallWatch(web) { [weak self, weak web] in
            guard let self, let web, web === self.built else { return }
            self.settleCall()
            let held = self.keepPaused(web)
            if self.capture != held { self.capture = held }
        }
        if !shy { PageNotifications.provide(web) }

        // Each name is cleared before being claimed — registering one twice is
        // a hard crash rather than an error. A tab opened by a link gets a
        // controller of its own (Browser's createWebViewWith), never its
        // opener's.
        let controller = web.configuration.userContentController
        Web.release(controller)
        controller.add(relay, contentWorld: Web.world, name: ScrollRelay.name)
        controller.add(veils_, contentWorld: Web.world, name: VeilRelay.name)
        controller.add(images, contentWorld: Web.world, name: ImageRelay.name)
        controller.add(SelectionRelay.shared, contentWorld: Web.world, name: SelectionRelay.name)
        controller.add(media, contentWorld: Web.world, name: MediaKeys.name)
        controller.add(shop, contentWorld: Web.world, name: StoreRelay.name)
        controller.add(iconChanges, contentWorld: Web.world, name: IconRelay.name)
        controller.add(forms, contentWorld: Web.world, name: FormRelay.name)
        controller.add(cardRelay, contentWorld: Web.world, name: CardRelay.name)
        controller.add(PageDrafts.shared, contentWorld: Web.world, name: PageDrafts.name)
        controller.addScriptMessageHandler(passkeyRelay, contentWorld: Web.world, name: PasskeyRelay.name)
        if LateCopy.helps { controller.addScriptMessageHandler(LateCopy.shared, contentWorld: Web.world, name: LateCopy.name) }
        hovered.tab = self
        controller.add(hovered, contentWorld: .defaultClient, name: HoveredLink.name)
        controller.add(middles, contentWorld: Web.world, name: MiddleRelay.name)
        controller.add(dusk, contentWorld: Web.world, name: DuskRelay.name)
        controller.add(data, contentWorld: Web.world, name: DataRelay.name)
        controller.add(translateRelay, contentWorld: Web.world, name: TranslateRelay.name)
        meetPiP.tab = self
        controller.add(meetPiP, contentWorld: Web.world, name: MeetPiPRelay.name)
        track.tab = self
        controller.add(track, contentWorld: Web.world, name: PlayerTrack.name)
        controller.addScriptMessageHandler(Autoconsent.shared, contentWorld: Autoconsent.world, name: Autoconsent.name)
        PopupGestureRelay.install(on: controller)
        Shield.shared.protect(controller)
        built = web
        // Set before loadAndVerify gives this view a page: a tab restored or
        // woken muted must not make its first sound while that page boots.
        if muted { tellSound() }
        arm(hiding: veils)

        watch = [
            web.observe(\.title, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    self?.title = self?.built?.title ?? ""
                    // Its full-screen window keeps its name (FullScreenTitle.swift).
                    if let page = self?.built, page.fullscreenState == .inFullscreen { FullScreenTitle.follow(page) }
                }
            },
            web.observe(\.url, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    guard let self, let fresh = self.built?.url else { return }
                    // about:blank is never a destination. Putting a pinned tab
                    // to sleep loads it deliberately to make WebKit give the
                    // page back — and letting that overwrite the address is how
                    // a pinned tab lost the only thing that could bring it
                    // back, and vanished from the session altogether.
                    guard fresh.absoluteString != "about:blank" else { return }
                    // Nor is another app's own link, where a server sent the
                    // tab on: no page comes of it, and brought back with it
                    // for its address, the tab stayed white.
                    guard Web.shows(scheme: fresh.scheme) else { return }
                    if self.held != nil {
                        if fresh == self.heldOver { return }
                        self.held = nil
                    }
                    // WebKit going back to the page underneath a failed load
                    // is not a move: the tab keeps saying where it failed.
                    // Anything else — a new load, the page's own pushState —
                    // is, and the failed address goes.
                    if self.failedAt != nil {
                        if fresh == self.committed { return }
                        self.failedAt = nil
                    }
                    // By site, port included: localhost:3000 to localhost:5173
                    // is another project, with another icon. Another path on
                    // the same host may be another app, with one of its own.
                    let moved = Favicons.site(fresh) != self.address.flatMap(Favicons.site)
                        || fresh.path() != self.address?.path()
                    self.address = fresh
                    // Within the same origin — history.pushState, a fragment —
                    // the page on screen is the one at the new address.
                    if let now = self.committed, now.scheme == fresh.scheme, now.host() == fresh.host(), now.port == fresh.port {
                        self.committed = fresh
                    }
                    if moved { self.adoptIcon() }
                    // The page's own pushState: another view of the same
                    // document, which no load will say has come.
                    if moved, self.built?.isLoading == false { self.tint.changesSoon(self.built) }
                    // A darkened page that moved to another address of its
                    // own is watched again for a while (see Dusk.swift).
                    if self.dusked, !moved { self.built?.evaluateInSearch("window.__officeDusk && window.__officeDusk.again()") }
                }
            },
            web.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let page = self.built { page.arrive { $0.loading(page.isLoading) } }
                    self.missedStop = false
                    self.sayLoading()
                    self.soundStayed()
                }
            },
            web.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.steps() }
            },
            web.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.steps() }
            },
            // A page's full screen, as WebKit has it. In once its own window
            // has the page (a placeholder is left in ours, so the chrome going
            // away resizes nothing the page sees); back as soon as it starts
            // to give it back, while that window still covers ours: the
            // chrome is then in place before the page returns, and the page
            // is laid out once, at the size it had, where WebKit's animation
            // lands it. The page's own fullscreenchange (Forms.swift) comes
            // after each and changes nothing.
            web.observe(\.fullscreenState, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    guard let self, let state = self.built?.fullscreenState else { return }
                    let on = state == .enteringFullscreen || state == .inFullscreen
                    if self.immersed != on { self.immersed = on }
                    // Kept on this desktop, if asked for (FullScreenInPlace):
                    // said now, before WebKit shows its window.
                    if state == .enteringFullscreen, let page = self.built { FullScreenInPlace.entering(page) }
                    // WebKit's full-screen window named, for screen-share pickers.
                    if state == .inFullscreen, let page = self.built { FullScreenTitle.follow(page) }
                    // Home behind another tab: its stage puts it away.
                    if state == .notInFullscreen { self.built?.superview?.needsLayout = true }
                }
            },
        ]

        relay.tab = self
        veils_.tab = self
        forms.tab = self
        cardRelay.tab = self
        images.tab = self
        media.tab = self
        shop.tab = self
        iconChanges.tab = self
        middles.tab = self
        dusk.tab = self
        data.tab = self
        translateRelay.tab = self
        ears.watch(web) { [weak self] on in self?.heard(on) }
        return web
    }

    /// Between two fifths and three times, which is as far as a page is worth
    /// pushing in either direction. A PDF goes as far as WebKit's own bar
    /// over it does, a fifth to six times: there the zoom is the PDF's scale,
    /// where 1 is the paper's actual size, and on a wide window three times
    /// that left the page not much wider than the window (idea 749).
    func magnify(to value: CGFloat) {
        let pdf = showsPDF
        let wanted = pdf ? min(Tab.pdfZooms.upperBound, max(Tab.pdfZooms.lowerBound, value)) : min(3, max(0.4, value))
        guard abs(wanted - web.pageZoom) > 0.004 else { return }
        web.smartZoom.stop()
        web.pageZoom = wanted
        zoom = wanted
        // A PDF's scale says nothing about the size its site's pages are
        // read at: kept for the site, 400% of a paper would open its
        // pages at 300%.
        if !pdf { rememberZoom() }
        onZoom?(self, wanted)
    }

    /// WebKit's own limits for a PDF's scale (UnifiedPDFPlugin's minimum and
    /// maximum zoom), which its bar's − and + stop at.
    static let pdfZooms: ClosedRange<CGFloat> = 0.2...6

    /// `showsPDF`, as of the page's last load: what the stage puts the
    /// PDF's pages beside (PDFPages.swift). Published, where `showsPDF`
    /// is only asked.
    @Published private(set) var showingPDF = false

    /// Once a page has come in.
    func notePDF() {
        let now = showsPDF
        if showingPDF != now { showingPDF = now }
        built?.pullToRefresh.offer()
    }

    /// Whether the page is a PDF that WebKit draws itself (PageView.showsPDF).
    var showsPDF: Bool { built?.showsPDF ?? false }

    func magnify(by factor: CGFloat) { magnify(to: web.pageZoom * factor) }

    /// ⌘0 undoes both kinds of zoom at once — whichever one you reached for —
    /// back to the size every site starts at.
    func resetZoom() {
        // A PDF back to its actual size, as the PDF's own Actual Size does.
        magnify(to: showsPDF ? 1 : Tab.defaultZoom)
        guard web.magnification != 1 else { return }
        web.smartZoom.stop()
        web.magnification = 1
        onZoom?(self, 1)
    }

    // MARK: - taking things off the page

    /// What gets injected into the *next* document: the scroll reporter, the
    /// pointing mode, and this site's stylesheet of things you have hidden. The
    /// stylesheet goes in before the document has a body, so nothing is ever
    /// seen arriving and then leaving again.
    /// `to`: where the next document comes from, when that isn't the page up
    /// now (a navigation just decided). Dark pages hand that one site's
    /// answer over, and nothing at all to a page that isn't to be darkened.
    func arm(hiding css: String, to url: URL? = nil) {
        veils = css
        guard let controller = contentController else { return }
        var scripts: [WKUserScript] = []
        func add(_ source: String, _ time: WKUserScriptInjectionTime, mainFrameOnly: Bool, in world: WKContentWorld,
                 on hosts: [String] = [], line: UInt = #line) {
            scripts.append(Armed.script(source, time, mainFrameOnly: mainFrameOnly, in: world, on: hosts, line: line))
        }
        // Only a feed, XML or JSON (see DataPages.swift). First of all, so
        // that Dusk's finds the page has its own dark colours, and the rest
        // find the page as it is drawn.
        if let drawsData {
            add(DataPages.script(drawsData), .atDocumentStart, mainFrameOnly: true, in: Web.world)
            add(DataPages.end, .atDocumentEnd, mainFrameOnly: true, in: Web.world)
        }
        // First, in every frame: what the scripts below may see of a closed
        // shadow root (OwnWorlds). Nothing before macOS 27.
        if OwnWorlds.closedRoots {
            add(OwnWorlds.guarding, .atDocumentStart, mainFrameOnly: false, in: Web.world)
        }
        add(PopupGestureRelay.script, .atDocumentStart, mainFrameOnly: false, in: Web.world)
        add(ScrollRelay.script, .atDocumentEnd, mainFrameOnly: true, in: Web.world)
        // At the start, so its pageshow runs ahead of the page's own
        // (see KeptScroll.swift).
        add(KeptScroll.script, .atDocumentStart, mainFrameOnly: true, in: Web.world)
        add(Veiling.picker, .atDocumentStart, mainFrameOnly: true, in: Web.world)
        add(PageDrafts.script, .atDocumentStart, mainFrameOnly: false, in: Web.world)
        // Every frame: one that loaded while hidden takes the page's zoom
        // once shown (see FrameZoom.swift).
        add(FrameZoom.script, .atDocumentStart, mainFrameOnly: false, in: Web.world)
        // Every frame: one of the page's own origin offers its sign-in's
        // boxes the page's accounts; any other returns at once (see the
        // script's first lines).
        add(FormRelay.script, .atDocumentEnd, mainFrameOnly: false, in: Web.world)
        // The form script looks at boxes for your card only with Fill in
        // your contact details on.
        if FormRelay.contacts || FormRelay.cards {
            add(FormRelay.contactsOn, .atDocumentStart, mainFrameOnly: true, in: Web.world)
        }
        // Cards and addresses saved in Lun: the form script looks at
        // boxes for a card, and a payment frame of another origin runs its
        // own small script (CardRelay). Nothing of it with that off.
        if FormRelay.cards {
            add(CardRelay.cardsOn, .atDocumentStart, mainFrameOnly: false, in: Web.world)
            add(CardRelay.frameScript, .atDocumentEnd, mainFrameOnly: false, in: Web.world)
        }
        add(IconRelay.script, .atDocumentEnd, mainFrameOnly: true, in: Web.world)
        if AutoScroll.on {
            add(AutoScroll.script, .atDocumentEnd, mainFrameOnly: true, in: Web.world)
        }
        // Every frame: an embedded video takes its keys in its own document.
        if VideoKeys.on {
            add(VideoKeys.script, .atDocumentStart, mainFrameOnly: false, in: Web.world)
        }
        // Every frame: a swipe over an embedded map is the map's, and only the
        // map's own document can say so.
        add(Swipe.watch, .atDocumentStart, mainFrameOnly: false, in: Web.world)
        if #available(macOS 15.4, *),
           extensionOwner.contexts.values.contains(where: { $0.hasPermission(.contextMenus) }) {
            add(ImageRelay.keepMenu, .atDocumentStart, mainFrameOnly: false, in: Web.world)
        }
        add(ImageRelay.watch, .atDocumentStart, mainFrameOnly: false, in: Web.world)
        // Every frame: Go to a selected address (GoToSelection.swift) needs
        // the selection as the menu opens, not as its item is chosen.
        add(SelectionRelay.watch, .atDocumentStart, mainFrameOnly: false, in: Web.world)
        // The element under a right-click of yours, for Send to Agent and
        // Watch This….
        add(AgentPicks.watch, .atDocumentStart, mainFrameOnly: true, in: Web.world)
        // Every frame, in Search's world: a paused video gives the media keys
        // back (see MediaKeys.swift).
        add(MediaKeys.watch, .atDocumentStart, mainFrameOnly: false, in: Web.world)
        // Every frame, where the float looks: a video WebKit paused as the
        // page went out of sight still floats (see Isolate.watch), an
        // embedded player's too (Browser.picture).
        add(Isolate.watch, .atDocumentStart, mainFrameOnly: false, in: Web.world)
        // The store's "Add to Search" only where Search can add extensions.
        // Before macOS 15.4 it was drawn all the same, and pressing it did
        // nothing at all; Settings › Extensions says what they need instead.
        if #available(macOS 15.4, *) {
            add(StoreRelay.script, .atDocumentEnd, mainFrameOnly: true, in: Web.world)
        }
        // Only while Settings says so: off, pages get nothing at all.
        if HoveredLink.on {
            add(HoveredLink.script, .atDocumentStart, mainFrameOnly: false, in: .defaultClient)
        }
        // Only with Refuse cookie banners on: off, pages get nothing at all.
        // Every frame, in a world of its own (see Autoconsent.swift).
        if Autoconsent.on, let consent = Autoconsent.script {
            scripts.append(consent)
        }
        // The main frame only: a middle-click on a link inside an ad iframe is
        // that frame's own business, and its link is not this tab's to open.
        add(MiddleRelay.watch, .atDocumentStart, mainFrameOnly: true, in: Web.world)
        // Every frame, in the page's own world and ahead of its scripts: a
        // live player's speed nudges go through it (see LiveRate.swift).
        add(LiveRate.script, .atDocumentStart, mainFrameOnly: false, in: .page)
        // Pages that wait for their fonts don't wait for the whole page too
        // (see EarlyFonts.swift).
        add(EarlyFonts.script, .atDocumentStart, mainFrameOnly: false, in: .page)
        // The Return that picks a word in an input method isn't a page's
        // "send" (see CompositionReturn.swift).
        add(CompositionReturn.script, .atDocumentStart, mainFrameOnly: false, in: .page)
        // Every frame, only where this Mac's WebKit turns down a page that
        // copies a moment after the click (see LateCopy.swift).
        if LateCopy.old { add(LateCopy.asOld, .atDocumentStart, mainFrameOnly: false, in: .page) }
        if LateCopy.helps {
            add(LateCopy.page, .atDocumentStart, mainFrameOnly: false, in: .page)
            add(LateCopy.bridge, .atDocumentStart, mainFrameOnly: false, in: Web.world)
        }
        // Only on Meet, with Settings › Videos › Google Meet's own mini
        // window on: Chrome's little window for a call (see MeetPiP.swift).
        if MeetPiP.applies(url ?? pageAddress) {
            add(MeetPiP.page, .atDocumentStart, mainFrameOnly: true, in: .page)
            add(MeetPiP.bridge, .atDocumentStart, mainFrameOnly: true, in: Web.world)
        }
        // Only with the player in the sidebar on: a page's own Next and
        // Previous, for its row's buttons (see PlayerTrack.swift).
        if Shared.prefs.showsPlayer {
            add(PlayerTrack.page, .atDocumentStart, mainFrameOnly: true, in: .page)
        }
        // Only on a site that asks for Chrome before anything else, such as
        // Superhuman Mail: Chrome's name there (see ChromeOnlySites.swift).
        if ChromeOnlySites.applies(url ?? pageAddress) {
            add(ChromeOnlySites.page, .atDocumentStart, mainFrameOnly: true, in: .page)
        }
        // Only in a Google Docs document's editor: Chrome's name, for its
        // paste without formatting (see DocsPaste.swift).
        if DocsPaste.applies(url ?? pageAddress) {
            add(DocsPaste.page, .atDocumentStart, mainFrameOnly: true, in: .page)
        }
        // Only on an https site in Developer Mode with Reach Servers on This
        // Mac turned on: its calls to http on this Mac go to Lun's own
        // scheme (see LocalServers.swift). The top page only.
        if LocalServers.applies(url ?? pageAddress, shy: shy) {
            add(LocalServers.page, .atDocumentStart, mainFrameOnly: true, in: .page)
        }
        // Every frame: a page an extension lists reaches it as
        // chrome.runtime, made in the page's own world for the extensions
        // matched in Search's (see ExtensionExternal.swift).
        if #available(macOS 15.4, *), let listed = ExtensionExternal.matcher(for: extensionOwner) {
            add(ExtensionExternal.page, .atDocumentStart, mainFrameOnly: false, in: .page)
            add(listed, .atDocumentStart, mainFrameOnly: false, in: Web.world)
        }
        // Every frame, in the page's own world and ahead of its scripts,
        // wherever extensions' content scripts run: a script one of them
        // puts in the page is told its own address there (see
        // ExtensionPageScript.addresses).
        if #available(macOS 15.4, *), carriesExtensions {
            add(ExtensionPageScript.addresses, .atDocumentStart, mainFrameOnly: false, in: .page)
        }
        // Passkeys stand in the page's own world — they replace the page's
        // functions — and reach Search through a bridge in Search's, off or on:
        // an extension's page script can carry the patch either way (see
        // Passkeys.swift and ExtensionShims.passkeys).
        if !FormRelay.passkeysOffered {
            // A security key still works with passkeys off: Search's handling
            // goes first, and the off patch hands it only what a key answers.
            if Passkeys.securityKeysPossible {
                add(PasskeyRelay.keysOnly, .atDocumentStart, mainFrameOnly: false, in: .page)
            }
            add(FormRelay.withoutPasskeys, .atDocumentStart, mainFrameOnly: false, in: .page)
        } else {
            add(PasskeyRelay.page, .atDocumentStart, mainFrameOnly: false, in: .page)
        }
        add(PasskeyRelay.bridge, .atDocumentStart, mainFrameOnly: false, in: Web.world)
        // Every frame but the top, only while Translate Page is switched on:
        // a frame of another site says it's there, to be translated too.
        if PageTranslator.enabled {
            add(PageTranslator.announce, .atDocumentEnd, mainFrameOnly: false, in: Web.world)
        }
        // Only while it is on and not paused: otherwise pages get nothing
        // (see Dusk.swift). Before the document, so a site known to be light
        // is never seen white. Every frame: a frame darkens its own document,
        // led by its page.
        if let dusk = Dusk.shared.script(for: Dusk.host(of: url ?? pageAddress)) {
            add(dusk, .atDocumentStart, mainFrameOnly: false, in: Web.world)
        }
        // YouTube's ads, while Shield is on for the site this tab is on
        // (see YouTubeAds.swift). Every frame of YouTube's, on any site;
        // another frame never sees them.
        scripts += YouTubeAds.scripts(for: Dusk.host(of: url ?? pageAddress))
        // A YouTube video that stands still after an ad, Shield or not.
        if YouTubePlayback.needed { add(YouTubePlayback.script(hosts: YouTubeAds.hostsThisRun), .atDocumentStart, mainFrameOnly: false, in: .page, on: YouTubeAds.hostsThisRun) }
        if !css.isEmpty {
            add(Veiling.style(css), .atDocumentStart, mainFrameOnly: true, in: Web.world)
        }
        // Your own style for this site, the same way and in the same place:
        // only with the setting on, and only a site you wrote one for (see
        // SiteStyles.swift).
        if let style = SiteStyles.shared.css(on: SiteStyles.host(of: url ?? pageAddress)) {
            add(SiteStyles.script(style), .atDocumentStart, mainFrameOnly: true, in: Web.world)
        }
        // Its colour, from the document's start (BoostColours.swift).
        if let colour = BoostColours.script(SiteStyles.shared.tint(on: SiteStyles.host(of: url ?? pageAddress))) {
            add(colour, .atDocumentStart, mainFrameOnly: true, in: Web.world)
        }
        // Your own page scripts from Store.folder/Scripts (UserScripts.swift):
        // off by default, never in private tabs or an agent's tab, isolated
        // from Web.world.
        if !agent {
            scripts += UserScripts.shared.scripts(for: url ?? pageAddress, shy: shy)
        }
        // A woken page's sessionStorage, back before its scripts, where
        // WebKit doesn't take it back itself (KeptSession).
        // Not through `add`: Armed keeps the last script each line asked
        // for, and up to 512 KB of a page's storage stayed there after the
        // page had it back, and after its tab had closed.
        if let kept = KeptSession.script(for: self) {
            scripts.append(WKUserScript(source: kept, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Web.world))
        }
        // Its place, in a part of the page that scrolls by itself or on a
        // page that draws its list late (KeptPlace).
        if let place = KeptPlace.script(for: self) {
            scripts.append(WKUserScript(source: place, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Web.world))
        }
        // Only while a developer tools package has a tool open on this tab
        // (DevToolsPackages.swift).
        scripts += DevToolsPackages.scripts(for: self)
        // Only while Lighthouse loads an agent's headless page (AgentAudits).
        if agent { scripts += AgentAudits.scripts(for: self) }
        // The same scripts as the document before's, the usual case, are
        // left where they are: taken out and put back, every one was sent to
        // the page's process again on every link followed.
        guard !controller.userScripts.elementsEqual(scripts, by: ===) else { return }
        controller.removeAllUserScripts()
        scripts.forEach(controller.addUserScript)
    }

    /// The next document's scripts again, as they now stand.
    func rearm() { arm(hiding: veils) }

    /// The same stylesheet, for the page that is already up.
    func applyVeils(_ css: String) {
        built?.evaluateInSearch(Veiling.style(css))
    }

    /// Whether what `selector` names is still on screen once the stylesheet
    /// is worn: the page can keep a thing there with its own
    /// `style="… !important"`, and "Hidden" was said of it all the same
    /// (#1270). Asked after `applyVeils`, which the page runs first. Nothing
    /// matching is not "still there".
    func stillShows(_ selector: String, then: @escaping (Bool) -> Void) {
        guard let built else { return then(false) }
        built.callInSearch("""
            try {
              var el = document.querySelector(selector);
              return !!el && getComputedStyle(el).display !== 'none';
            } catch (e) { return false; }
            """, arguments: ["selector": selector]) { shows in then(shows as? Bool ?? false) }
    }

    /// `shaping`: a drag moves or resizes what is outlined, a click still
    /// hides it (Settings › Browsing › Pages).
    func startPicking(shaping: Bool = false) {
        web.evaluateInSearch("window.__officeVeil && window.__officeVeil.on(\(shaping))")
    }
    func stopPicking() { web.evaluateInSearch("window.__officeVeil && window.__officeVeil.off()") }

    func foundSignIn() { onSignIn?(self) }

    /// From the page, in CSS pixels; passed on in points. Page zoom is the
    /// only scale between the two that matters here.
    /// `passwords`: a box of a sign-in with a password, not one only for
    /// passkeys. `name`: the name box of a sign-in that asks for the
    /// password on the next page.
    /// The host of the frame the sign-in box with the caret is in, when it
    /// isn't the page itself: an offer is only made from the page's own site
    /// (ApplePasswordsOffer). Set before `fieldFocused` by FormRelay.
    var fieldFrameHost: String?

    /// A sign-in frame of another origin on the page's own site has the
    /// caret in a sign-in box (FormRelay.sameSite): a pick fills that frame,
    /// and the page's own "no box here", about the frame's element, isn't
    /// heard.
    private(set) var signInFrame: WKFrameInfo?
    var signInFrameFocused: Bool { signInFrame != nil }

    func signInFrameLeft() {
        guard signInFrame != nil else { return }
        signInFrame = nil
        fieldFrameHost = nil
    }

    /// The sign-in frame's word about the box with the caret: where it is in
    /// the frame, or nothing once the caret has left it.
    func signInFrameFocus(_ frame: WKFrameInfo, body: [String: Any]) {
        guard let inner = body["rect"] as? [String: Double],
              let x = inner["x"], let y = inner["y"], let w = inner["w"], let h = inner["h"]
        else {
            guard signInFrame != nil else { return }
            signInFrameLeft()
            fieldFocused(nil)
            return
        }
        cardFrameLeft()
        fieldFrame = nil
        signInFrame = frame
        let origin = frame.securityOrigin
        let passwords = body["passwords"] as? Bool ?? true, name = body["name"] as? Bool ?? false
        let wide = body["wide"] as? Bool ?? true, code = body["code"] as? Bool ?? false
        let typed = body["typed"] as? String ?? ""
        // Where the frame sits on the page, asked of the page: a frame of
        // another origin can't see it.
        built?.evaluateInSearch("window.__officeForms && window.__officeForms.frameBox()") { [weak self] at in
            MainActor.assumeIsolated {
                guard let self, let place = at as? [String: Double], let held = self.signInFrame,
                      held.securityOrigin.host == origin.host, held.securityOrigin.port == origin.port
                else { return }
                self.fieldFrameHost = origin.host
                self.fieldFocused(CGRect(x: x + (place["x"] ?? 0), y: y + (place["y"] ?? 0), width: w, height: h),
                                  passwords: passwords, name: name, wide: wide, code: code, typed: typed)
            }
        }
    }

    // MARK: cards (Cards.swift)

    /// The frame the card box with the caret is in: the page's own (nil
    /// frame info means the page) or a payment frame CardRelay let through.
    /// A pick fills that frame and no other.
    var fieldFrame: WKFrameInfo?
    /// A payment frame of another origin has the caret in a card box: the
    /// page's own "no box here", about the frame's element, isn't heard.
    private(set) var cardFrameFocused = false
    /// Payment frames that had the caret in a card box, newest last: asked
    /// for the card typed in when the page sends its form (cardSent).
    private var cardFrames: [WKFrameInfo] = []
    /// A card typed into the page (or a payment frame) and sent: the site,
    /// then the card's details by kind. Browser offers to save it.
    var onCardSent: ((Tab, String, [String: String]) -> Void)?

    func cardFrameLeft() { cardFrameFocused = false }

    /// A payment frame's word about its card box (CardRelay): where it is in
    /// the frame, or nil once the caret has left it.
    func cardFrameFocus(_ frame: WKFrameInfo, body: [String: Any]) {
        let origin = frame.securityOrigin
        let gate = CardGate.Frame(scheme: origin.protocol, host: origin.host, port: origin.port)
        guard FormRelay.cards,
              CardGate.offers(page: pageAddress, privateTab: shy, agent: agent, frame: gate,
                              extra: Store.testing ? CardGate.testPaymentOrigins : [], site: Vault.registrable)
        else { return }
        guard let inner = body["rect"] as? [String: Double], let kind = body["card"] as? String,
              let x = inner["x"], let y = inner["y"], let w = inner["w"], let h = inner["h"]
        else {
            guard cardFrameFocused else { return }
            cardFrameFocused = false
            fieldFrame = nil
            fieldFocused(nil)
            return
        }
        cardFrameFocused = true
        signInFrameLeft()
        // The same frame, told by its origin and address (a message brings a
        // new WKFrameInfo each time).
        let same: (WKFrameInfo) -> Bool = { $0.securityOrigin.host == origin.host && $0.securityOrigin.port == origin.port
            && $0.securityOrigin.protocol == origin.protocol && $0.request.url == frame.request.url }
        cardFrames = Array((cardFrames.filter { !same($0) } + [frame]).suffix(4))
        let box = body["box"] as? Int ?? 0
        // Where the frame sits on the page, asked of the page: a frame of
        // another origin can't see it.
        built?.evaluateInSearch("window.__officeForms && window.__officeForms.frameBox()") { [weak self] at in
            MainActor.assumeIsolated {
                guard let self, self.cardFrameFocused else { return }
                let place = at as? [String: Double]
                self.fieldFrameHost = origin.host
                self.fieldFrame = frame
                self.fieldFocused(CGRect(x: x + (place?["x"] ?? 0), y: y + (place?["y"] ?? 0), width: w, height: h),
                                  passwords: false, wide: false, fill: .card(kind, box: box))
            }
        }
    }

    /// A form went out. `card`: what the page's own boxes held, or nil, and
    /// then the payment frames that had a card box are asked (in their own
    /// frame, Lun's world) for theirs. Each answer is the frame's alone:
    /// a number from one frame of one origin goes with an expiry from
    /// another frame of that same origin only.
    func cardSent(_ card: [String: Any]?) {
        guard FormRelay.cards, !shy, !agent, let page = pageAddress, let host = page.host()?.lowercased() else { return }
        func strings(_ any: [String: Any]?) -> [String: String] {
            (any ?? [:]).compactMapValues { $0 as? String }.filter { $0.key == "number" || $0.key.hasPrefix("cc-") }
        }
        let own = strings(card)
        if own["number"] != nil {
            onCardSent?(self, host, own)
            return
        }
        guard let built else { return }
        let frames = cardFrames
        var found: [String: [String: String]] = [:]
        var waiting = frames.count
        guard waiting > 0 else { return }
        for frame in frames {
            let origin = frame.securityOrigin
            let key = CardGate.origin(scheme: origin.protocol, host: origin.host, port: origin.port)
            built.callAsyncJavaScript("""
                if (location.origin !== origin) return null;
                var c = window.__searchCards;
                return c && c.found ? c.found() : null;
                """, arguments: ["origin": key], in: frame, in: Web.world) { [weak self] result in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let got = try? result.get() as? [String: Any] {
                        found[key, default: [:]].merge(strings(got)) { mine, _ in mine }
                    }
                    waiting -= 1
                    guard waiting == 0, self.pageAddress.flatMap(Tab.origin(of:)) == Tab.origin(of: page) else { return }
                    if let whole = found.values.first(where: { $0["number"] != nil }) {
                        self.onCardSent?(self, host, whole)
                    }
                }
            }
        }
    }

    /// The kinds of card box the form of the box the list hung from has,
    /// asked of `frame` (nil: the page) still on `origin`.
    func cardKinds(box: Int?, frame: WKFrameInfo?, origin: String, done: @escaping ([String]) -> Void) {
        guard let built else { done([]); return }
        built.callAsyncJavaScript("""
            if (location.origin !== origin) return [];
            var c = window.__searchCards;
            return c ? c.kinds(box) : [];
            """, arguments: ["origin": origin, "box": box.map { $0 as Any } ?? NSNull()], in: frame, in: Web.world) { result in
            done(((try? result.get()) as? [String]) ?? [])
        }
    }

    /// A card's details into the form of the box the list hung from, in
    /// `frame` (nil: the page), only if it is still on `origin`. `done`
    /// hears how many boxes took one (0 or less: none).
    func fillCard(_ values: [String: String], box: Int?, frame: WKFrameInfo?, origin: String, flash: Bool,
                  done: @escaping (Int) -> Void) {
        guard let built else { done(-1); return }
        let tint: Any = flash ? MeCard.tint : NSNull()
        built.callAsyncJavaScript("""
            if (location.origin !== origin) return -1;
            var c = window.__searchCards;
            return c ? c.fill(values, box, tint) : -1;
            """, arguments: ["origin": origin, "values": values, "box": box.map { $0 as Any } ?? NSNull(), "tint": tint],
            in: frame, in: Web.world) { result in
            done(((try? result.get()) as? Int) ?? -1)
        }
    }

    /// `wide`: clearly a sign-in's box, so accounts kept for the site's
    /// other hosts (its registrable domain) may come; otherwise only this
    /// host's own.
    /// `code`: a box for a verification code, which takes nothing of a
    /// sign-in's.
    /// `typed`: what a sign-in's name box holds so far, never a password
    /// box's (`fieldTyped`).
    func fieldFocused(_ rect: CGRect?, passwords: Bool = true, name: Bool = false, wide: Bool = true, code: Bool = false,
                      typed: String = "", fill: Fill? = nil) {
        fieldTyped = rect == nil ? "" : String(typed.prefix(256))
        guard let rect else {
            onField?(self, nil, false, false, false, false, nil)
            return
        }
        let zoom = built?.pageZoom ?? 1
        onField?(self, CGRect(
            x: rect.minX * zoom, y: rect.minY * zoom,
            width: rect.width * zoom, height: rect.height * zoom
        ), passwords, name, wide, code, fill)
    }

    /// The name a sign-in that asks for it first was just sent, for the
    /// page after it: that one asks for the password alone, with no box
    /// for the name, and a password saved without its name is half a
    /// login. In memory only — never written down — for this tab alone,
    /// a few minutes, and only for the same site: a private tab's name
    /// never reaches another tab, and another site never sees it.
    private var named: (site: String, user: String, at: Date)?

    func gaveName(_ user: String) {
        guard !user.isEmpty, user.count <= 256,
              let host = pageAddress?.host()?.lowercased()
        else { return }
        named = (Vault.registrable(host), user, Date())
    }

    /// The name sent on the step before, if it was this site's and recent.
    func givenName() -> String? {
        guard let named, Date().timeIntervalSince(named.at) < 300,
              let host = pageAddress?.host()?.lowercased(),
              Vault.registrable(host) == named.site
        else { return nil }
        return named.user
    }

    /// A name and password the page has just sent — held, not yet offered.
    /// Whether the sign-in worked is only known afterwards: a page that
    /// comes back without a password box took it, one that still has the
    /// box refused it, and only the first is worth remembering.
    private var sent: (host: String, user: String, password: String, clear: Bool, at: Date, origin: String?)?

    /// The origin the login handed to `onCredentials` was sent from.
    var sentOrigin: String?

    func sentSignIn(user: String, password: String) {
        // The host now, while the page is still the sign-in page: a moment
        // later it may be somewhere else entirely, and that is not where
        // the password belongs.
        guard let host = pageAddress?.host()?.lowercased() else { return }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        // A password page with no name on it: the name is the one the step
        // before was sent with.
        let user = user.isEmpty ? givenName() ?? "" : user
        sent = (bare, user, password, pageAddress?.scheme?.lowercased() == "http", Date(),
                pageAddress.flatMap(Self.origin(of:)))
        noteMadeSent()
    }

    /// The made-up password went out: held on to again if it was said no to
    /// after an earlier try.
    private func noteMadeSent() {
        guard let sent, let origin = sent.origin, let owner = delegate as? Browser,
              madePassword?.matches(origin: origin, password: sent.password) == true else { return }
        owner.madePasswords.hold(sent.password, user: sent.user, origin: origin, host: sent.host, tab: self, browser: owner, box: nil)
        owner.madePasswords.sent(sent.password, user: sent.user, origin: origin, tab: self)
    }

    /// One was just put in the page, which may have sent it before this
    /// side heard it was in.
    func madeFilled() { noteMadeSent() }

    /// Saved or said no to: the try it was sent with asks nothing more.
    /// Saved, it is a login like any other from here on: one that Apple
    /// Passwords took is known as filled in from there. Said no to and sent
    /// once more, it is held again (noteMadeSent).
    func madeAnswered(_ made: HeldPassword.Kept, saved: Bool, inApple user: String?) {
        if sent?.password == made.password { sent = nil }
        guard saved, madePassword?.matches(origin: made.origin, password: made.password) == true else { return }
        madePassword = nil
        guard let user else { return }
        appleFill = AppleFill(host: made.host, user: user, password: made.password)
    }

    /// A form of this page's on its way out, as the browser is asked
    /// whether it may go. The page still has its boxes filled in, so what
    /// is in them is read now (see `sent` in Forms.swift) and held like
    /// any other sign-in, to be offered only if the next page takes it.
    func formSent() {
        built?.evaluateInSearch("window.__officeForms && window.__officeForms.sent && window.__officeForms.sent()")
    }

    /// The page has moved on — a new document has loaded, or the sign-in
    /// fields have gone. If a password went out recently and there is no
    /// longer a box for it, that is a sign-in that took.
    ///
    /// A new document is judged at once. Fields that a page removed by
    /// itself are given a moment first: a sign-in built into the page closes
    /// its form the instant you press the button and puts it back if the
    /// server says no — and offering in between is offering a password that
    /// may be wrong.
    func settleSignIn(navigated: Bool = true) {
        // A made-up password never seen going out, and its box gone with
        // the page before: asked about, unsure.
        if navigated, madePassword != nil {
            built?.evaluateInSearch("!!(window.__officeForms && window.__officeForms.madeStays())") { [weak self] stays in
                MainActor.assumeIsolated {
                    guard let self, (stays as? Bool) != true else { return }
                    (self.delegate as? Browser)?.madePasswords.left(self, unsentOnly: true)
                }
            }
        }
        guard let sent else { return }
        // A slow site's answer about a made-up password is still worth having.
        guard Date().timeIntervalSince(sent.at) < 45
            || madePassword?.matches(origin: sent.origin, password: sent.password) == true else {
            self.sent = nil
            return
        }
        guard navigated else {
            let stamp = sent.at
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                // Only if nothing newer went out in the meantime.
                guard let self, self.sent?.at == stamp else { return }
                self.settleSignIn(navigated: true)
            }
            return
        }
        guard let built else { return }
        built.evaluateInSearch("!!(window.__officeForms && window.__officeForms.hasPassword())") { [weak self] still in
            MainActor.assumeIsolated {
                guard let self, let sent = self.sent else { return }
                // The box is still there: a refused sign-in, or the second
                // step of one. Kept for a moment longer, in case the page is
                // still on its way.
                if (still as? Bool) == true { return }
                self.sent = nil
                self.named = nil
                // One made up for the page is kept only once the page is
                // known to have moved on, not when it couldn't be asked.
                if self.madePassword?.matches(origin: sent.origin, password: sent.password) == true, (still as? Bool) != false {
                    self.sent = sent
                    return
                }
                self.sentOrigin = sent.origin
                self.onCredentials?(self, sent.host, sent.user, sent.password, sent.clear)
            }
        }
    }

    /// Puts a remembered name and password where a person would have typed
    /// them. Nothing is echoed back and nothing is written down here.
    /// `done`, when given, hears back `false` for the one case worth saying
    /// something about: the sign-in fields that were there a moment ago,
    /// when this was offered, are gone by the time it actually runs.
    /// With `onlyOn`, the page checks for itself, when the script runs, that
    /// it is still that origin, port and all: a document that changed after the
    /// last check on this side gets nothing.
    func fill(user: String, password: String, onlyOn page: URL? = nil, done: ((Bool) -> Void)? = nil) {
        callForms("fill(user, password)", ["user": user, "password": password], onlyOn: page, done: done)
    }

    /// A verification code, into the box it was offered under, on that page
    /// alone (see `fill`).
    func fillCode(_ code: String, onlyOn page: URL, done: ((Bool) -> Void)? = nil) {
        callForms("code(code)", ["code": code], onlyOn: page, done: done)
    }

    /// The first of `made` the page's own pattern takes, into the box it was
    /// offered under and the one that repeats it, on that page alone. `done`
    /// hears which one went in, or nil, and the name beside it.
    func fillMade(_ made: [String], box: String, onlyOn page: URL, done: @escaping (String?, String) -> Void) {
        guard let origin = Self.origin(of: page) else { done(nil, ""); return }
        web.callInSearch("""
            if (location.origin !== origin || !window.__officeForms) return null;
            var at = window.__officeForms.generate(box, made);
            return { at: at, user: at < 0 ? '' : window.__officeForms.madeFor() };
            """, arguments: ["origin": origin, "box": box, "made": made]) { at in
            let said = at as? [String: Any]
            done((said?["at"] as? Int).flatMap { made.indices.contains($0) ? made[$0] : nil }, said?["user"] as? String ?? "")
        }
    }

    /// A first step's name alone, picked from the accounts under its box.
    func fillName(_ user: String, done: ((Bool) -> Void)? = nil) {
        callForms("name(user)", ["user": user], onlyOn: nil, done: done)
    }

    /// One of the page script's calls, its values handed over as arguments,
    /// never written into the source. With a page, the script first checks
    /// it is still that origin — scheme, host and port, as `fillContact`
    /// does; a page that can't be checked gets nothing.
    private func callForms(_ call: String, _ values: [String: Any], onlyOn page: URL?, done: ((Bool) -> Void)?) {
        var origin = ""
        if let page {
            guard let known = Self.origin(of: page) else { done?(false); return }
            origin = known
        }
        let body = """
            if (origin && location.origin !== origin) return false;
            return !!(window.__officeForms && window.__officeForms.\(call));
            """
        // The box is in a sign-in frame of the page's site: filled there,
        // in that frame alone, while it is still of the origin it spoke
        // from and the page is still the one the list was made for.
        if let frame = signInFrame {
            let at = frame.securityOrigin
            guard page == nil || Self.origin(of: pageAddress) == origin,
                  FormRelay.sameSite(scheme: at.protocol, host: at.host, as: pageAddress)
            else { done?(false); return }
            let own = CardGate.origin(scheme: at.protocol, host: at.host, port: at.port)
            web.callAsyncJavaScript(body, arguments: values.merging(["origin": own]) { mine, _ in mine },
                                    in: frame, in: Web.world) { done?(((try? $0.get()) as? Bool) ?? false) }
            return
        }
        let arguments = values.merging(["origin": origin]) { own, _ in own }
        web.callInSearch(body, arguments: arguments) { done?(($0 as? Bool) ?? false) }
    }

    /// Your card's details, picked from under a box for one, into the
    /// boxes of its form: `fields` by kind, as autocomplete names them.
    /// `done` hears whether any box took one. `alone`: the box with the
    /// caret only, not the rest of its form. `box`: the page's number for
    /// the box the list hung from. `onlyOn`: the page the list was made
    /// for, whose origin, port and all, the page has to still be. `flash`:
    /// the boxes it fills flash in the accent colour (MeCard.tint).
    func fillContact(_ fields: [String: String], alone: Bool = false, box: Int? = nil, onlyOn page: URL? = nil,
                     flash: Bool = false, done: ((Bool) -> Void)? = nil) {
        var origin = ""
        if let page {
            guard let known = Self.origin(of: page) else { done?(false); return }
            origin = known
        }
        let tint: Any = flash ? MeCard.tint : NSNull()
        web.callInSearch("""
            if (origin && location.origin !== origin) return false;
            return !!(window.__officeForms && window.__officeForms.contact(card, alone, box, tint) > 0);
            """, arguments: ["origin": origin, "card": fields, "alone": alone, "box": box.map { $0 as Any } ?? NSNull(), "tint": tint]) {
            done?(($0 as? Bool) ?? false)
        }
    }

    /// A page's origin as the page itself gives it (location.origin):
    /// scheme and host, and the port only when it isn't the scheme's own.
    nonisolated static func origin(of url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), let host = url.host(percentEncoded: true)?.lowercased(),
              !host.isEmpty
        else { return nil }
        let bracketed = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        let port = url.port.flatMap { (scheme == "https" && $0 == 443) || (scheme == "http" && $0 == 80) ? nil : $0 }
        return "\(scheme)://\(bracketed)" + (port.map { ":\($0)" } ?? "")
    }

    func picked(_ veil: Veil) {
        onPick?(self, veil)
    }

    func shaped(_ veil: Veil) {
        onShape?(self, veil)
    }

    /// Show one hidden thing while the pointer rests on its row in the list.
    func peek(_ selector: String, keeping css: String) {
        web.evaluateInSearch(
            "window.__officeVeil && window.__officeVeil.peek(`\(escape(css))`, `\(escape(selector))`)"
        )
    }

    func unpeek(_ css: String) {
        web.evaluateInSearch("window.__officeVeil && window.__officeVeil.unpeek(`\(escape(css))`)")
    }

    private func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "$", with: "\\$")
    }
    func pickingEnded() { onPickEnd?(self) }
    func pickingFailed(_ reason: String) { onPickTrouble?(self, reason) }

    /// Called from the page, a few dozen times a second at most — the script
    /// already waits for a frame before it says anything — and only while
    /// the reading fill or Scroll Together wants it (ScrollRelay.script).
    func scrolled(to y: Double, of ceiling: Double, screens: Double? = nil,
                  first: Bool = false, echo: Bool = false) {
        // A new document's first word is where it starts, not a move, nor
        // is any before a hand has been on it (ScrollRelay.script); an echo
        // is a move the page beside it made here.
        if let step = Tab.step(from: lastScroll, to: y, first: first, echo: echo) { onScrollBy?(self, step) }
        lastScroll = y
        if let screens { measured(screens: screens) }
        // In hundredths, and only when that changes. The page reports once a
        // frame while it scrolls — 120 times a second on a 120 Hz screen — and
        // each new value had the window redraw the tab's fill, a third of a
        // core on the thread WebKit needs to put the scrolled page on screen.
        let fraction = ceiling > 0 ? (min(1, max(0, y / ceiling)) * 100).rounded() / 100 : 0
        if fraction != reading { reading = fraction }
    }

    /// How many screens tall the page is, for the tab switcher: said as the
    /// page loads and changes size, whether or not it says where it is.
    func measured(screens: Double) {
        self.screens = (max(1, screens) * 10).rounded() / 10
    }

    /// How far a page's word of its scroll says it went by its own: nothing
    /// for a document's first word, for an echo of Scroll Together, or for a
    /// word that says it stayed where it was.
    nonisolated static func step(from last: Double?, to y: Double, first: Bool, echo: Bool) -> Double? {
        guard !first, !echo, let last, y.isFinite, y != last else { return nil }
        return y - last
    }

    /// `batch`: one of many pages asked for together (a folder of bookmarks
    /// opened), which a link opened on its own goes ahead of while they
    /// wait their turn out of sight (LoadTurns).
    /// `fromSleep`: a tab asleep takes its history and its sessionStorage
    /// along, so Back leads to the page it slept on as it would have awake.
    /// For a script's address (Scripting.send), which you never saw it get.
    func go(to url: URL, batch: Bool = false, fromSleep: Bool = false) {
        // You going somewhere: a certificate cancelled on the page before
        // may be asked for again (ClientCertificates.swift). Not the page
        // going somewhere by itself, which could ask on and on.
        (delegate as? Browser)?.certificateDeclined.remove(id)
        playerTrip = nil
        if let own = InternalPage(url: url) {
            show(own)
            return
        }
        // Out of one of Search's own pages, onto the web: Back comes back.
        if let page {
            behind = page
            self.page = nil
            trail = []
            ahead = []
            icon = nil
        }
        // Judged by the page it shows, not by how it was made: a tab an
        // extension's page opened with window.open is built from that
        // extension's configuration too. A tab with no page yet was just
        // built for where it is going, so it goes there.
        if let onCross, let here = built?.url ?? address,
           Browser.extensionHost(of: here) != Browser.extensionHost(of: url) {
            onCross(self, url)
            return
        }
        // A sleeping tab sent to a new address gets its web view here, not in
        // wake(), so it needs the same check. An extension does this when it
        // moves its sleeping pin to another of its own pages.
        if asleep { useExtensionConfiguration(for: url) }
        // Not a file's: it comes back without the folder it may read.
        let slept = fromSleep && pending?.isFileURL == false ? memory : nil
        let session = slept == nil ? nil : sleepingSession
        // Set straight away rather than waiting for the observer: the tab has to
        // stop being blank in the same frame the field disappears, or the empty
        // state flashes back for an instant on its way out.
        address = url
        held = nil
        title = ""
        failure = nil
        reading = 0
        reader = false
        typing = false
        immersed = false
        draft = ""
        // Sent somewhere new, a sleeping tab is simply awake again — with
        // nothing of where it was before to bring back on screen.
        pending = nil
        forgetSleep()
        sleepingSession = session
        picture = nil
        cover = nil
        adoptIcon()
        loadGeneration &+= 1
        // The store's sign-ins on their way (inTurn waits for them) while
        // Shield's list is waited for, not after it.
        Store.network()
        // Not before Shield's list is ready, at launch (see Shield.whenReady).
        let token = loadGeneration
        let load: @MainActor () -> Void = { [weak self] in
            guard let self, self.loadGeneration == token else { return }
            // Out of sight, in its turn (LoadTurns).
            self.inTurn(batch ? .batch : .asked, token) { [weak self] view in
                // The history it slept with, and on from there at once: the
                // page it slept on is only one to go back to.
                if let slept { view.interactionState = slept }
                view.open(url)
                // Back, from a page that came out of one of Search's own, goes there.
                self?.steps()
            }
        }
        // On its way from now, also while WebKit takes the sessionStorage in.
        if slept != nil { awaiting = token; sayLoading() }
        Shield.shared.whenReady { [weak self] in
            guard slept != nil else { return load() }
            guard let self, self.loadGeneration == token else { return }
            KeptSession.bringBack(self, into: self.web, then: load)
        }
    }

    /// Brought back from the last session: everything the row needs to draw it,
    /// and nothing fetched.
    /// Given `state`, a closed tab's keepsake, the view built to wake it
    /// opens with that history, as a tab that slept does. `session` and
    /// `place`: what a sleeping tab kept beside that history, given with it.
    func restore(url: URL, title: String, name: String? = nil, state: Any? = nil,
                 session: KeptSession.Kept? = nil, place: String? = nil) {
        if let own = InternalPage(url: url) {
            self.name = name
            show(own)
            return
        }
        address = url
        self.title = title
        self.name = name
        pending = url
        memory = state
        sleepingSession = session
        sleepingPlace = place
        adoptIcon()
    }

    /// A pin at rest on the page it was pinned at: closed with ⌘W, not yet
    /// opened since launch, or put to sleep there. Its row says the pin's
    /// own title (pinTitle), and the page's while it shows the page.
    var atPinnedPage: Bool {
        guard pin != nil, asleep, let home, let address else { return false }
        return Browser.samePage(home, address)
    }

    /// True for a tab that has a place and an address but is holding no page —
    /// brought back from the last session, or put down with ⌘W while pinned.
    var asleep: Bool { pending != nil }

    /// ⌘W on a pinned tab. The letter keeps its place in the row and the
    /// address is remembered; everything the page was holding is let go, so a
    /// pin you are not reading costs a line in a file and nothing else.
    /// Given `home`, it is put down there instead of where it was: Arc's pin
    /// that goes back to its pinned page once closed (see Preferences.pinsGoHome).
    ///
    /// Given `websiteConfiguration`, the tab uses it for its next web view.
    /// Browser.close passes it when the tab was on an extension's page and
    /// `home` is a website (see there).
    func rest(at home: URL? = nil, websiteConfiguration: WKWebViewConfiguration? = nil) {
        guard let url = home ?? address else { return }
        // The title was the page it is leaving; the host stands in until the
        // pinned page is woken and names itself.
        if let home, address != home {
            address = home
            title = home.host ?? ""
        }
        pending = url
        forgetSleep()
        picture = nil
        reading = 0
        stale = false
        pull = nil
        // Loading about:blank here looked like letting the page go, and
        // wasn't: WebKit keeps the document it just left in the back-forward
        // cache — alive, suspended, and still counted by its own origin as an
        // open tab. Coming back then started a second x.com beside a first
        // that would never answer, and the second waited for it until you
        // gave up and reloaded by hand. Only tearing the view down ends the
        // page; the next wake() builds a fresh one, and a fresh one boots.
        discard()
        if let websiteConfiguration { configuration = websiteConfiguration }
    }

    /// Nobody has looked at this page for a while. Its view goes, as with a
    /// pin put down by hand, but its history and a picture of it stay: the
    /// view built to wake it opens the same page, at the same place, with
    /// Back still going back. What was typed and not sent is the one thing
    /// that can't come back, which is why the browser asks `unsaved` first.
    /// `session` and `place`: what it read of the page beside its history.
    func sleep(picture: Data?, session: KeptSession.Kept? = nil, place: String? = nil) {
        guard let url = address, let built else { return }
        // Woken from its address, when its first page never got its turn.
        memory = unloaded ? nil : built.interactionState
        sleepingSession = session
        sleepingPlace = place
        // A private tab's stays in memory: nothing of one is written down.
        self.picture = picture.map { KeptPicture($0, inMemory: shy) }
        pending = url
        stale = false
        pull = nil
        discard()
    }

    /// A page moved to another space must use that space's cookies. WebKit
    /// binds the store when the view is made, so keep its restorable state
    /// and build the view again with the destination's store.
    ///
    /// What the page kept in sessionStorage stays behind, asleep or awake:
    /// it is every site's the tab has been to, sign-ins among it, and the
    /// new space is someone else to them. Its history and its place go with it.
    func rehome(in space: UUID) {
        guard !shy, !bench, store !== Spaces.store(for: space) else { return }
        sleepingSession = nil
        if let built {
            sleepingPlace = nil
            memory = built.isLoading || unloaded ? nil : built.interactionState
            pending = address ?? built.url
            picture = nil
            cover = nil
            discard()
        }
        configuration = Web.configuration(space: space)
    }

    /// Settings › Videos wait for a click, changed: the page's next view
    /// is made the new way. One already made keeps what it was made with —
    /// WebKit fixes it then — and its next page follows through its own
    /// autoplay policy (see Autoplay.apply).
    func playbackChanged() {
        // One not made yet is made with what Settings says then.
        made?.mediaTypesRequiringUserActionForPlayback = Web.playback
    }

    /// A document without hand-edited fields (including a PDF or image) has nothing to ask.
    /// `onPage`, before asking a person about it: see PageDrafts.unsaved.
    func unsaved(onPage: Bool = false, _ done: @escaping (Bool) -> Void) {
        PageDrafts.unsaved(in: built, onPage: onPage, done)
    }

    /// The page as it looks right now, compressed. Drawn by the page's own
    /// process, so a view that is off screen — every tab but the one you are
    /// on — can still be pictured. Nil when there is nothing to draw.
    ///
    /// Kept at the screen's pixels, and saying so: two to a point on a
    /// Retina screen. A JPEG that didn't was read back as twice the page in
    /// points, and a layout that asked the picture for its own size drew it
    /// at twice the page, cropped to its top left, while the tab woke (#781).
    func snapshot(_ done: @escaping (Data?) -> Void) {
        guard let built else { return done(nil) }
        built.takeSnapshot(with: nil) { image, _ in
            guard let image, image.size.width > 0,
                  let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                return done(nil)
            }
            let scale = CGFloat(cg.width) / image.size.width
            DispatchQueue.global(qos: .utility).async {
                let data = Tab.jpeg(cg, scale: scale)
                DispatchQueue.main.async { done(data) }
            }
        }
    }

    /// A small picture of the page for the tab switcher. A sleeping tab's
    /// comes from the picture kept for waking it; a tab brought back from
    /// last time and not opened yet has none, rather than a page built for it.
    func preview(width: CGFloat, _ done: @escaping (NSImage?) -> Void) {
        if let picture {
            DispatchQueue.global(qos: .userInitiated).async {
                let source = picture.bytes.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
                let options = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: Int(width * 2)
                ] as CFDictionary
                let thumbnail = source.flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) }
                DispatchQueue.main.async {
                    let image = thumbnail.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
                    done(image)
                }
            }
            return
        }
        guard let built else { return done(nil) }
        let configuration = WKSnapshotConfiguration()
        configuration.snapshotWidth = NSNumber(value: Double(width))
        built.takeSnapshot(with: configuration) { image, _ in done(image) }
    }

    /// `scale`: pixels to a point, written as the picture's density (72 a
    /// point), which is what NSImage reads its size from.
    nonisolated private static func jpeg(_ image: CGImage, scale: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        let dpi = 72 * (scale > 0 ? scale : 1)
        CGImageDestinationAddImage(out, image, [
            kCGImageDestinationLossyCompressionQuality: 0.55,
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ] as CFDictionary)
        return CGImageDestinationFinalize(out) ? data as Data : nil
    }

    /// What the store page's own button should say: added, on its way, or
    /// free to add.
    func tellStore(installed: [String], busy: [String]) {
        guard let built,
              let data = try? JSONSerialization.data(withJSONObject: ["installed": installed, "busy": busy]),
              let json = String(data: data, encoding: .utf8)
        else { return }
        built.evaluateInSearch("window.__officeStore && window.__officeStore.state(\(json))")
    }

    /// The picture comes off the moment there is something better under it
    /// — the page, painted — or you reach for the page yourself.
    func uncover(after delay: TimeInterval = 0) {
        guard let shown = cover else { return }
        guard delay > 0 else {
            cover = nil
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.cover === shown else { return }
            self.cover = nil
        }
    }

    /// The page as it was when its video went out to the floating window,
    /// over it while it lands (see Browser.land).
    func cover(with picture: NSImage) {
        cover = picture
    }

    /// That picture off, if it is still the one up.
    func uncover(_ picture: NSImage) {
        guard cover === picture else { return }
        cover = nil
    }

    /// Set when WebKit said the page's process went away while nobody was
    /// looking at the tab. Coming back to it loads the page again rather
    /// than showing the white that is left.
    var stale = false

    /// How often this page's process has died lately (see CrashCount).
    private var crashes = CrashCount()

    /// Set while the failure up is the one recoverFromCrash gave up with:
    /// there is no process behind the page, so Try again asks for the
    /// address back rather than reloading what isn't there (see reload).
    private var dead = false

    /// The process behind this page just died while it was the one on
    /// screen. `reload()`/`reloadFromOrigin()` lean on state the dead
    /// process was keeping — asking for the address back instead is the
    /// same trick `revive()` and the hollow branch of `reload()` already
    /// use, and the one that doesn't depend on anything the crash took with
    /// it. Tried twice: right after a process dies, WebKit doesn't always
    /// accept the very next load, which is what a reload that looks like it
    /// did nothing actually was.
    ///
    /// Not for ever, though. A page that takes its process down as it loads
    /// — too much memory, a WebKit crash, a call WebKit ends the process for
    /// (see ExtensionShims' `__searchCall`) — came straight back to die
    /// again, and the tab reloaded itself until Search was quit. Past the
    /// side panel's rule, the page says so and waits for Try again.
    /// Answers whether the page was asked for again.
    @discardableResult
    func recoverFromCrash(_ end: PageEnd = .unknown, at now: Date = Date()) -> Bool {
        guard let address else { return false }
        guard crashes.another(at: now) else {
            failure = end.message
            dead = true
            return false
        }
        failure = nil
        loadAndVerify(address)
        return true
    }

    private var loadGeneration: UInt64 = 0 {
        // A load waiting its turn is no longer the one wanted (see awaiting),
        // and what WebKit says of loading is about a new one.
        didSet {
            missedStop = false
            if awaiting != nil { awaiting = nil; sayLoading() }
        }
    }

    /// `web.load`, checked a moment later rather than trusted outright: a
    /// load handed to WebKit right after a process just died, or as the
    /// very first thing a freshly-built view is asked to do, doesn't always
    /// take — no error, no navigation, just a view that goes on sitting on
    /// about:blank with nothing left to say so. Still there, or still
    /// answering for a process that's already gone, is asked once more.
    private func loadAndVerify(_ url: URL, state: Any? = nil) {
        loadGeneration &+= 1
        let token = loadGeneration
        let view = web
        // Not before Shield's list is ready, at launch (see Shield.whenReady).
        Shield.shared.whenReady { [weak self] in
            guard let self else { return }
            // What a slept page kept in sessionStorage, before its first
            // document asks for it (KeptSession). Its sign-ins are waited
            // for with its turn (inTurn).
            KeptSession.bringBack(self, into: view) { [weak self] in
                self?.continueLoadAndVerify(url, state: state, view: view, token: token, waited: false)
            }
        }
    }

    private func continueLoadAndVerify(_ url: URL, state: Any?, view: PageView, token: UInt64, waited: Bool) {
        guard loadGeneration == token, built === view else { return }
        // Wait for the stage to take the view back before loading into it. A
        // page loaded while its view is off any window boots as a hidden tab,
        // and a site that holds everything until it is shown — x.com does,
        // right down to making no request at all — can then miss being shown a
        // moment later and sit on its placeholder for good. Coming back to a
        // pinned tab after ⌘W is exactly that: select() asks for the view back
        // and wakes the page in the same breath, one synchronous step ahead of
        // SwiftUI actually putting the view on screen. Bounded at about a
        // second, so a wake with no stage waiting for it still loads rather
        // than hanging on one that will never come.
        //
        // The view says when it has a window (see PageView.whenInWindow)
        // rather than being asked every 20 ms: asked, a tab woken by ⌘1–⌘9
        // started loading up to a timer's tick after the stage was ready for
        // it, and a tick that a busy main thread put off made it later.
        if view.window == nil, !waited {
            view.whenInWindow(within: 1) { [weak self, weak view] in
                guard let self, let view else { return }
                self.continueLoadAndVerify(url, state: state, view: view, token: token, waited: true)
            }
            return
        }
        // Out of sight still (a wake with no stage), in its turn
        // (LoadTurns): the check after it too, timed from the load itself.
        inTurn(.batch, token) { [weak self] view in
            // A tab that slept has its own history to go back to — the page, its
            // back list and its scroll position, in one. Anything else starts
            // from the address. A file does too: its history comes back without
            // the folder it may read, and showed nothing.
            if let state, !url.isFileURL {
                view.interactionState = state
            } else {
                view.open(url)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self, weak view] in
                // A page that has said why it isn't there (recoverFromCrash gave
                // up, or it never arrived) isn't asked for again behind that.
                guard let self, let view, self.loadGeneration == token, self.built === view, self.failure == nil else { return }
                guard self.built?.url?.absoluteString != "about:blank" else {
                    view.open(url)
                    return
                }
                view.evaluateJavaScript("document.readyState") { [weak self, weak view] _, error in
                    MainActor.assumeIsolated {
                        guard let self, let view, self.loadGeneration == token, self.built === view, self.failure == nil,
                              let error = error as NSError? else { return }
                        guard error.domain == WKErrorDomain,
                              error.code == WKError.webContentProcessTerminated.rawValue
                        else { return }
                        view.open(url)
                    }
                }
            }
        }
    }

    /// Its first page still waiting its turn: the view holds nothing, and
    /// its state is no history to keep or to wake from.
    private var unloaded: Bool { waitsTurn && built?.url == nil }

    /// The load asked for last (`loadGeneration`) while it waits its turn
    /// out of sight (LoadTurns). Any load asked for after it ends the wait.
    private var awaiting: UInt64?
    private var waitsTurn: Bool { awaiting != nil && awaiting == loadGeneration }

    /// The tab says it is loading from the moment its page is asked for, as
    /// it did when every page began at once: its ring turns while it waits
    /// its turn, an agent or an extension waiting for the page waits on, and
    /// it isn't put to sleep as a page with nothing to load.
    private func sayLoading() {
        loading = built?.isLoading == true && !missedStop || waitsTurn
    }

    /// WebKit still says it loads what you stopped, with nothing coming (see
    /// stop). Until the next load begins, or WebKit says something else.
    private var missedStop = false
    /// How many loads WebKit has begun in this tab.
    private var begun = 0

    /// WebKit began a load (Browser.didStartProvisionalNavigation).
    func loadBegan() {
        begun &+= 1
        guard missedStop else { return }
        missedStop = false
        sayLoading()
    }

    /// On screen in its window, or about to be: the tab in front, a page of
    /// its split, a peek. Its page never waits a turn.
    private var onScreen: Bool {
        guard let browser = delegate as? Browser else { return false }
        return browser.visibleTabIDs.contains(id) || browser.peekTab === self
    }

    /// `load` into this tab's view: now when the tab is on screen, in its
    /// turn while it is out of sight (LoadTurns), and its sign-ins first
    /// (signedIn). Not at all once another load has been asked for since
    /// `token`, or the view has gone.
    private func inTurn(_ kind: LoadTurns.Kind, _ token: UInt64, _ load: @escaping (PageView) -> Void) {
        awaiting = token
        signedIn(token) { [weak self] view in
            guard let self else { return }
            LoadTurns.shared.start(view, kind, wanted: self.onScreen) { [weak self, weak view] in
                guard let self else { return false }
                if self.awaiting == token { self.awaiting = nil }
                defer { self.sayLoading() }
                guard let view, self.loadGeneration == token, self.built === view else { return false }
                load(view)
                return true
            }
        }
        sayLoading()
    }

    /// `load` into this tab's view once its store holds the session cookies
    /// it should: those of the last run at launch, those lost with a network
    /// process that ended while the tab slept (#700). At once when there are
    /// none to wait for (SessionCookies.beforeLoad). Not at all once another
    /// load has been asked for since `token`, or the view has gone.
    private func signedIn(_ token: UInt64, _ load: @escaping (PageView) -> Void) {
        let view = web
        SessionCookies.beforeLoad(in: view.configuration.websiteDataStore) { [weak self, weak view] in
            guard let self, let view, self.loadGeneration == token, self.built === view else { return }
            load(view)
        }
    }

    /// The tab came to the front with its page still waiting its turn out
    /// of sight (LoadTurns): the page now, as the view lands in the window.
    /// True when one was waiting.
    @discardableResult
    func hurry() -> Bool {
        guard waitsTurn, let built else { return false }
        return LoadTurns.shared.hurry(built)
    }

    /// Coming back to a tab. A page whose process was taken away out of sight
    /// — memory pressure, a long sleep — comes back as a white rectangle, and
    /// WebKit does not always say so for a view that was out of its window.
    /// Asked anything at all, the page answers with one particular error, and
    /// the answer to that is to load it again.
    func revive() {
        if stale {
            stale = false
            recoverFromCrash()
            return
        }
        // Its page was waiting its turn out of sight: now.
        if hurry() { return }
        guard isWeb, pending == nil, !loading, failure == nil else { return }
        // A view with no document behind an address: whatever emptied it, the
        // address is what to show, and reload alone would have nothing to do.
        if hollow, let address {
            loadGeneration &+= 1
            signedIn(loadGeneration) { $0.open(address) }
            return
        }
        guard let built else { return }
        let view = built
        let token = loadGeneration
        view.evaluateJavaScript("document.readyState") { [weak self, weak view] _, error in
            MainActor.assumeIsolated {
                guard let self, let view, self.loadGeneration == token, self.built === view,
                      let error = error as NSError? else { return }
                guard error.domain == WKErrorDomain,
                      error.code == WKError.webContentProcessTerminated.rawValue
                else { return }
                self.recoverFromCrash()
            }
        }
    }

    /// WebKit only loads an extension's page (chrome-extension://…) in a web
    /// view created with that extension's configuration. In any other web
    /// view the page stays blank.
    ///
    /// A sleeping pin can have the wrong configuration for its address:
    /// - After a restart, the pin is created before the extensions have
    ///   loaded, so it gets the normal website configuration.
    /// - A pin that was on a website has the website configuration. ⌘W sends
    ///   it back to its pinned address, which can be an extension's page.
    ///
    /// So before a sleeping tab gets its web view, switch to the extension's
    /// configuration if `url` is an extension's page. Only call this for a
    /// sleeping tab: a popup must keep the configuration WebKit gave it.
    ///
    /// The opposite case, an extension's configuration on a tab that goes to
    /// sleep at a website, is handled in Browser.close.
    private func useExtensionConfiguration(for url: URL) {
        if built == nil, #available(macOS 15.4, *), let extensionConfiguration = Browser.extensionConfiguration(for: url, profileID: extensionOwner.profile) {
            configuration = extensionConfiguration
        }
    }

    /// Opened for the first time since the app started, or coming back from
    /// ⌘W while pinned. Answers whether there was anything to wake — the
    /// caller's own `revive()`, right after this, is for a tab that went
    /// quiet a different way, and firing it too here raced this very load
    /// with a second one of its own for the same address.
    @discardableResult
    func wake() -> Bool {
        guard let url = pending else { return false }
        useExtensionConfiguration(for: url)
        // A page of its own here after all: the card for the other
        // window's goes.
        elsewhere = nil
        pending = nil
        failure = nil
        reading = 0
        reader = false
        typing = false
        immersed = false
        let state = memory
        memory = nil
        if let image = picture?.bytes.flatMap(NSImage.init(data:)) {
            cover = image
            // Whatever happens to the page, the picture doesn't outstay it.
            uncover(after: 4)
        }
        picture = nil
        loadAndVerify(url, state: state)
        return true
    }

    /// A tab opened by a link is not blank, even though WebKit hasn't started
    /// loading it yet. Saying so now keeps the empty state from flashing up in
    /// the frame between the tab appearing and the page committing.
    func setAddressOptimistically(_ url: URL) {
        address = url
        failure = nil
        adoptIcon()
    }

    /// A new tab again: where it was going turned out to be a file, not a
    /// page, and an address kept for it downloads the file once more
    /// whenever the tab is opened (see Browser.dropEmpty).
    func forget() {
        address = nil
        icon = nil
    }

    /// `looked`: false for a time that was no look, as a session keeps for
    /// a pin never looked at.
    func touch(at when: Date = Date(), looked: Bool = true) {
        touched = when
        if looked { self.looked = true }
    }

    /// True when the web view holds nothing — never loaded, or emptied —
    /// while the tab still names a page. The white page, in other words.
    var hollow: Bool {
        guard let built else { return address != nil }
        guard let there = built.url else { return address != nil }
        return there.absoluteString == "about:blank" && pending == nil && address != nil
    }

    /// A view that has lost its document is given the address back instead:
    /// there is nothing else for it to reload.
    /// `byHand` false for a load Lun tries again by itself.
    func reload(fromOrigin: Bool = false, byHand: Bool = true) {
        if byHand { errand.used = true }
        // Developer Mode's cache turned off for the site (DevMode.swift).
        let fromOrigin = fromOrigin || DevMode.shared.skipsCache(pageAddress)
        (delegate as? Browser)?.certificateDeclined.remove(id)
        // Search's own pages are drawn from what is there now, always.
        guard page == nil else { return }
        // A pin put down with ⌘W has no view left to reload; waking it is
        // the reload.
        guard !wake() else { return }
        reader = false
        // A page whose process has stopped answering: a reload is one more
        // message it never reads, and only quitting Lun brought YouTube back
        // (#1512). Its process is ended, as Safari's Reload does, and the
        // page loads in a new one.
        if let built, let again = (failure != nil ? failedAt : nil) ?? address ?? built.url, Web.endIfHung(built) {
            failure = nil
            dead = false
            loadAndVerify(again)
            return
        }
        // Try again where it failed, not the page underneath (idea 1080).
        // The failure stays up until that load arrives or fails again.
        if let failedAt, failure != nil, built != nil {
            loadGeneration &+= 1
            inTurn(.batch, loadGeneration) { $0.open(failedAt) }
            return
        }
        // Try again on a page that kept crashing: its process is gone, so
        // the address, checked as recoverFromCrash checks it.
        if dead, let address {
            failure = nil
            loadAndVerify(address)
            return
        }
        // A file is read again with the folder it may read (see open).
        // On screen, now; out of sight, in its turn (LoadTurns).
        let again = address.flatMap { hollow || $0.isFileURL ? $0 : nil }
        loadGeneration &+= 1
        inTurn(.batch, loadGeneration) { view in
            if let again {
                view.open(again)
            } else if fromOrigin {
                view.reloadFromOrigin()
            } else {
                view.reload()
            }
        }
    }
    func stop() {
        loadGeneration &+= 1
        let view = web
        view.stopLoading()
        // Stopped before the page's process has begun it — in the first
        // milliseconds, or half a second on a busy Mac whose process is still
        // starting — a load is over, and WebKit never says so: isLoading
        // stays true and the tab's ring went on turning. A stop it did hear
        // ends the load within a few milliseconds.
        let token = loadGeneration, before = begun
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self, weak view] in
            guard let self, let view, self.loadGeneration == token, self.begun == before, self.built === view, view.isLoading else { return }
            self.missedStop = true
            view.arrive { $0.loading(false) }
            self.sayLoading()
        }
    }
    /// Straight through, every time. A page that has to be fetched again is
    /// fetched again — nothing is kept behind to make that look otherwise.
    func back() {
        if let page {
            guard let last = trail.popLast() else { return }
            ahead.append(page)
            self.page = last
            title = last.title
            adoptIcon()
            steps()
            return
        }
        // Back from a load that failed: the page it left, still underneath,
        // with its own address — as Safari's error page steps back to it.
        if failedAt != nil, failure != nil, let there = committed {
            failure = nil
            address = there
            // Nothing underneath: the tab slept on it, and was sent on from
            // there before it had it back (go(to:fromSleep:)).
            if hollow, let item = built?.backForwardList.currentItem { go(to: item) }
            return
        }
        // At the first web page after one of Search's own: back to it.
        if let behind, built?.canGoBack != true {
            show(behind, stepping: false)
            return
        }
        loadGeneration &+= 1
        web.goBack()
    }
    func forward() {
        if let page {
            guard let next = ahead.popLast() else { return }
            trail.append(page)
            self.page = next
            title = next.title
            adoptIcon()
            steps()
            return
        }
        loadGeneration &+= 1
        web.goForward()
    }
    /// Every page that way, nearest first, for the list a held Back or
    /// Forward shows: the web pages WebKit keeps. Nothing for a tab whose
    /// page was never built, or one showing a page of Search's own, whose
    /// steps are kept apart (`trail`, `ahead`).
    func pages(back: Bool) -> [WKBackForwardListItem] {
        guard let built, page == nil else { return [] }
        return back ? built.backForwardList.backList.reversed() : built.backForwardList.forwardList
    }
    /// Where one step back or forward goes, for opening it in a tab of its
    /// own (#722). Nil for Search's own pages, whose steps aren't addresses.
    func stepURL(back: Bool) -> URL? {
        guard page == nil else { return nil }
        if back, failedAt != nil, failure != nil, let committed { return committed }
        return back ? built?.backForwardList.backItem?.url : built?.backForwardList.forwardItem?.url
    }
    /// Straight to a page several steps away, as one step.
    func go(to item: WKBackForwardListItem) {
        (delegate as? Browser)?.certificateDeclined.remove(id)
        loadGeneration &+= 1
        web.go(to: item)
    }

    /// Called when the tab is thrown away. Without it the view keeps running
    /// whatever the page left behind — timers, video, sockets.
    func close() {
        (delegate as? Browser)?.tabSwitcher.forget(id)
        closed = true
        sleepingSession = nil
        sleepingPlace = nil
        onZoom = nil
        onScrollBy = nil
        onLink = nil
        onPick = nil
        onShape = nil
        onPickEnd = nil
        onSignIn = nil
        onField = nil
        onCredentials = nil
        // A peek or a small window put away: gone for the extensions too.
        if #available(macOS 15.4, *) { extensionOwner.closedAside(self) }
        discard()
        // Its file goes now, however long something still holds the tab.
        picture = nil
        // Only now: the window heard the page's sound stop with it.
        listeners.removeAll()
        (delegate as? Browser)?.dropTraces(of: self)
        // The last private tab gone, in every window: what its pages wore
        // goes with it.
        guard shy else { return }
        let others = Browsers.all.flatMap { $0.tabs + $0.parkedTabs }
        if !others.contains(where: { $0.shy && $0 !== self }) { Favicons.shared.forgetShy() }
    }

    /// The page's sound started or stopped. Stopped, after it had played,
    /// one timer counts down; started again, or the page gone, it is dropped.
    private func heard(_ on: Bool) {
        let was = noisy
        noisy = on
        if on || was { lastHeard = Date() }
        // Playing again, from the player or from the page: nothing paused,
        // and nothing left suspended.
        if on {
            stilled = false
            if suspended {
                suspended = false
                built?.setAllMediaPlaybackSuspended(false) {}
            }
        }
        quiet?.invalidate()
        quiet = nil
        paceLeft?.invalidate()
        paceLeft = nil
        if on { MediaKeysKeeper.shared.forget(self); keepPace(true) }
        guard was, !on else { return }
        paceLeft = Timer.scheduledTimer(withTimeInterval: Self.paceGrace, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.noisy else { return }
                self.paceLeft = nil
                self.keepPace(false)
            }
        }
        // The tab that kept the keys while Search was in front gives them
        // up: this one is paused last now (see MediaKeys.swift).
        MediaKeysKeeper.shared.paused(self)?.handBack()
        quiet = Timer.scheduledTimer(withTimeInterval: MediaKeys.wait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hush() }
        }
    }

    /// The page is going: its count and its frames with it, and what the
    /// player paused on it.
    func leaving() {
        quiet?.invalidate()
        quiet = nil
        media.forget()
        handPause()
    }

    /// The player's pause (Player.swift): what plays is paused and
    /// remembered, in each frame that played and then in the page, and once
    /// the page has done that, WebKit suspends what a script can't reach — a
    /// player in a shadow root, one never put in the page — to be resumed by
    /// the player's play.
    func still() {
        guard noisy, let built else { return }
        stilled = true
        Store.interacted(with: built)
        for frame in media.frames {
            built.evaluateJavaScript(Player.still, in: frame, in: Web.world) { _ in }
        }
        built.evaluateJavaScript(Player.still, in: nil, in: Web.world) { [weak self] _ in
            // Played again or gone in the meantime: nothing to suspend.
            guard let self, self.built === built, self.stilled, !self.suspended else { return }
            self.suspended = true
            built.setAllMediaPlaybackSuspended(true) {}
        }
    }

    /// The player's play: what its pause stopped, playing again — WebKit's
    /// suspension lifted first, which resumes only what was still playing
    /// when it began, then what the script paused.
    func playAgain() {
        guard stilled, let built else { return }
        Store.interacted(with: built)
        if suspended {
            suspended = false
            built.setAllMediaPlaybackSuspended(false) {}
        }
        for frame in media.frames {
            built.evaluateJavaScript(Player.again, in: frame, in: Web.world) { _ in }
        }
        built.evaluateJavaScript(Player.again, in: nil, in: Web.world) { _ in }
    }

    /// The player's pause given up — put away with its cross, the tab gone
    /// to, its page leaving: what WebKit suspended is paused as by the
    /// page's own button, and the suspension lifted, so the page plays and
    /// pauses as it would and the next page starts with nothing held.
    func handPause() {
        stilled = false
        guard suspended else { return }
        suspended = false
        guard let built else { return }
        // Paused while suspended, a player stays paused once it is lifted.
        // Sent one after the other, they reach the page in that order.
        built.pauseAllMediaPlayback {}
        built.setAllMediaPlaybackSuspended(false) {}
    }

    /// A page on a call stays awake with its window covered: out of App Nap,
    /// and with WebKit's occlusion detection off until the call ends.
    /// Covered by another app, the window made the page one nobody sees,
    /// and a call site's own camera loop stalled, as it did with the page
    /// out of the window (see StageView.calls). Google Meet's mini window,
    /// drawn from that page, froze with it.
    func settleCall() {
        let now = built.map(StageView.onCall) ?? false
        onCall = now
        if now, callActivity == nil {
            callActivity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep], reason: "Call")
        } else if !now, let token = callActivity {
            callActivity = nil
            ProcessInfo.processInfo.endActivity(token)
        }
        guard let web = built else { return }
        if now {
            if !pausedOcclusion, Web.occlusionDetection(web) {
                Web.occlusionDetection(web, enabled: false)
                pausedOcclusion = true
            }
        } else if pausedOcclusion {
            pausedOcclusion = false
            Web.occlusionDetection(web, enabled: true)
        }
    }

    /// How long a page that played keeps its pace once its sound stops:
    /// long enough for a player to load the next track and start it.
    static let paceGrace: TimeInterval = 30

    /// A page that plays sound keeps running out of sight, as Chrome keeps
    /// an audible tab: timers at full pace, and its process never suspended.
    /// WebKit slows a hidden page's timers to one a second even while it
    /// plays, and once the sound stops between two videos it lets the
    /// page's process be suspended. A YouTube playlist in a tab behind, or
    /// with Lun behind another app, then never started the next video until
    /// the tab was shown, and its requests cut off midway made YouTube say
    /// it wasn't connected (#487). A hidden page still draws nothing.
    private func keepPace(_ on: Bool) {
        guard let built, pacing != on else { return }
        pacing = on
        let preferences = built.configuration.preferences
        if on {
            paceKept = preferences.inactiveSchedulingPolicy
            preferences.inactiveSchedulingPolicy = .none
        } else if let kept = paceKept {
            paceKept = nil
            preferences.inactiveSchedulingPolicy = kept
        }
        let selector = NSSelectorFromString("_setHiddenPageDOMTimerThrottlingEnabled:")
        guard preferences.responds(to: selector) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(preferences.method(for: selector), to: Setter.self)(preferences, selector, !on)
    }

    /// Quiet long enough: the paused media muted, in the page and in each
    /// frame that played, so the Mac hands the media keys back.
    private func hush() {
        quiet = nil
        guard !noisy, built != nil else { return }
        // Paused last, with Search in front: it keeps the keys (idea 1350).
        guard MediaKeysKeeper.shared.handsBack(self) else { return }
        handBack()
    }

    /// The media keys given back now: what played here, paused, is muted
    /// (MediaKeys.watch).
    func handBack() {
        guard !noisy, let built else { return }
        built.evaluateJavaScript(MediaKeys.hush, in: nil, in: Web.world) { _ in }
        for frame in media.frames {
            built.evaluateJavaScript(MediaKeys.hush, in: frame, in: Web.world) { _ in }
        }
    }

    /// The view and everything listening to it, gone — timers, video,
    /// sockets, and the document WebKit would otherwise keep in its
    /// back-forward cache. The tab keeps its address; `web` builds again the
    /// next time anyone asks for it.
    private func discard() {
        DevTabRecorder.shared.forget(id)
        loadGeneration &+= 1
        typedVisit = nil
        passingVeils = []
        seekingTwin = false
        // Closed, put down or asleep with a made-up password in its page.
        if madePassword != nil { ((delegate as? Browser)?.madePasswords ?? .shared).left(self) }
        sent = nil
        popupGesture.clear()
        if !blockedPopups.isEmpty { blockedPopups = [] }
        translationGone(sleeping: true)
        watch = []
        // The page still loading goes with its view, and what said so goes
        // first: its stopLoading below is heard by no one. Left set, a pin
        // put down mid-load spun on its row for good.
        loading = false
        callWatch?.stop()
        callWatch = nil
        if let token = callActivity { ProcessInfo.processInfo.endActivity(token) }
        callActivity = nil
        onCall = false
        if capture.any { capture = Capture() }
        dropWaiting()
        cameraPaused = false
        microphonePaused = false
        if pausedOcclusion, let web = built { Web.occlusionDetection(web, enabled: true) }
        pausedOcclusion = false
        paceLeft?.invalidate()
        paceLeft = nil
        pacing = false
        paceKept = nil
        ears.stop()
        // Before its sound goes, which takes its row with it unless another
        // track is on its way (Browser.heard).
        track.forget()
        noisy = false
        quiet?.invalidate()
        quiet = nil
        MediaKeysKeeper.shared.forget(self)
        media.forget()
        // What the player paused went with the page: nothing to play again,
        // and the suspension with the view.
        stilled = false
        suspended = false
        inPictureInPicture = false
        guard let web = built else { return }
        // A turn it held out of sight goes to another page (LoadTurns).
        LoadTurns.shared.forget(web)
        DevToolsPackages.unload(web)
        (delegate as? Browser)?.cancelDisplay(for: web)
        // Whichever way its page went, a peek's, a small window's and a
        // deleted space's too: none of its questions stays up without it.
        ShownQuestion.takeDown(for: id)
        built = nil
        // A process too busy to hear the view go would outlive it (#1264).
        Stuck.watch(web)
        // Back and Forward said what the view let go of could do. The next
        // view starts with nothing to go back to, and its observers only hear
        // a change: left as it was, a pin put down showed Back lit, and Back
        // did nothing. A tab that slept says it again as its history returns.
        steps()
        headed = nil
        settleSound()
        Passkeys.shared.forget(web)
        let controller = web.configuration.userContentController
        Web.release(controller)
        controller.removeAllUserScripts()
        web.draftFrames.removeAll()
        // Other extension tabs still use this controller. Their existing
        // listeners need the relay, and their next documents need its script.
        if #available(macOS 15.4, *), Extensions.ownsPages(controller) {
            PopupGestureRelay.install(on: controller)
            controller.addUserScript(PopupGestureRelay.userScript)
            controller.add(PageDrafts.shared, contentWorld: Web.world, name: PageDrafts.name)
            controller.addUserScript(Armed.script(PageDrafts.script, .atDocumentStart, mainFrameOnly: false, in: Web.world))
        }
        web.onMenuClosed = nil
        // WebKit can say it has drawn for up to a second yet (showFirstFrame).
        // Heard then, a tab woken at once lost the picture over its new view
        // before there was a page under it.
        web.onFirstFrame = nil
        web.onPull = nil
        web.onOpenStep = nil
        web.leave = nil
        web.onTouch = nil
        web.onKeys = nil
        web.searchName = nil
        web.translating = nil
        web.onTranslate = nil
        web.onImage = nil
        web.pictureItems = nil
        web.onSearch = nil
        web.onGoTo = nil
        web.stopLoading()
        // Every handler below is an empty closure rather than nil: some WebKit
        // builds (seen on macOS 14 and 15) call the handler without checking it,
        // so closing a tab crashed inside closeAllMediaPresentations (#1031).
        web.setAllMediaPlaybackSuspended(true) {}
        web.closeAllMediaPresentations {}
        // Detaching a view doesn't end capture or playback while something still holds it.
        web.setCameraCaptureState(.none) {}
        web.setMicrophoneCaptureState(.none) {}
        web.navigationDelegate = nil
        web.uiDelegate = nil
        // The keys first, or a password field in it keeps the Mac's
        // password lock on with the page gone (#693).
        SecureInput.resign(web)
        web.removeFromSuperview()
        SecureInput.scheduleRelease()
        // WebKit closes a page only when its view is freed, and a view let
        // go here can still be held a long while: by a call into the page
        // still waiting for its answer (going to sleep asks the page three
        // things, and each answer's closure holds the view), a picture being
        // taken, anything else that kept it. A page that doesn't answer — one
        // blocked or stuck — then never let go of its view, nor its view of
        // its process: closed and slept tabs left page processes of hundreds
        // of megabytes running for good (#1806). A view still there a moment
        // on has its page closed by hand: its process, with no page left,
        // ends (one too stuck to hear is ended by WebKit ten seconds later),
        // and whatever still waits on the page hears it is gone and lets the
        // view go. One nothing else holds is simply freed then.
        Web.close(web, ifHeldFor: Web.heldGrace)
    }
}


/// Whether the page is making noise.
///
/// WebKit knows, but only says so through a name that isn't part of the public
/// framework — so it is asked whether it answers to that name at all before
/// anyone listens, and the tab simply goes without the indicator if it doesn't.
final class AudioWatch: NSObject {
    private static let key = "_isPlayingAudio"

    private weak var web: WKWebView?
    private var tell: ((Bool) -> Void)?

    func watch(_ web: WKWebView, _ tell: @escaping (Bool) -> Void) {
        guard web.responds(to: NSSelectorFromString(AudioWatch.key)) else { return }
        self.web = web
        self.tell = tell
        web.addObserver(self, forKeyPath: AudioWatch.key, options: [.new], context: nil)
    }

    func stop() {
        guard let web, tell != nil else { return }
        web.removeObserver(self, forKeyPath: AudioWatch.key)
        tell = nil
        self.web = nil
    }

    override func observeValue(
        forKeyPath path: String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        guard path == AudioWatch.key else { return }
        let on = (change?[.newKey] as? Bool) ?? false
        DispatchQueue.main.async { self.tell?(on) }
    }

    deinit { stop() }
}

/// The middle button on a link, as the page reports it.
///
/// A middle-click on a link opens it beside the tab you are on, in every
/// other browser, and WebKit leaves that to the browser: it tells the page
/// about the click and hands this app no navigation action for it at all, the
/// way it does for ⌘-click (and where it does report a button, it answers
/// with a mask — 1 left, 2 right, 4 middle — so a check for the middle button
/// as 2 would catch the right one). The page can see the click, though, so
/// the page is asked: its own `auxclick` for the middle button names the link
/// under the pointer, and from there it is an ordinary address to open.
///
/// Only the main frame, only a real link to somewhere this browser
/// would go, and only the middle button. A page's own handler runs as it
/// always did — this says where to, and changes nothing about the click.
///
/// Two things are checked before anything is opened. The event has to carry a
/// real click: a synthesized `auxclick` is not one, so a page that dispatches
/// its own does not get a tab per dispatch. And it has to be unclaimed — a
/// click a page has called `preventDefault` on is a click it has dealt with,
/// which is why this listens as the event comes back up rather than on the
/// way down, where nothing has answered yet.
final class MiddleRelay: NSObject, WKScriptMessageHandler {
    static let name = "officeMiddle"

    weak var tab: Tab?

    static let watch = """
    (function () {
      if (window.__officeMiddle) return;
      window.__officeMiddle = true;
      // Heard on the way down, before the page's own handlers, since some
      // stop the event there — YouTube's links did, and a middle-click on
      // them opened nothing, only some of the time. Whether the page wanted
      // the click for itself is asked once they have all run: a page that
      // prevented it keeps it, as in Chrome.
      // The link is found now: once the event is over its path is empty.
      window.addEventListener('auxclick', function (e) {
        if (e.button !== 1 || !e.isTrusted) return;
        var href = link(e);
        if (!href) return;
        setTimeout(function () {
          if (!e.defaultPrevented) window.webkit.messageHandlers.officeMiddle.postMessage({ href: href });
        }, 0);
      }, true);
      // ⌘-click on a link: a tab of its own, whatever the page does with
      // the click. Some shops (Zara Home's grid, for one) take every click
      // on a product for their own router and never look at ⌘, so the page
      // went where you were. Taken here, on the way down, before them —
      // only a link to the web that leaves this page: a link to "#" is a
      // button in disguise, and keeps doing what the page makes it do.
      // ⇧ as well brings the new tab to the front, as in every browser.
      // A ⌘-click a script makes counts too, but only straight after a key
      // or a click of yours on the page, as Chrome's do: Vimium's F has you
      // type a link's hint and then ⌘-clicks the link, which went where
      // you were (#1220). A page can't open tabs this way on its own.
      window.addEventListener('click', function (e) {
        if (e.button !== 0 || !e.metaKey || e.ctrlKey || e.altKey) return;
        if (!e.isTrusted && !(navigator.userActivation && navigator.userActivation.isActive)) return;
        var a = anchor(e);
        if (!a || a.hasAttribute('download')) return;
        var href = link(e);
        if (!/^https?:/i.test(href)) return;
        if (href.split('#')[0] === location.href.split('#')[0]) return;
        e.preventDefault();
        e.stopImmediatePropagation();
        window.webkit.messageHandlers.officeMiddle.postMessage({ href: href, front: e.shiftKey });
      }, true);
      // A page on this Mac linking to another file. WebKit lets a file page
      // read only its own folder, and drops a click on a link out of it
      // before Search is asked: the page stayed where it was, and only the
      // address typed in opened it. Search opens it the way it opens a typed
      // one. A plain click the page hasn't claimed, to a file, not a jump
      // within the page and not a download.
      if (location.protocol === 'file:') window.addEventListener('click', function (e) {
        if (e.button !== 0 || !e.isTrusted || e.defaultPrevented) return;
        if (e.metaKey || e.ctrlKey || e.altKey || e.shiftKey) return;
        var a = anchor(e);
        if (!a || a.hasAttribute('download')) return;
        var target = (a.getAttribute('target') || '').toLowerCase();
        if (['', '_self', '_top', '_parent', '_blank'].indexOf(target) < 0) return;
        var href = a.href;
        if (typeof href !== 'string' || href.indexOf('file:') !== 0) return;
        if (href.split('#')[0] === location.href.split('#')[0]) return;
        e.preventDefault();
        window.webkit.messageHandlers.officeMiddle.postMessage({ file: href, blank: target === '_blank' });
      }, false);
      function anchor(e) {
        var path = e.composedPath();
        for (var i = 0; i < path.length; i++) {
          var tag = path[i].tagName ? path[i].tagName.toLowerCase() : '';
          if (tag === 'a' || tag === 'area') return path[i];
        }
        return null;
      }
      function link(e) {
        // The path, not the parents: a link inside an open shadow root is
        // on it too. An <area> of an image map is a link, and so is an SVG
        // <a>, whose href is an object that holds the address as written.
        var path = e.composedPath();
        for (var i = 0; i < path.length; i++) {
          var el = path[i];
          var tag = el.tagName ? el.tagName.toLowerCase() : '';
          if (tag !== 'a' && tag !== 'area') continue;
          var href = el.href;
          if (href && typeof href === 'object') {
            try { href = href.baseVal ? new URL(href.baseVal, el.baseURI).href : ''; } catch (_) { href = ''; }
          }
          if (!href) continue;
          return href;
        }
        return '';
      }
    })();
    """

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        // A file page's link to another file (see watch): only from a file
        // page's main frame, only to a file, which then gets the folder it
        // would have had typed in, and no more (WKWebView.open).
        if let body = message.body as? [String: Any], let file = body["file"] as? String {
            guard message.frameInfo.isMainFrame,
                  message.frameInfo.securityOrigin.protocol == "file",
                  let url = URL(string: file), url.isFileURL
            else { return }
            let blank = body["blank"] as? Bool ?? false
            MainActor.assumeIsolated { [weak self] in
                guard let self, let tab, tab.address?.isFileURL == true else { return }
                tab.onFileLink?(tab, url, blank)
            }
            return
        }
        guard let body = message.body as? [String: Any],
              message.frameInfo.isMainFrame,
              let href = body["href"] as? String,
              let url = Address.link(href),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else { return }
        let front = body["front"] as? Bool ?? false
        MainActor.assumeIsolated { [weak self] in
            guard let self, let tab else { return }
            tab.onMiddleClick?(tab, url, front)
        }
    }
}

/// A web view that reads the two-finger swipe for itself.
final class PageView: WKWebView, DraftHolder {
    /// Before WebKit can load anything into its store (Store.network).
    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        Store.network()
        super.init(frame: frame, configuration: configuration)
    }

    required init?(coder: NSCoder) { nil }

    var draftFrames: [WKFrameInfo] = []
    /// The link the last press of the mouse was on (OtherBrowsers.offer).
    var pressedLink: (url: URL, at: Date)?

    /// Counted as seen in the room off every screen (PageRoom.seen), until
    /// it is in a window of its own again.
    var seenInRoom = false

    var onMenuClosed: (() -> Void)?

    /// Two fingers spread on a peek open it as a tab, as zooming into it
    /// would make it bigger: the panel grows a little with the fingers, the
    /// trackpad taps once when letting go would open it, and lighter when
    /// the fingers come back under that. Only while the page isn't zoomed
    /// in: a page already zoomed takes its pinch as it always did.
    private var peekSpread: CGFloat = 0
    private var peekArmed = false
    static let peekOpens: CGFloat = 0.3

    override func magnify(with event: NSEvent) {
        if event.phase == .began { smartZoom.stop() }
        if PinchToTabs.keeps(event, on: self) { return }
        if !peekPinch(event.phase, by: event.magnification) { super.magnify(with: event) }
    }

    /// One step of a pinch on this page: false when it isn't a peek's to
    /// take, and the page zooms as usual. Also how a test pinches.
    @discardableResult
    func peekPinch(_ phase: NSEvent.Phase, by amount: CGFloat) -> Bool {
        guard let browser = Browsers.all.first(where: { $0.peekTab?.web === self }),
              magnification <= 1.001 || peekSpread != 0 else { return false }
        switch phase {
        case .began:
            peekSpread = 0
            peekArmed = false
        case .changed:
            peekSpread += amount
            let armed = peekSpread >= PageView.peekOpens
            if armed != peekArmed {
                Touch.tap(armed ? .latch : .unlatch)
                peekArmed = armed
            }
            browser.peekPinch = max(0, min(1, peekSpread / PageView.peekOpens))
        case .ended, .cancelled:
            let open = peekArmed && phase == .ended
            peekSpread = 0
            peekArmed = false
            if open {
                browser.keepPeek()
            } else {
                withAnimation(Motion.quick) { browser.peekPinch = 0 }
            }
        default:
            break
        }
        return true
    }

    override func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {
        super.didCloseMenu(menu, with: event)
        onMenuClosed?()
    }

    /// The page's own right-click menu. WebKit puts extensions' items for the
    /// page in it itself; Search adding them again showed each one twice.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        // The link it is for, told just before this menu, for it alone.
        let link = menuLink
        menuLink = nil
        // Over a picture (ImageRelay, told just before this menu, for this
        // menu only): one that is no link gets this app's picture menu; one
        // that is keeps this one, its Copy Image and Download Image, which
        // on some sites do nothing, done by this app's own, with Add Image
        // to Photos beside them (PictureMenu, dress).
        if let kept = picture, Date().timeIntervalSince(kept.at) < PictureMenu.fresh {
            picture = nil
            let replaced = PictureMenu.shape(menu, picture: kept.url, keep: kept.keep, items: { [weak self] in
                self?.pictureItems?($0) ?? []
            }, retarget: { _ in })
            if replaced { return }
            if let url = kept.url { PageView.dress(menu, for: url, target: self) }
        }
        picture = nil
        // WebKit's Open Link, first in the menu, does just what a click on
        // the link does, a new tab for a target=_blank link and a peek from
        // a pin included. In the top place it was what a hand used to
        // Chrome, Firefox or Arc chose for Open Link in New Tab, and the
        // page it was on went. None of those has it for a link.
        if let index = menu.items.firstIndex(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierOpenLink" }) {
            menu.removeItem(at: index)
        }
        // WebKit names it for a window, but a new window's page arrives here
        // as a new tab (Browser's createWebViewWith), so it says so. The tab
        // stays behind this one, as in Safari and Chrome, and as a ⌘-click's
        // does; with ⌥ held the item becomes one that goes to it, WebKit's
        // own, as it always was. Without a mouse's middle button, this is
        // the way to a tab in the background that needs no key held.
        if let index = menu.items.firstIndex(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierOpenLinkInNewWindow" }) {
            let item = menu.items[index]
            if let front = item.copy() as? NSMenuItem {
                front.title = "Open Link in New Tab and Go to It"
                front.keyEquivalentModifierMask = .option
                front.isAlternate = true
                menu.insertItem(front, at: index + 1)
            }
            // With Split View on, the link beside this page instead, the two
            // as a pair. A copy of WebKit's item, for what WebKit reads off
            // it when the action reaches it.
            if Shared.prefs.splitView, let beside = item.copy() as? NSMenuItem {
                beside.title = "Open Link in Split View"
                beside.identifier = NSUserInterfaceItemIdentifier("SearchOpenLinkInSplitView")
                beside.keyEquivalentModifierMask = []
                beside.isAlternate = false
                beside.target = self
                beside.action = #selector(openLinkBeside(_:))
                // After Open Link in New Tab and the item ⌥ turns it into.
                var at = index + 1
                while at < menu.items.count, menu.items[at].isAlternate { at += 1 }
                menu.insertItem(beside, at: at)
            }
            // Open Link in Private Window (#902, #352), as the bookmarks bar
            // has it: after the items above, in a private window. Not on a
            // private page, where Open Link in New Tab is private already.
            if configuration.websiteDataStore.isPersistent, let shy = item.copy() as? NSMenuItem {
                shy.title = "Open Link in Private Window"
                shy.identifier = NSUserInterfaceItemIdentifier("SearchOpenLinkInPrivateTab")
                shy.keyEquivalentModifierMask = []
                shy.isAlternate = false
                shy.target = self
                shy.action = #selector(openLinkPrivate(_:))
                var at = index + 1
                while at < menu.items.count,
                      menu.items[at].isAlternate || menu.items[at].identifier?.rawValue == "SearchOpenLinkInSplitView" { at += 1 }
                menu.insertItem(shy, at: at)
            }
            OtherBrowsers.offer(in: menu, after: index, for: self)
            // Peek at Link, first after the new tab: what a Shift-click does,
            // for whoever doesn't know the click, and only where it would.
            // Its own item with the link's address, as the click has it,
            // rather than WebKit's window for the link.
            if let link, Browser.peekable(link), let browser, let from = browser.peekOpener(for: self),
               browser.visibleTabIDs.contains(from.id) {
                let peek = NSMenuItem(title: "Peek at Link", action: #selector(peekAtLink(_:)), keyEquivalent: "")
                peek.identifier = NSUserInterfaceItemIdentifier("SearchPeekAtLink")
                peek.target = self
                peek.representedObject = link
                if let height = window?.contentView?.bounds.height {
                    peekPoint = CGPoint(x: event.locationInWindow.x, y: height - event.locationInWindow.y)
                }
                var at = index + 1
                while at < menu.items.count, menu.items[at].isAlternate { at += 1 }
                menu.insertItem(peek, at: at)
            }
            openLink = (item.target, item.action)
            item.title = "Open Link in New Tab"
            item.keyEquivalentModifierMask = []
            item.target = self
            item.action = #selector(openLinkBehind(_:))
        }
        // Copy Clean Link (#594): under WebKit's Copy Link, the same link
        // without its tracking parameters. On the page itself, under Reload,
        // only when the page's own address has some, as Safari does.
        if let index = menu.items.firstIndex(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierCopyLink" }) {
            let item = menu.items[index]
            if let clean = item.copy() as? NSMenuItem {
                copyLink = (item.target, item.action)
                clean.title = "Copy Clean Link"
                clean.identifier = NSUserInterfaceItemIdentifier("SearchCopyCleanLink")
                clean.target = self
                clean.action = #selector(copyCleanLink(_:))
                menu.insertItem(clean, at: index + 1)
            }
        } else if let url, CleanLink.clean(url) != url,
                  let index = menu.items.firstIndex(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierReload" }) {
            let clean = NSMenuItem(title: "Copy Clean Link", action: #selector(copyCleanPage(_:)), keyEquivalent: "")
            clean.identifier = NSUserInterfaceItemIdentifier("SearchCopyCleanLink")
            clean.target = self
            clean.representedObject = url
            menu.insertItem(clean, at: index + 1)
        }
        HighlightLink.place(in: menu, for: self)
        // Watch This… (PageWatch.swift).
        PageWatches.offer(in: menu, for: self)
        addGoTo(to: menu)
        // Send to Agent and Copy for Agent (AgentPicks), above Inspect
        // Element, set apart.
        if let items = agentItems?(), !items.isEmpty {
            var at = menu.items.firstIndex(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierInspectElement" }) ?? menu.items.count
            if at > 0, !menu.items[at - 1].isSeparatorItem {
                menu.insertItem(.separator(), at: at)
                at += 1
            }
            for item in items {
                menu.insertItem(item, at: at)
                at += 1
            }
            if at < menu.items.count, !menu.items[at].isSeparatorItem { menu.insertItem(.separator(), at: at) }
        }
        // The bench's linkmenu: the item it names is chosen as the menu
        // comes up, the way a hand would choose it, and the menu goes.
        if Store.testing, let title = PageView.picking {
            PageView.picking = nil
            PageView.lastMenu = menu.items.filter { !$0.isSeparatorItem }.map { item in
                item.submenu.map { sub in item.title + " › " + sub.items.filter { !$0.isSeparatorItem }.map(\.title).joined(separator: " | ") } ?? item.title
            }
            RunLoop.main.perform(inModes: [.eventTracking, .default]) {
                if let index = menu.items.firstIndex(where: { $0.title == title }) { menu.performActionForItem(at: index) }
                menu.cancelTracking()
            }
        }
        // Translate Page, off unless switched on in Settings (Translate.swift).
        if let item = translateItem() {
            menu.addItem(.separator())
            menu.addItem(item)
        }
        if let item = menu.items.first(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierSearchWeb" }),
           let name = searchName?() {
            webSearch = (item.target, item.action)
            selection = nil
            evaluateJavaScript(PageView.selected, in: nil, in: .defaultClient) { [weak self] result in
                self?.selection = (try? result.get()) as? String ?? ""
            }
            item.title = "Search with \(name)"
            item.target = self
            item.action = #selector(searchSelection(_:))
        }
        // Inspect Element is WebKit's own, from this menu rather than the
        // View menu. Handed on, and then the coat, if one was asked for.
        if let item = menu.items.first(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierInspectElement" }) {
            inspectItem = (item.target, item.action)
            inspectPoint = convert(event.locationInWindow, from: nil)
            item.target = self
            item.action = #selector(inspectFromPage(_:))
        }
    }

    /// Translate Page to <your language>, or Show Original once it is:
    /// nothing while the switch is off.
    func translateItem() -> NSMenuItem? {
        guard PageTranslator.enabled, let on = translating?() else { return nil }
        let language = PageTranslator.name(PageTranslator.code(PageTranslator.preferredTarget))
        let item = NSMenuItem(title: on ? "Show Original" : "Translate Page to \(language)", action: #selector(translatePage(_:)), keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func translatePage(_ item: NSMenuItem) { onTranslate?() }
    /// Whether the page is translated, and Translate Page / Show Original.
    var translating: (() -> Bool)?
    var onTranslate: (() -> Void)?

    /// The item the bench's linkmenu will choose in the next menu.
    static var picking: String?
    /// The titles of the last menu the bench's linkmenu opened.
    static var lastMenu: [String] = []
    var searchName: (() -> String?)?
    var onSearch: ((String) -> Void)?
    private var selection: String?
    /// Go to a selected address (GoToSelection.swift), and the words the
    /// page told were selected as the right-click came, with when.
    var onGoTo: ((URL) -> Void)?
    var told: (text: String, at: Date)?

    /// The words selected where the right-click was, read when the menu
    /// opens. The selection of a text field is its own, not the page's, so a
    /// field with the caret in it is asked first; a frame with the caret in it
    /// is looked into when it is of the same site. One of another site can't
    /// be, and gives nothing, so WebKit's own action takes the click, as it
    /// always did. A password field gives nothing either.
    static let selected = """
    (function read(doc) {
      var el = doc.activeElement;
      if (el && /^(IFRAME|FRAME)$/.test(el.tagName)) {
        try { return el.contentDocument ? read(el.contentDocument) : ''; } catch (e) { return ''; }
      }
      if (el && (el.tagName === 'TEXTAREA' || (el.tagName === 'INPUT' && el.type !== 'password'))) {
        try {
          var from = el.selectionStart, to = el.selectionEnd;
          if (typeof from === 'number' && typeof to === 'number' && to > from) return el.value.slice(from, to);
        } catch (e) {}
      }
      if (el && el.tagName === 'INPUT' && el.type === 'password') return '';
      var s = doc.getSelection();
      return s ? s.toString() : '';
    })(document)
    """
    private var webSearch: (target: AnyObject?, action: Selector?) = (nil, nil)

    /// WebKit's Inspect Element, handed on so the inspector's coat follows.
    private var inspectItem: (target: AnyObject?, action: Selector?) = (nil, nil)
    /// Where the menu was opened, for a developer tools package that
    /// inspects (DevToolsPackages.inspect).
    private var inspectPoint: NSPoint?

    @objc private func inspectFromPage(_ item: NSMenuItem) {
        if let point = inspectPoint, let browser, DevToolsPackages.inspect(at: point, in: self, browser: browser) { return }
        DevToolsPackages.yieldInspector(self)
        guard let action = inspectItem.action else { return }
        NSApp.sendAction(action, to: inspectItem.target, from: item)
        browser?.dressInspector(of: self)
    }

    /// WebKit's Open Link in New Window, handed on once the tab it makes is
    /// marked to stay behind. WebKit asks for that tab a moment later, from
    /// the page's process (Browser's createWebViewWith), so the mark lasts a
    /// second and is used up by the first tab asked for.
    private var openLink: (target: AnyObject?, action: Selector?) = (nil, nil)
    private var behindSince: Date?

    @objc private func openLinkBehind(_ item: NSMenuItem) {
        guard let action = openLink.action else { return }
        behindSince = Date()
        NSApp.sendAction(action, to: openLink.target, from: item)
    }

    /// Whether the tab being made now is the menu's, to stay behind.
    func takeBehind() -> Bool {
        defer { behindSince = nil }
        return behindSince.map { Date().timeIntervalSince($0) < 1 } ?? false
    }

    /// The link under the right-click, told as WebKit's menu for it comes up
    /// (Browser's contextMenu).
    var menuLink: URL?

    /// The link in what WebKit says is under the pointer (its
    /// _WKContextMenuElementInfo): asked for by name, and none from a WebKit
    /// that no longer has the names.
    static func link(of element: NSObject) -> URL? {
        guard element.responds(to: NSSelectorFromString("hitTestResult")),
              let hit = element.value(forKey: "hitTestResult") as? NSObject else { return nil }
        return link(hit: hit)
    }

    /// The same, from the hit itself (its _WKHitTestResult).
    static func link(hit: NSObject) -> URL? {
        guard hit.responds(to: NSSelectorFromString("absoluteLinkURL")) else { return nil }
        return hit.value(forKey: "absoluteLinkURL") as? URL
    }

    /// What WebKit plays while the page is pressed with force there (see
    /// ForcePeek): the peek for a link, where a Shift-click would open one.
    /// Nil is WebKit's own: Look Up on text, and macOS's link preview where
    /// there is no peek to open, as within one. Not asked at all where the
    /// page takes the press itself (webkitmouseforcewillbegin). NSNull is
    /// nothing at all: a press beside a peek puts that away, or one under the
    /// column, whatever lies there on the page (see mouseDown).
    @objc(_immediateActionAnimationControllerForHitTestResult:withType:userData:)
    func forcePress(on hit: NSObject, type: Int, userData: Any?) -> Any? {
        if covered { return NSNull() }
        guard ForcePeek.known, let link = PageView.link(hit: hit), Browser.peekable(link),
              browser?.peekOpener(for: self) != nil else { return nil }
        return ForcePeek { [weak self] finger in
            guard let self else { return }
            forcePeek(link, at: convert(finger.location(in: self), to: nil))
        }
    }

    private func forcePeek(_ link: URL, at spot: NSPoint) {
        forced = true
        let press = window?.contentView.map { CGPoint(x: spot.x, y: $0.bounds.height - spot.y) }
        // Once WebKit has heard that the press went all the way.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // It lifted the link off the page while it was pressed, for the
            // preview, and would leave it so.
            let settle = NSSelectorFromString("_dismissContentRelativeChildWindows")
            if responds(to: settle) { perform(settle) }
            guard let browser, let from = browser.peekOpener(for: self) else { return }
            browser.peek(link, from: from, at: press)
            FirstWeek.shared.used(.peek)
        }
    }

    /// The press in hand has opened a peek: what the finger does until it
    /// lifts drags no link and selects no text on the page underneath (see
    /// mouseDragged).
    private var forced = false

    /// Where the menu with Peek at Link in it was opened, from the window's
    /// top left: the peek comes out of the link, not of the menu's item.
    private var peekPoint: CGPoint?

    @objc private func peekAtLink(_ item: NSMenuItem) {
        guard let link = item.representedObject as? URL, let browser, let from = browser.peekOpener(for: self) else { return }
        browser.peek(link, from: from, at: peekPoint)
    }

    /// WebKit's Copy Link, for Copy Clean Link to clean what it copies.
    private var copyLink: (target: AnyObject?, action: Selector?) = (nil, nil)

    @objc private func copyCleanLink(_ item: NSMenuItem) {
        guard let action = copyLink.action else { return }
        let count = NSPasteboard.general.changeCount
        NSApp.sendAction(action, to: copyLink.target, from: item)
        CleanLink.rewrite(since: count)
    }

    @objc private func copyCleanPage(_ item: NSMenuItem) {
        guard let url = item.representedObject as? URL else { return }
        CleanLink.copy(url)
    }

    /// The picture under the right-click, told as WebKit's menu over it
    /// comes up (see ImageRelay): its address, or nil for none this app can
    /// act on, whether the menu stays WebKit's, and when.
    private(set) var picture: (url: URL?, keep: Bool, at: Date)?

    func keepPicture(_ url: URL?, keep: Bool) {
        picture = url == nil && !keep ? nil : (url, keep, Date())
    }

    /// The picture menu's items for a picture (Browser.pictureItems).
    var pictureItems: ((URL) -> [NSMenuItem])?
    /// Send to Agent and Copy for Agent (AgentPicks), at the menu's end.
    var agentItems: (() -> [NSMenuItem])?
    /// Copy Image, Download Image or Add Image to Photos, this app's own.
    var onImage: ((URL, ImageAction) -> Void)?

    @objc private func copyImage(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL { onImage?(url, .copy) }
    }

    @objc private func downloadImage(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL { onImage?(url, .download) }
    }

    @objc private func addImageToPhotos(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL { onImage?(url, .photos) }
    }

    /// WebKit's menu over the picture at `image`: its Copy Image and
    /// Download Image sent to `target` to be done this app's way, and Add
    /// Image to Photos put under Download Image, as this app's own picture
    /// menu has it. A menu with no Download Image is none for a picture,
    /// and gets no Photos either.
    static func dress(_ menu: NSMenu, for image: URL, target: PageView) {
        for (id, action) in [("WKMenuItemIdentifierCopyImage", #selector(copyImage(_:))),
                             ("WKMenuItemIdentifierDownloadImage", #selector(downloadImage(_:)))] {
            guard let item = menu.items.first(where: { $0.identifier?.rawValue == id }) else { continue }
            item.target = target
            item.action = action
            item.representedObject = image
        }
        guard let at = menu.items.firstIndex(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierDownloadImage" }) else { return }
        let photos = NSMenuItem(title: Browser.addToPhotosTitle, action: #selector(addImageToPhotos(_:)), keyEquivalent: "")
        photos.identifier = NSUserInterfaceItemIdentifier("SearchAddImageToPhotos")
        photos.target = target
        photos.representedObject = image
        menu.insertItem(photos, at: at + 1)
    }

    /// Open Link in Split View: the same action, the tab it makes marked to
    /// go beside this page, for a second, as the one behind is.
    private var besideSince: Date?

    @objc private func openLinkBeside(_ item: NSMenuItem) {
        guard let action = openLink.action else { return }
        besideSince = Date()
        NSApp.sendAction(action, to: openLink.target, from: item)
    }

    /// Whether the tab being made now is the menu's, to go beside this page.
    func takeBeside() -> Bool {
        defer { besideSince = nil }
        return besideSince.map { Date().timeIntervalSince($0) < 1 } ?? false
    }

    /// Open Link in Private Window: the same action, the tab it would make
    /// marked, for a second, to be a private one instead (Browser's
    /// createWebViewWith opens it with nothing of this page's).
    private var privateSince: Date?

    @objc private func openLinkPrivate(_ item: NSMenuItem) {
        guard let action = openLink.action else { return }
        privateSince = Date()
        NSApp.sendAction(action, to: openLink.target, from: item)
    }

    /// Whether the tab being made now is the menu's, to be private.
    func takePrivate() -> Bool {
        defer { privateSince = nil }
        return privateSince.map { Date().timeIntervalSince($0) < 1 } ?? false
    }

    @objc private func searchSelection(_ item: NSMenuItem) {
        defer { selection = nil }
        guard let selection, !selection.isEmpty else {
            if let action = webSearch.action { NSApp.sendAction(action, to: webSearch.target, from: item) }
            return
        }
        let words = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty { onSearch?(words) }
    }

    /// Told where a sideways swipe has got to, and nil when there is none.
    var onPull: ((Pull?) -> Void)?
    /// A swipe let go of with ⌘ held: the page it reached, to open in a new
    /// tab (in front with ⇧), this one staying where it is (#722).
    var onOpenStep: ((URL, Bool) -> Void)?
    /// What a swipe back means with nothing to go back to, where it means
    /// anything: a small window's first page was, a step back, no window at
    /// all (see Little.swift). Nil everywhere else, where back there does
    /// nothing. Only the swipe: it shows the disc and can be drawn back
    /// before letting go, and a mouse's back button can't, so a stray press
    /// would lose the page with no way to reopen it.
    var leave: (() -> Void)?
    /// Told the moment the page is reached for — a click, a scroll — so the
    /// picture of a tab waking up never stands between you and the page.
    var onTouch: (() -> Void)?
    /// The page's first frame is on screen (see showFirstFrame).
    var onFirstFrame: (() -> Void)?
    /// Put in a window, with its size; and the window turned light or dark.
    var onSeen: (() -> Void)?
    var onLook: (() -> Void)?
    /// Told when the keys come to this page, however they got here — a
    /// click, or Tab walked past the other page's last field. With two
    /// pages up it makes this one the focused page (Browser.prepare), which
    /// is safe only because a page can't ask for the keys itself: Search
    /// doesn't implement WebKit's focus request, so element.focus() and
    /// window.focus() never make this view first responder. If that is ever
    /// added, it must not do so for the page that isn't focused.
    var onKeys: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        // WebKit asks for the keys itself as a page it loads arrives
        // (WebPageProxy::makeFirstResponder), and AppKit has already taken
        // them from whoever had them when it asks here. With the address
        // field up over the page, raised by ⌘T or ⌘L while the page was
        // still on its way, what was typed next went into the page's search
        // box instead (idea 495). The page says no and the field has them
        // back, where they were; a click on the page still takes them. The
        // field on a plain new tab too, which is up without `editing` set:
        // there a page kept in the window took them from ⌘T's field (#356).
        if !Self.clicked, let browser, browser.fieldShowing, let window, AddressField.keepsKeys(for: browser, in: window) { return false }
        let took = super.becomeFirstResponder()
        if took { onKeys?() }
        return took
    }

    override func resignFirstResponder() -> Bool {
        // The page keeps its selection when the keys go elsewhere in the
        // window, as a page in a window that isn't in front keeps it in
        // Safari (idea 1176). WebKit's default clears it, and when the keys
        // come back it puts the caret at the very start of the box being
        // written in: a Google Doc beside another page jumped up, or to its
        // top, when clicked again after copying from the other one, and a
        // caret left for the address field came back at the start. WebKit
        // forgets the setting on a new page, so it is said each time.
        if let keep = Self.keepSelection, let page = Self.pageRef(of: self) { keep(page, true) }
        return super.resignFirstResponder()
    }

    private typealias PageRef = @convention(c) (AnyObject, Selector) -> UnsafeRawPointer?

    /// WKPageSetMaintainsInactiveSelection, WebKit's C call for it; nil if
    /// it's gone, and pages clear their selection as before.
    private static let keepSelection: (@convention(c) (UnsafeRawPointer, Bool) -> Void)? = {
        let webkit = dlopen("/System/Library/Frameworks/WebKit.framework/WebKit", RTLD_NOW)
        return dlsym(webkit, "WKPageSetMaintainsInactiveSelection").map { unsafeBitCast($0, to: (@convention(c) (UnsafeRawPointer, Bool) -> Void).self) }
    }()

    private static func pageRef(of web: WKWebView) -> UnsafeRawPointer? {
        let selector = NSSelectorFromString("_pageRefForTransitionToWKWebView")
        guard web.responds(to: selector), let method = class_getMethodImplementation(type(of: web), selector) else { return nil }
        return unsafeBitCast(method, to: PageRef.self)(web, selector)
    }

    /// The keys handed to a page as a click on it would leave them: the
    /// bench's `key`, in a probe that has no mouse.
    static var handedAsClick = false

    /// The event in hand is a press of the mouse: the keys go where it was.
    private static var clicked: Bool {
        if handedAsClick { return true }
        switch NSApp.currentEvent?.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: return true
        default: return false
        }
    }

    override func mouseDown(with event: NSEvent) {
        forced = false
        // A press that reaches the page under a peek is a press beside the
        // panel, which puts the peek away (see Peek.swift); under the column
        // it is nobody's.
        if underCover(event, press: true) {
            if let browser, browser.peekInFront, browser.peekTab?.built !== self { browser.closePeek() }
            return
        }
        onTouch?()
        notePress()
        watchHeader(event)
        super.mouseDown(with: event)
    }

    // MARK: - the window moved by a site's header

    /// The press in hand, while it may yet move the window (see HeaderDrag).
    private var headerDrag: HeaderDrag?

    /// Asks the page about a press before it is sent on: the page's process
    /// takes the two in order, so nothing waits for the answer.
    private func watchHeader(_ event: NSEvent) {
        // The last drag's release, if it never came.
        if headerDrag?.taken == true { letGoOfHeader() }
        headerDrag = nil
        guard event.type == .leftMouseDown, HeaderDrag.plain(clicks: event.clickCount, flags: event.modifierFlags),
              let window, !window.styleMask.contains(.fullScreen), fullscreenState == .notInFullscreen, magnification < 1.01,
              HeaderDrag.atTop(gap: window.frame.height - convert(bounds, to: nil).maxY),
              let spot = HeaderDrag.spot(self, event.locationInWindow),
              // A hand's: an agent's press is made up, and moves no window.
              Store.testing || NSEvent.pressedMouseButtons & 1 != 0,
              // The page in front alone: not a small window's, a peek's or a pane's.
              let browser, browser.active?.built === self, !browser.peekInFront, browser.visibleTabIDs.count == 1
        else { return }
        let drag = HeaderDrag(press: event)
        headerDrag = drag
        evaluateJavaScript(HeaderDrag.watch(x: spot.x, y: spot.y), in: nil, in: Web.world) { result in
            MainActor.assumeIsolated { drag.landed(onGround: (try? result.get()) as? Bool == true) }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if forced { return }
        let now = ProcessInfo.processInfo.systemUptime
        switch headerDrag?.dragged(to: event.locationInWindow, at: now) ?? .page {
        case .page: super.mouseDragged(with: event)
        case .ask:
            super.mouseDragged(with: event)
            guard let drag = headerDrag else { return }
            callAsyncJavaScript(HeaderDrag.verdict, arguments: [:], in: nil, in: Web.world) { result in
                MainActor.assumeIsolated {
                    drag.settled(unused: (try? result.get()) as? Bool == true, at: ProcessInfo.processInfo.systemUptime)
                }
            }
        case .window:
            guard let drag = headerDrag, let window else { return }
            drag.carry(window, to: event.locationInWindow)
            awaitRelease(drag)
        case .taken: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        let taken = headerDrag?.taken == true
        if taken { letGoOfHeader() }
        headerDrag = nil
        if !taken { super.mouseUp(with: event) }
    }

    /// The system's drag keeps the release to itself, and the page is still
    /// to have one. Not before the button is up: WebKit reads the buttons off
    /// the mouse, and with one down the page's pointerup came as a move.
    private func awaitRelease(_ drag: HeaderDrag) {
        guard headerDrag === drag else { return }
        guard NSEvent.pressedMouseButtons & 1 == 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.awaitRelease(drag) }
            return
        }
        letGoOfHeader()
    }

    private func letGoOfHeader() {
        guard let up = headerDrag?.release() else { return }
        super.mouseUp(with: up)
    }

    // MARK: - a paused video filling the screen

    /// A video filling the screen and paused gets VisionKit's view laid over
    /// the whole page, a moment later: WebKit has looked into the frame on
    /// screen for text and a subject to lift (VKCImageAnalysisOverlayView).
    /// It has click recognizers of its own, and the one for a single click
    /// took every click, text under it or not: AppKit held the press back
    /// while it decided, the recognizer said yes, and the press never reached
    /// the page. The click that paused a YouTube video was the last the page
    /// heard: neither the video nor its play button played it again, only
    /// the space bar did. Hidden, it is out of the way of the clicks, and
    /// WebKit takes it away itself once the video plays. WebKit's switch
    /// for it (TextRecognitionInVideosEnabled) can't be turned off instead:
    /// the page's process asks all the same, and WebKit ends a process that
    /// asks for what is switched off, so the video's page crashed.
    private weak var hiddenAnalysis: NSView?

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        guard NSStringFromClass(type(of: subview)).hasPrefix("VKCImageAnalysisOverlayView") else { return }
        if fullscreenState != .notInFullscreen {
            subview.isHidden = true
            hiddenAnalysis = subview
        } else if subview === hiddenAnalysis {
            // The same view, back over a picture in the page: as WebKit has it.
            subview.isHidden = false
            hiddenAnalysis = nil
        }
    }

    // MARK: - under the column or a peek

    /// The pointer is over the page, but under something of the window's
    /// lying on it: the column out over the page while it is folded, or a
    /// peek and the dimming round it (Browser.covers). The window gives a
    /// click there to what is on top, but the page's own tracking area hears
    /// every move under it all the same — AppKit tracks by rectangle, not by
    /// what is in front — so WebKit went on lighting up links, opening menus
    /// that open on hover, showing their tooltips and turning the pointer
    /// into a hand or a caret over the column and the dimmed page (idea 418).
    /// Under cover the page is told once that the pointer has gone, and
    /// hears nothing more of it until it is back.
    private(set) var covered = false

    /// The browser of the window the page is in.
    private var browser: Browser? {
        guard let window else { return nil }
        return Browsers.all.first { $0.window === window }
    }

    /// Whether the event is under cover, and if so, the page told so. A
    /// `press` is under cover only where something lies on the page: the
    /// column's edge while it is away, and the column sliding back in,
    /// hold back the pointer's moves alone (Browser.covers).
    private func underCover(_ event: NSEvent, press: Bool = false) -> Bool {
        guard let window, event.window == nil || event.window === window,
              browser?.covers(self, at: event.locationInWindow, press: press) == true
        else {
            covered = false
            return false
        }
        guard !covered else { return true }
        covered = true
        // WebKit reads a pointer leaving as one more move, where it left:
        // told it left from far outside the page, nothing in the page is
        // under it any more, and the pointer goes back to an arrow.
        if let gone = NSEvent.enterExitEvent(
            with: .mouseExited, location: NSPoint(x: -10_000, y: -10_000), modifierFlags: [],
            timestamp: event.timestamp, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil
        ) {
            super.mouseExited(with: gone)
        }
        NSCursor.arrow.set()
        return true
    }

    /// Whether a move, an entry or a cursor update for the page is to go
    /// through: not under cover (see PointerGate).
    func hears(_ event: NSEvent) -> Bool { !underCover(event) }

    /// WebKit's tracking areas aren't the view's: their owner is an object of
    /// WebKit's own (WKMouseTrackingObserver) that hands each move straight
    /// to the page, past this view's mouseMoved. Each goes behind a gate of
    /// ours with the same rectangle and options, which asks the page first.
    private var gates: [PointerGate] = []

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        gateTrackingAreas()
    }

    /// WebKit draws the page in a view of its own, sized with this one, and
    /// AppKit puts a view it sizes on the screen's pixels as it is seen at
    /// that moment. A peek grows in from 97%, so that view was left a
    /// fraction of a pixel off once the peek was full size, and the page's
    /// text was soft until the window next changed size. Sized while seen
    /// scaled, a view meant to fill this one, off by no more than that
    /// rounding, gets this one's bounds, as at full size. Seen at its own
    /// size, AppKit's rounding stays: it puts a Split View side half a
    /// point wide on whole pixels. From upstream Search #1723.
    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { smartZoom.stop() }
        super.setFrameSize(newSize)
        if newSize.width >= 320, newSize.height >= 240, newSize != PageView.lastSize,
           Browsers.browser(for: window) != nil, !seenScaled {
            PageView.lastSize = newSize
        }
        for view in subviews where view.autoresizingMask.contains([.width, .height]) && view.frame != bounds {
            let off = [view.frame.minX - bounds.minX, view.frame.minY - bounds.minY,
                       view.frame.maxX - bounds.maxX, view.frame.maxY - bounds.maxY]
            if off.allSatisfy({ abs($0) < 1.5 }), seenScaled { view.frame = bounds }
        }
    }

    /// The size the last page in a browser window was given, which a tab's
    /// new page is made at until its stage sizes it (Tab.build). Not a small
    /// window's, the floating video's or an agent's: a tab is never that size.
    static var lastSize = NSSize(width: 1200, height: 800)

    /// Seen at another size than its own, as a peek is while it grows in.
    private var seenScaled: Bool {
        let seen = convert(bounds, to: nil).size
        return abs(seen.width - bounds.width) > 0.01 || abs(seen.height - bounds.height) > 0.01
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onLook?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        pullToRefresh.offer()
        gateTrackingAreas()
        // An agent's page out of the room, in your window as a tab of
        // yours: hidden again when that window is covered, as any page, so
        // a tab you took back doesn't keep running behind others (#713).
        // Watched on your stage, it is still the agent's, and still seen.
        if seenInRoom, let window, !PageRoom.holds(window), !AgentLab.shared.stages(self) {
            seenInRoom = false
            Web.occlusionDetection(self, enabled: true)
        }
        // Moved while your stage shows it: the stage's bar says so at once.
        AgentLab.shared.moved(self)
        // In sight now: a load waiting its turn starts (LoadTurns), and so
        // does a try at a site that couldn't be found (DNSRetry).
        if window != nil {
            LoadTurns.shared.shown(self)
            DNSRetry.shown(self)
            // Once the stage has given it its size too.
            DispatchQueue.main.async { [weak self] in self?.onSeen?() }
        }
        guard window != nil, onWindow != nil else { return }
        // Not in this very step: the stage puts the view in its window and
        // only then gives it its size, and a page asked to load before that
        // starts out laid out at no size.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            self.arrived()
        }
    }

    /// What is to be done once the view is in a window, and which wait that
    /// is: a timer left over from an earlier wait is no bound for this one.
    private var onWindow: (() -> Void)?
    private var waits: UInt64 = 0

    /// `then`, once this view is in a window, or after `limit` seconds with
    /// none — a view nobody is going to show still has to load.
    func whenInWindow(within limit: TimeInterval, _ then: @escaping () -> Void) {
        waits &+= 1
        let wait = waits
        onWindow = then
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { [weak self] in
            guard let self, self.waits == wait else { return }
            self.arrived()
        }
    }

    private func arrived() {
        guard let then = onWindow else { return }
        onWindow = nil
        then()
    }

    func gateTrackingAreas() {
        for area in trackingAreas {
            guard let owner = area.owner, owner !== self, !(owner is PointerGate) else { continue }
            let gate = PointerGate(page: self, target: owner as AnyObject)
            removeTrackingArea(area)
            // One WebKit has made again replaces our gate for the old one.
            for old in trackingAreas where old.options == area.options && (old.owner as? PointerGate)?.target === owner {
                removeTrackingArea(old)
            }
            addTrackingArea(NSTrackingArea(rect: area.rect, options: area.options, owner: gate, userInfo: area.userInfo))
            gates.append(gate)
        }
        // Gates whose area WebKit has since taken away go too.
        let live = Set(trackingAreas.compactMap { $0.owner as? PointerGate }.map(ObjectIdentifier.init))
        gates.removeAll { !live.contains(ObjectIdentifier($0)) }
    }

    override func mouseMoved(with event: NSEvent) {
        if underCover(event) { return }
        super.mouseMoved(with: event)
    }

    override func mouseEntered(with event: NSEvent) {
        if underCover(event) { return }
        super.mouseEntered(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        if underCover(event, press: true) { return }
        notePress()
        super.rightMouseDown(with: event)
    }

    /// A press about to reach the page, as AppKit has it: before the page
    /// hears of it, so a pop-under can't come before it (PopUnders.swift).
    private func notePress() {
        smartZoom.stop()
        PopupGestureRelay.tab(for: self)?.popupGesture.pressed()
    }

    /// The side buttons a mouse has for back and forward — button 3 and 4.
    /// No standard hands out that numbering; it's the X11 button order
    /// (0 left, 1 right, 2 middle, 3 back, 4 forward) that most mouse
    /// drivers settled on regardless, so it's what a mouse's own firmware
    /// is tuned to send.
    override func otherMouseDown(with event: NSEvent) {
        if underCover(event, press: true) { return }
        switch event.buttonNumber {
        case 3 where canGoBack: goBack()
        case 4 where canGoForward: goForward()
        default:
            notePress()
            super.otherMouseDown(with: event)
        }
    }

    /// Logi Options+ sends its Back/Forward buttons as a swipe, not buttons
    /// 3 and 4 — deltaX 1 for back, -1 for forward, as Safari reads it.
    override func swipe(with event: NSEvent) {
        if event.deltaX > 0, canGoBack { goBack() }
        else if event.deltaX < 0, canGoForward { goForward() }
        else { super.swipe(with: event) }
    }

    // MARK: - keys the page didn't use

    /// The keys lately handed to the page. WebKit sends a key the page didn't
    /// use back up the responder chain — the same event, a second time —
    /// where nothing takes it and macOS plays its "can't do that" sound.
    /// Editors that put the text in themselves (X's reply box, anything built
    /// on Draft.js) leave WebKit thinking their keys unused, and so does a
    /// game that moves on the arrows without saying so (#402). Safari keeps
    /// those quiet, and so does this view. The app's own shortcuts never get
    /// this far: its key monitor takes them before the page sees the key.
    ///
    /// Several, not the last one: WebKit answers a moment later, and keys
    /// pressed quickly — or held, repeating — arrive before the answer for
    /// the one before. Remembering only the last, every earlier key beeped.
    private var handed: [NSEvent] = []
    /// How many came back unused and were kept quiet, for the bench.
    static var quieted = 0

    override func keyDown(with event: NSEvent) {
        smartZoom.stop()
        if let index = handed.firstIndex(where: { PageView.same($0, event) }) {
            handed.remove(at: index)
            PageView.quieted += 1
            unused(event)
            return
        }
        handed.append(event)
        // A key the page did use never comes back: only the latest few are
        // kept, and none older than a couple of seconds.
        let now = event.timestamp
        handed.removeAll { now - $0.timestamp > 2 }
        if handed.count > 32 { handed.removeFirst(handed.count - 32) }
        super.keyDown(with: event)
    }

    /// A key that came back from the page unused. Escape stops a page still
    /// loading, as in Safari and Chrome (#748). Only once nothing wanted it:
    /// Lun's own Escape jobs (the field, find, a peek, a panel) took it
    /// before the page saw it, and a page that used it, to close its own
    /// pop-up, never hands it back. Also how a test presses it.
    func unused(_ event: NSEvent) {
        guard PageView.stopsLoading(event) else { return }
        if let tab = (navigationDelegate as? Browser)?.popupTab(for: self) {
            if tab.loading { tab.stop() }
        } else if isLoading {
            stopLoading()
        }
    }

    /// Escape alone stops a page; with ⌘, ⌥, ⌃ or ⇧ held it is some other
    /// key's.
    static func stopsLoading(_ event: NSEvent) -> Bool {
        event.type == .keyDown && event.keyCode == 53
            && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
    }

    /// The same key press: the event WebKit sends back is the one it was
    /// given, and no two presses share a timestamp.
    static func same(_ one: NSEvent, _ other: NSEvent) -> Bool {
        one === other || (one.timestamp == other.timestamp && one.keyCode == other.keyCode && one.type == other.type)
    }

    // MARK: - the first frame

    /// A web view that has never drawn is opaque white. In a dark window that
    /// is a flash of it between a link that opens a tab and the page arriving,
    /// so a fresh view starts unseen, over the window's own ground, and comes
    /// in once WebKit says there is something on it worth seeing.
    var unpainted: Bool { firstFrame != .shown }
    /// Laid out, and on its way to the window (showFirstFrame).
    var arriving: Bool { firstFrame == .presenting }
    /// The glow under the page until then (Hearth.swift).
    var hearth: HearthKeeper?

    private enum FirstFrame { case shown, held, presenting }
    private var firstFrame = FirstFrame.shown

    /// WebKit says when the first frame is only through names outside the
    /// public framework, so it is asked whether it answers to them first. One
    /// that doesn't gets a view shown straight away, as before.
    func holdForFirstFrame() {
        guard listen(for: PageView.firstFrame) else { return }
        firstFrame = .held
        alphaValue = 0
    }

    /// Which of its rendering progress events WebKit is to tell of.
    @discardableResult
    private func listen(for events: UInt) -> Bool {
        let observe = NSSelectorFromString("_setObservedRenderingProgressEvents:")
        guard responds(to: observe) else { return false }
        guard events != observed else { return true }
        observed = events
        typealias Setter = @convention(c) (AnyObject, Selector, UInt) -> Void
        unsafeBitCast(method(for: observe), to: Setter.self)(self, observe, events)
        return true
    }
    private var observed: UInt = 0

    /// In, quickly: the page is there, and the fade only covers the frame
    /// between WebKit laying it out and putting it on screen.
    ///
    /// It waits until that frame has reached the window. WebKit reports it a
    /// few frames earlier, and fading in then showed the view's blank white.
    func showFirstFrame() {
        guard firstFrame == .held else { return }
        firstFrame = .presenting
        afterNextPresentation { [weak self] in
            guard let self else { return }
            self.firstFrame = .shown
            self.onFirstFrame?()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Motion.duration(.reveal)
                self.animator().alphaValue = 1
            }
            self.hearth?.drawn()
        }
    }

    /// A web process that dies before it presents never answers, so the
    /// page comes in after a second regardless, rather than staying unseen.
    func afterNextPresentation(_ then: @escaping () -> Void) {
        let presented = NSSelectorFromString("_doAfterNextPresentationUpdate:")
        guard responds(to: presented) else { return then() }
        var done = false
        let once = { if !done { done = true; then() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { once() }
        typealias After = @convention(c) (AnyObject, Selector, @escaping @convention(block) () -> Void) -> Void
        unsafeBitCast(method(for: presented), to: After.self)(self, presented) { [self] in
            MainActor.assumeIsolated { Web.keepPastCallback(self) }
            DispatchQueue.main.async { once() }
        }
    }

    /// How long the page takes to fade in, and so how long a picture over it
    /// waits before it goes (see Tab.build).
    static var fadeIn: TimeInterval { Motion.duration(.reveal) }

    /// _WKRenderingProgressEventFirstVisuallyNonEmptyLayout — the moment
    /// Safari takes down the picture it shows while a page comes back.
    nonisolated static let firstFrame: UInt = 1 << 1

    // MARK: - there to read

    /// How far the load under way has come, told by the navigation delegate,
    /// and by Tab as WebKit starts and stops loading.
    private var arrival = PageArrival()
    /// What it comes to, for the loading line, which watches both: `dynamic`.
    @objc dynamic private(set) var readable = false
    @objc dynamic private(set) var loadNumber = 0
    /// Where the line was when the tab was left with its page still to come:
    /// it goes on from there when you are back.
    var lineLeft = 0.0

    func arrive(_ step: (inout PageArrival) -> Void) {
        step(&arrival)
        if loadNumber != arrival.load || !arrival.waits { lineLeft = 0 }
        if loadNumber != arrival.load { loadNumber = arrival.load }
        if readable != arrival.readable { readable = arrival.readable }
        // WebKit measures the page's text and what it has covered only for
        // who asks, at every layout and drawing: asked only while it counts.
        listen(for: arrival.waits ? PageView.firstFrame | PageView.filled : PageView.firstFrame)
    }

    /// _WKRenderingProgressEventFirstPaintWithSignificantArea and
    /// …DidRenderSignificantAmountOfText: enough drawn in the window's upper
    /// and its lower half, so not a header alone, or 3000 letters of text.
    nonisolated static let filled: UInt = 1 << 2 | 1 << 7

    // MARK: - two fingers sideways

    private enum Axis { case across, down }

    private var sideways: CGFloat = 0
    private var gatheredX: CGFloat = 0
    private var gatheredY: CGFloat = 0
    private var axis: Axis?
    /// Which way the gesture set off, decided once and kept. Turning round
    /// mid-swipe pulls the disc back; it never becomes the other disc.
    private var back = true
    /// The page's word on whether this swipe is its own. Nil until it says.
    private var free: Bool?
    /// The page itself has said so this gesture, rather than its silence
    /// being taken for a word (see tell).
    private var answered = false
    /// The page was told to listen to the wheel for this gesture (armSwipe),
    /// and where on it the fingers were then, in its own points.
    private var listening = false
    private var swipePoint = CGPoint.zero
    private var swipeBegan = Date.distantPast
    /// The frames that have said they are there, each with its name for the
    /// document it had then (Swipe.watch). One that is gone, or has another
    /// document, is dropped the next time it is told of a swipe.
    private(set) var frames: [(info: WKFrameInfo, id: Double)] = []
    private var asked: Date?
    /// Already went somewhere, or was refused: nothing more this gesture.
    private var spent = false
    /// The page said this gesture is its own, at any point — even after the
    /// fingers lifted, which is when a busy page's word can arrive.
    private var refused = false
    /// When the page last said a sideways scroll was its own. A gesture
    /// begun within a moment of that is the same scrolling going on (the
    /// page repeats itself at most ten times a second, see Swipe.watch).
    private var lastTaken: Date?
    /// When the page last scrolled up or down under the fingers or in the
    /// glide after them. A gesture begun within a moment of that is the same
    /// scrolling going on: a fast flick down that drifts sideways at its
    /// start went back a page (#1389). Safari reads it as scrolling too.
    private var scrolledDown: Date?
    /// This gesture began while the page was still scrolling (scrolledDown):
    /// only a plainly sideways one is a swipe, and never a mere flick.
    private var afterScroll = false
    /// The furthest the fingers have been this gesture. Letting go counts
    /// only near it: drawn back `giveBack` from there, the swipe is off, so
    /// taking it back is a shorter move than making it (#1389).
    private var peak: CGFloat = 0
    private var armedNow = false
    private var showing = false
    private var going = false
    /// Let go and counted, the page yet to say whether it was its own.
    private var released = false
    /// Another page came under the fingers: it stands upright for the rest
    /// of this gesture (`standUp`).
    private var upright = false
    /// ⌘ held while swiping: letting go opens that page in a new tab and
    /// this one stays where it is (#722).
    private var inNewTab = false
    /// This gesture went back or forward. The glide that follows the fingers
    /// lifting arrives after the page has gone, and WebKit hands it to the
    /// page coming back: it pulled that page sideways past its edge, where it
    /// stayed, and scrolled it away from where it was being put back (a
    /// GitHub list came back 181 points to the side and 961 short of where it
    /// was left). So the glide goes to no page at all.
    private var went = false
    /// A link or an address on its way, whose page hasn't come yet: until it
    /// does, the page on screen is still WebKit's current one. Going back
    /// would step past it, and on a tab's first page there is no back at all.
    /// Then a swipe back stops the load, and you stay where you are. Not a
    /// reload, or a step through the history: `startsNewPage` is which kind
    /// the load was allowed as (Browser, the navigation delegate).
    var pendingPage: WKNavigation?
    var startsNewPage = false
    private var canStopForBack: Bool { pendingPage != nil && isLoading && backForwardList.currentItem != nil }
    private var canSwipeBack: Bool { canGoBack || leave != nil || canStopForBack }
    private var pulls = 0
    /// Armed and held there: in a moment the disc becomes the list of pages
    /// that way, and moving the fingers up or down picks one (as in Dia).
    private var holding: DispatchWorkItem?
    private var stops: [Stop]?
    private var items: [WKBackForwardListItem] = []
    private var picked = 0
    /// How far the fingers have gone up (or down, below nought) since the
    /// last step through the list.
    private var climbed: CGFloat = 0
    /// Settings › General › Hold a swipe to pick from history. Off unless
    /// asked for; off, a held swipe is a swipe like any other.
    static var holdsHistory = false
    /// How long armed before the list, and how far up or down a step is.
    private static let hold: TimeInterval = 0.45
    private static let step: CGFloat = 22

    /// How far the fingers travel before letting go means it. It was 110,
    /// and going back took a long reach across the trackpad — "too far",
    /// people said; Safari goes on less.
    /// The disc's ring closes at the same one (Pull.grown).
    nonisolated static let arm: CGFloat = 70
    /// A quick flick goes too, short of that, as it does in Safari: at least
    /// this far, within `flickTime` of setting off.
    private static let flick: CGFloat = 30
    private static let flickTime: TimeInterval = 0.25
    /// Drawn back this far from the furthest point, letting go goes nowhere.
    private static let giveBack: CGFloat = 20
    /// How long after the page last scrolled up or down a new gesture still
    /// counts as that scrolling, and how much more sideways than up or down
    /// it then has to set off to be a swipe.
    private static let scrollingOn: TimeInterval = 0.4
    private static let plainlySideways: CGFloat = 3
    /// Less than this and there is nothing to show yet — or nothing left to.
    private static let show: CGFloat = 6

    // MARK: - two fingers together

    // The pinch itself is WebKit's own: during the gesture it scales the
    // rendered layers on the GPU around the fingers and only lays the page
    // out again once they lift. Doing the same from here — a real change of
    // scale on every event — was measured at a few frames a second, and the
    // public `setMagnification(_:centeredAt:)` ignores its point and resets
    // the scroll besides, so the pinch stays with WebKit. What is handled
    // here is the one-shot gesture WebKit does not do well on its own.

    /// Two fingers, tapped twice: the block under them fills the width, the
    /// way Safari's smart zoom does; tapped again, the page is back at its
    /// own size with the same spot still under the fingers. The page picks
    /// the block — it is the only one that knows where a column ends.
    override func smartMagnify(with event: NSEvent) {
        guard allowsMagnification else {
            super.smartMagnify(with: event)
            return
        }
        smartZoom.tap(at: convert(event.locationInWindow, from: nil))
    }

    /// The move from the one size to the other (SmartZoom.swift).
    private(set) lazy var smartZoom = SmartZoom(self)

    /// Where a smart zoom should land: the scale that fits the block under
    /// the fingers to the width, and the scroll that puts it there with the
    /// tapped spot at the same height. Zoomed in already, it is the way back.
    /// Scroll positions are CSS pixels of the whole page — `window.scrollTo`
    /// moves the magnified view here even on a page whose own overflow is
    /// hidden — and they are read before the scale changes, since the
    /// change itself sends the scroll to the corner.
    static func smart(x: CGFloat, y: CGFloat, scale: CGFloat, width: CGFloat) -> String {
        """
        (function (x, y, s, W) {
          var ox = visualViewport.pageLeft, oy = visualViewport.pageTop;
          var cx = x / s, cy = y / s;
          if (s > 1.05) {
            return JSON.stringify({ ox: ox, oy: oy, scale: 1, x: Math.max(0, ox + cx - x), y: Math.max(0, oy + cy - y) });
          }
          var el = document.elementFromPoint(cx, cy);
          if (!el) return null;
          // The innermost block wide enough to be a column of something — a
          // paragraph's column, a card, a feed — rather than the whole page's
          // layout, which is what walking up to a wide ancestor finds.
          var vw = W / s, best = null, enough = Math.max(240, vw * 0.2);
          for (var e = el; e && e !== document.documentElement; e = e.parentElement) {
            var r = e.getBoundingClientRect();
            if (r.width < 80 || r.height < 16) continue;
            var d = getComputedStyle(e).display;
            if (d === 'inline' || d === 'contents') continue;
            if (!best) best = r;
            if (r.width >= enough) { best = r; break; }
          }
          if (!best) best = el.getBoundingClientRect();
          var pad = 12;
          var target = Math.max(1, Math.min(3, W / (best.width + 2 * pad)));
          if (target < 1.15) target = Math.min(3, s * 2);
          return JSON.stringify({
            ox: ox, oy: oy, scale: target,
            x: Math.max(0, ox + best.left - pad),
            y: Math.max(0, oy + cy - y / target)
          });
        })(\(x), \(y), \(scale), \(width))
        """
    }

    /// A mouse wheel's notches eased over a few frames (WheelGlide.swift).
    private(set) lazy var glider = WheelGlide(self)

    /// ⌘ and a notch of the wheel zoom the page (WheelZoom.swift).
    private(set) lazy var wheelZoom = WheelZoom(self)

    /// Pulled down past its top, the page is loaded again (PullToRefresh.swift).
    private(set) lazy var pullToRefresh = PullToRefresh(self)

    /// A step of a glided notch, straight to WebKit: it is no swipe.
    func glide(_ event: NSEvent) {
        super.scrollWheel(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        onTouch?()
        pullToRefresh.felt(event.phase)
        // Not the fingers that tapped twice, still resting there or lifting.
        if event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 { smartZoom.stop() }
        if wheelZoom.take(event) { return }
        if WheelGlide.on {
            if stops == nil, glider.take(event) { return }
            // Fingers on a trackpad take over from what is left of a notch,
            // or the page got both at once. The trackpad's own glide is
            // no fingers.
            if event.hasPreciseScrollingDeltas, event.momentumPhase == [] { glider.stop() }
        }
        if event.phase == .mayBegin || event.phase == .began {
            went = false
            Swipe.calm(self)
        }
        if went, event.momentumPhase != [] { return }
        // Up or down, by hand or in the glide after it (see scrolledDown).
        let gliding = event.momentumPhase != []
        let upOrDown = abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)
        if axis == .down && (event.phase == .changed || event.phase == .ended) || gliding && (axis == .down || upOrDown) {
            scrolledDown = Date()
        }
        // The first event that leans sideways has the page listen to the
        // wheel, and before the page gets that event: a grid that takes the
        // start of a gesture and lets the rest go at its edge is only then
        // heard taking it. One that goes up or down never does (armSwipe).
        let leans = !gliding && Swipe.followsTheMac && (canSwipeBack || canGoForward)
            && abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            && (event.phase == .began || event.phase == .changed && !spent && axis == nil && !listening)
        if leans { armSwipe(at: convert(event.locationInWindow, from: nil)) }
        // The page gets every event first and scrolls as it always did. The
        // swipe is only read, never taken — except while its list is open,
        // when up and down are picking a page, not scrolling this one. The
        // gesture's end still reaches the page, which saw it begin.
        if stops == nil || event.phase == .ended || event.phase == .cancelled {
            super.scrollWheel(with: event)
        }
        // Only a live trackpad gesture — not its glide afterwards, and not a
        // mouse wheel, which has no beginning or end to speak of.
        guard !gliding else { return }
        // And only while the Mac says a swipe may go between pages.
        guard Swipe.followsTheMac else { return }

        switch event.phase {
        case .mayBegin, .began:
            sideways = 0
            gatheredX = 0
            gatheredY = 0
            axis = nil
            free = nil
            answered = false
            listening = leans
            asked = nil
            spent = false
            refused = lastTaken.map { Date().timeIntervalSince($0) < 0.15 } ?? false
            afterScroll = scrolledDown.map { Date().timeIntervalSince($0) < PageView.scrollingOn } ?? false
            peak = 0
            armedNow = false
            showing = false
            inNewTab = event.modifierFlags.contains(.command)
            holding?.cancel()
            holding = nil
            stops = nil
            items = []
            // A disc still on its way out belongs to the last gesture. It is
            // already invisible; it is only taken off the stage so the next
            // one arrives fresh rather than fading back in.
            pulls += 1
            upright = false
            // One the page never answered for too: it is asked no more, and
            // its disc would stay, dark, until the next swipe, over a page
            // still leaning.
            if going || released {
                going = false
                released = false
                onPull?(nil)
                stage?.lean(by: 0)
            }
            // Its first event can have moved already.
            if event.phase == .began { track(event) }
        case .changed:
            if leans { listening = true }
            track(event)
        case .ended:
            inNewTab = event.modifierFlags.contains(.command)
            release()
        case .cancelled:
            spent = true
            settle(nil)
        default:
            break
        }
    }

    /// A move of the fingers: which way the gesture goes, and how far.
    private func track(_ event: NSEvent) {
        guard !spent else { return }
        sideways += event.scrollingDeltaX
        inNewTab = event.modifierFlags.contains(.command)
        if stops != nil {
            climb(event)
            tell()
            return
        }
        gatheredX += abs(event.scrollingDeltaX)
        gatheredY += abs(event.scrollingDeltaY)
        // A few points in, the gesture has shown which way it means to go.
        // Only a clearly sideways one is read further, and only for as long
        // as it is one: a scroll down a grid that wobbled sideways as it set
        // off went back a page (Search #2636).
        guard gatheredX + gatheredY > 6 else { return }
        guard gatheredX > gatheredY * (afterScroll ? PageView.plainlySideways : 1.3) else {
            axis = .down
            scrolledDown = Date()
            spent = true
            if showing { settle(nil) }
            return
        }
        if axis == nil {
            axis = .across
            back = sideways > 0
            // Nowhere to go that way, or the page was scrolling sideways
            // a moment ago: nothing to show, and nothing more to read
            // from this gesture.
            if refused || (back ? !canSwipeBack : !canGoForward) {
                spent = true
                return
            }
            asked = Date()
        }
        tell()
    }

    /// The page has said whether the swipe would scroll something.
    func answer(free yes: Bool) {
        // Not while scrolling up or down: that a grid took that says nothing
        // of the sideways gesture after it.
        guard axis != .down else { return }
        if !yes {
            lastTaken = Date()
            refused = true
        }
        guard !spent else { return }
        answered = true
        guard yes else {
            free = false
            spent = true
            settle(nil)
            return
        }
        guard free == nil else { return }
        free = true
        tell()
    }

    /// Back from the first page, where that means leaving.
    private var leaves: Bool { back && !canGoBack && leave != nil && !canStopForBack }

    /// Not from inside the event: leaving closes the window this view is in,
    /// and the page with it.
    private func leaveSoon() {
        DispatchQueue.main.async { [weak self] in self?.leave?() }
    }

    /// Only the distance in the direction it set off in. Past the origin the
    /// other way is just nought.
    private var travel: CGFloat { max(0, back ? sideways : -sideways) }

    private func tell() {
        let travel = travel
        peak = max(peak, travel)
        if free == nil, magnification <= 1, let asked, Date().timeIntervalSince(asked) > 0.18 {
            // A page that never answers — a PDF, a page that failed to load —
            // still has to be leavable by hand. Pinched in, silence says
            // nothing of that: a busy page is panned all the same, and the
            // disc came out over it. Letting go still asks (Search #2850).
            free = true
        }
        guard free == true else { return }

        // Drawn all the way back, the disc goes; drawn out again, it returns.
        // Nothing is decided until the fingers lift.
        guard travel >= PageView.show else {
            if showing { settle(nil) }
            return
        }

        // Armed only near the furthest the fingers went: drawn back a little
        // from there, it lets go of the page (the lighter tap says so).
        let armed = travel >= PageView.arm && travel > peak - PageView.giveBack
        if PageView.holdsHistory, stops == nil, armed != armedNow {
            holding?.cancel()
            holding = nil
            if armed {
                let hold = DispatchWorkItem { [weak self] in self?.openList() }
                holding = hold
                DispatchQueue.main.asyncAfter(deadline: .now() + PageView.hold, execute: hold)
            }
        }
        if armed != armedNow, stops == nil {
            // Two different taps: one for reaching it, a lighter one for
            // stepping back from it, so you know without looking that
            // letting go now is safe.
            Touch.tap(armed ? .latch : .unlatch)
        }
        armedNow = armed
        settle(Pull(back: back, travel: travel, armed: armed, going: false, stops: stops, picked: picked, leaves: leaves,
                    newTab: inNewTab && !leaves))
    }

    /// ⌘ pressed or let go of mid-swipe: the disc says so at once, without
    /// waiting for the fingers to move.
    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        let held = event.modifierFlags.contains(.command)
        guard showing, !going, !released, held != inNewTab else { return }
        inNewTab = held
        tell()
    }

    /// Held long enough: the pages that way, nearest to the fingers — at the
    /// bottom going back, at the top going forward — and that one picked.
    private func openList() {
        holding = nil
        guard !spent, armedNow, stops == nil else { return }
        let list = back ? Array(backForwardList.backList.suffix(8)) : Array(backForwardList.forwardList.prefix(8))
        guard list.count >= 2 else { return }
        items = list
        stops = list.map { Stop(title: $0.title ?? "", url: $0.url) }
        picked = back ? list.count - 1 : 0
        climbed = 0
        Touch.tap(.latch)
        tell()
    }

    /// Through the list a step at a time, the list sliding with the fingers
    /// under a light that stays put, as in Dia: down brings the row above
    /// under it — further back, or nearer going forward — and up the row
    /// below. With natural scrolling the deltas run with the fingers,
    /// without it against them.
    private func climb(_ event: NSEvent) {
        guard let stops else { return }
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        climbed += -sign * event.scrollingDeltaY
        var moved = false
        while climbed >= PageView.step, picked < stops.count - 1 {
            picked += 1
            climbed -= PageView.step
            moved = true
        }
        while climbed <= -PageView.step, picked > 0 {
            picked -= 1
            climbed += PageView.step
            moved = true
        }
        // At either end, the fingers going on further count for nothing.
        climbed = max(-PageView.step, min(PageView.step, climbed))
        if moved { Touch.tap(.notch) }
    }

    private func release() {
        defer { spent = true }
        // Let go before the list came: it doesn't come now.
        holding?.cancel()
        holding = nil
        let near = travel > peak - PageView.giveBack
        let flicked = !afterScroll && travel >= PageView.flick && near
            && (asked.map { Date().timeIntervalSince($0) <= PageView.flickTime } ?? false)
        // A flick can be over before the page has said anything: then it is
        // for the page's last word, below, to say.
        guard !spent, !refused, asked != nil, free != false, travel >= PageView.arm && near || flicked || stops != nil else {
            settle(nil)
            return
        }
        // The hand is answered first, in the frame it let go in.
        letGo()
        // The glide is not the page's either way (see `went`).
        went = true
        let gesture = pulls
        let pending = pendingPage, current = backForwardList.currentItem
        // The page has the last word. WebKit scrolls a sideways box before
        // the page hears of the wheel event, and a page busy with each one —
        // a large Google Sheet — answers long after the fingers have lifted:
        // it was taken for a page with nothing to say, and the swipe went
        // back instead of scrolling the grid (#1219, #1184). Asked once
        // more, it answers after every wheel event it was sent, and says
        // which were its own. One that has said nothing at all, silent or
        // swiped before it could hear, is asked what is under the fingers.
        heard(check: !answered, deltaX: back ? -1 : 1, refuseOnTimeout: free == nil) { [weak self] taken in
            guard let self, pulls == gesture else { return }
            // The page on its way can have come meanwhile: then back is back
            // to the one that was on screen. Anything else that changed, a
            // load stopped or another begun, is no longer what was swiped.
            let came = pending != nil && pendingPage == nil && backForwardList.currentItem !== current
            guard !refused, !taken, pendingPage === pending || came else {
                // Its own after all: the rest of the glide is the page's.
                went = false
                settle(nil)
                return
            }
            go()
        }
    }

    /// Let go, and it counts: the disc turns to ink at once, before the page
    /// is asked anything. Asked first, the disc stood as it was until the
    /// page answered, up to a second on a busy one, and people swiped again.
    /// The page keeps its lean meanwhile, and stands up as the disc leaves.
    private func letGo() {
        released = true
        settle(Pull(back: back, travel: travel, armed: armedNow, going: false, released: true, stops: stops, picked: picked,
                    leaves: leaves, newTab: inNewTab && !leaves))
    }

    /// Another page has come under the fingers: it isn't the one they were
    /// leaning on, and arrives standing still.
    func standUp() {
        upright = true
        stage?.lean(by: 0)
    }

    /// Where this page is on show. Kept unseen there, on a call behind
    /// another tab, it isn't its to move.
    private var stage: StageView? { (superview as? StageView).flatMap { $0.shows(self) ? $0 : nil } }

    /// Out of the window in the middle of a swipe (its tab closed, put
    /// behind another, torn out): the gesture's end never comes here, and
    /// its disc would be over the page when it is next shown.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        smartZoom.stop()
        guard newWindow == nil, showing || released, !going else { return }
        spent = true
        // The stage has put the page upright itself. The disc after this
        // turn: this one can be SwiftUI's own update of the stage.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.spent, !self.going else { return }
            self.settle(nil)
        }
    }

    private func go() {
        going = true
        released = false
        let elsewhere = inNewTab && !leaves
        settle(Pull(back: back, travel: travel, armed: true, going: true, stops: stops, picked: picked, leaves: leaves,
                    newTab: elsewhere))
        if elsewhere, let url = swipedTo() {
            onOpenStep?(url, NSEvent.modifierFlags.contains(.shift))
        } else if stops != nil, items.indices.contains(picked) {
            let item = items[picked]
            afterTheBounce { [weak self] in self?.go(to: item) }
        } else if back, canStopForBack {
            // With ⌘ there is nothing to open: back is the page you are on.
            if !elsewhere { stopLoading() }
        } else if leaves {
            leaveSoon()
        } else if back {
            afterTheBounce { [weak self] in self?.goBack() }
        } else {
            afterTheBounce { [weak self] in self?.goForward() }
        }
        pulls += 1
        let mine = pulls
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.swipeGone) { [weak self] in
            guard let self, pulls == mine else { return }
            going = false
            settle(nil)
        }
    }

    /// Where the swipe let go goes: the page picked in its list, or one step.
    private func swipedTo() -> URL? {
        if stops != nil, items.indices.contains(picked) { return items[picked].url }
        return back ? backForwardList.backItem?.url : backForwardList.forwardItem?.url
    }

    /// The page's every frame told to listen to the wheel until a while
    /// after the last sideways event (Swipe.watch). Only a gesture that may
    /// be a swipe needs the page's word, and a page that listens all the time
    /// pays for every scroll up and down. Told on and off for each gesture it
    /// would pay more still: WebKit makes its map of who listens again each
    /// time.
    private func armSwipe(at point: CGPoint) {
        swipePoint = CGPoint(x: point.x / pageZoom, y: point.y / pageZoom)
        swipeBegan = Date()
        let arm = "window.__officeSwipeArm && window.__officeSwipeArm"
        // At once, so that the page and the frames in it are told before the
        // event reaches them.
        evaluateJavaScript("\(arm)(2000, \(swipePoint.x), \(swipePoint.y)); 0", in: nil, in: Web.world) { _ in }
        for (info, id) in frames {
            evaluateJavaScript("\(arm)(2000); \(arm).id || 0", in: info, in: Web.world) { [weak self] result in
                let there = (try? result.get()) as? Double
                MainActor.assumeIsolated {
                    if there != id { self?.frames.removeAll { $0.id == id } }
                }
            }
        }
    }

    /// A frame has loaded a document, or had one back (Swipe.watch).
    func met(_ frame: WKFrameInfo, id: Double) {
        frames.removeAll { $0.id == id }
        frames.append((frame, id))
        // A page that keeps making new ones, and is never swiped.
        if frames.count > 200 { frames.removeFirst() }
    }

    /// Once the page has said all it has to about the wheel events it was
    /// sent: its answers come back in order, ahead of this one. A page that
    /// can't answer — a PDF, a page that failed — or that is stuck for a
    /// second is not waited on longer. `check`: the page hasn't said a word,
    /// so what is under the fingers is looked at. Then told whether the swipe
    /// is the page's after all, or a frame's in it, which `refuseOnTimeout`
    /// says for one that is stuck.
    private func heard(check: Bool, deltaX: Double, refuseOnTimeout: Bool, _ then: @escaping (Bool) -> Void) {
        final class Word { var said = false, overFrame = false, slid = false, left = 0 }
        let word = Word()
        let finish = { (taken: Bool) in
            guard !word.said else { return }
            word.said = true
            then(taken)
        }
        // Over a frame: its own once one of them has moved something, free
        // once none of them has.
        let weigh = {
            guard word.overFrame, word.slid || word.left == 0 else { return }
            finish(word.slid)
        }
        // A page on its way takes the timers of the one on screen with it as
        // it comes: that one is asked at once, and what it says of the last
        // wheel events is waited for here.
        let waitsHere = pendingPage != nil
        let asked: [String: Any] = ["check": check, "x": Double(swipePoint.x), "y": Double(swipePoint.y), "dx": deltaX,
                                    "waits": !waitsHere]
        callAsyncJavaScript(Swipe.heard, arguments: asked, in: nil, in: Web.world) { result in
            let said = (try? result.get()) as? [String: Bool] ?? [:]
            MainActor.assumeIsolated {
                let listen = {
                    guard said["taken"] != true, said["frame"] == true else { return finish(said["taken"] == true) }
                    word.overFrame = true
                    weigh()
                }
                guard waitsHere else { return listen() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { listen() }
            }
        }
        word.left = frames.count
        let since: [String: Any] = ["since": swipeBegan.timeIntervalSince1970 * 1000, "waits": !waitsHere]
        for (info, _) in frames {
            callAsyncJavaScript(Swipe.slid, arguments: since, in: info, in: Web.world) { result in
                let slid = (try? result.get()) as? Bool ?? false
                MainActor.assumeIsolated {
                    word.left -= 1
                    word.slid = word.slid || slid
                    weigh()
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { finish(refuseOnTimeout) }
    }

    /// Pinched in, the sides still bounce (Swipe.calm), and a swipe back
    /// from the left edge is a pull past it. A step within the same page —
    /// a #footnote, a #section, an address the page changed — taken while
    /// that stretch is still out, or on its way back, has WebKit drop the
    /// scroll position it would restore and leave the stretch where it was:
    /// the page sat 50 to 60 points past its edge, with a blank strip down
    /// that side, and at the footnote rather than where you were (#842). So
    /// the step waits until the page is back inside its edges, which a
    /// stretch let go of takes about a quarter of a second, and a beat
    /// more; never longer than a second. At its own size nothing bounces,
    /// and it goes at once.
    private func afterTheBounce(_ step: @escaping () -> Void, waited: Int = 0, inside: Bool = false) {
        guard magnification > 1, waited < 20 else { step(); return }
        evaluateJavaScript(PageView.inside, in: nil, in: .defaultClient) { [weak self] result in
            guard let self else { return }
            // A page that can't answer is not held up.
            let now = (try? result.get()) as? Bool ?? true
            if now, inside { step(); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.afterTheBounce(step, waited: waited + 1, inside: now)
            }
        }
    }

    /// Whether what is on screen is inside the page's edges, sideways.
    private static let inside = """
    (function () {
      var v = window.visualViewport, d = document.documentElement;
      if (!v || !d) return true;
      var wide = Math.max(d.scrollWidth, d.clientWidth);
      return v.pageLeft > -0.5 && v.pageLeft + v.width < wide + 0.5;
    })()
    """

    private func settle(_ pull: Pull?) {
        if pull == nil {
            holding?.cancel()
            holding = nil
            stops = nil
            items = []
            released = false
        }
        showing = pull != nil
        onPull?(pull)
        // The page with the disc, in the same frame.
        stage?.lean(by: upright ? 0 : pull?.lean ?? 0)
    }

}

/// The owner of one of a page's tracking areas in place of WebKit's own:
/// it hands WebKit's object each move, entry and cursor update the page
/// hears, and keeps back those under a peek or the column (idea 418).
/// Leaving always goes through, so nothing stays lit up.
final class PointerGate: NSResponder {
    private weak var page: PageView?
    private(set) weak var target: AnyObject?

    init(page: PageView, target: AnyObject) {
        self.page = page
        self.target = target
        super.init()
    }

    required init?(coder: NSCoder) { nil }

    private func pass(_ selector: Selector, _ event: NSEvent, always: Bool = false) {
        guard let target, target.responds(to: selector) else { return }
        if !always, let page, !page.hears(event) { return }
        _ = target.perform(selector, with: event)
    }

    /// The page in the window's title bar keeps the window still while the
    /// pointer is over it there (DragStrip.Strip.holdForPage, idea 935).
    private func aim(_ event: NSEvent) {
        guard let page, event.window == nil || event.window === page.window else { return }
        DragStrip.Strip.holdForPage(page, at: event.locationInWindow)
    }

    override func mouseMoved(with event: NSEvent) { aim(event); pass(#selector(NSResponder.mouseMoved(with:)), event) }
    override func mouseEntered(with event: NSEvent) { aim(event); pass(#selector(NSResponder.mouseEntered(with:)), event) }
    override func cursorUpdate(with event: NSEvent) { pass(#selector(NSResponder.cursorUpdate(with:)), event) }
    override func mouseExited(with event: NSEvent) {
        DragStrip.Strip.releaseForPage(page?.window)
        pass(#selector(NSResponder.mouseExited(with:)), event, always: true)
    }
}

/// Carries the page's scroll position back to its tab.
///
/// A content controller holds its handlers strongly, so this stands between the
/// two rather than the tab registering itself — otherwise a closed tab is kept
/// alive by the very page it was told to stop showing.
final class ScrollRelay: NSObject, WKScriptMessageHandler {
    static let name = "officeScroll"

    // Made when the first page says it is ready. Little windows and peeks
    // have views of their own, so the setting is told to every page there is.
    @MainActor private static let readingChanges = Shared.prefs.$showsReading
        .removeDuplicates()
        .dropFirst()
        .sink { on in
            for page in Web.pages.allObjects { page.evaluateInSearch(listen(reading: on)) }
        }

    weak var tab: Tab?

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let body = message.body as? [String: Any] else { return }
        if let side = body["side"] as? String {
            MainActor.assumeIsolated {
                if side == "here" {
                    (message.webView as? PageView)?.met(message.frameInfo, id: body["id"] as? Double ?? 0)
                    return
                }
                guard let page = tab?.built else { return }
                // A frame in a page pinched in knows its own boxes, not how
                // far the page can still be panned: it can keep a swipe,
                // but only the page can let one go.
                if side == "free", page.magnification > 1, !message.frameInfo.isMainFrame { return }
                page.answer(free: side == "free")
            }
            return
        }
        if let way = body["zoom"] as? Int {
            MainActor.assumeIsolated { tab?.built?.wheelZoom.unwanted(closer: way > 0) }
            return
        }
        MainActor.assumeIsolated {
            _ = ScrollRelay.readingChanges
            let screens = body["screens"] as? Double
            if let y = body["y"] as? Double, let ceiling = body["max"] as? Double {
                let first = body["first"] as? Bool ?? false
                let echo = body["echo"] as? Bool ?? false
                tab?.scrolled(to: y, of: ceiling, screens: screens, first: first, echo: echo)
            } else if let screens {
                tab?.measured(screens: screens)
            }
            // A new document, or one back from WebKit's back/forward cache,
            // which can have missed a change while it was away: it starts
            // quiet, and is told whether it is wanted.
            if body["ready"] as? Bool == true {
                let reading = Shared.prefs.showsReading, together = tab?.scrollsTogether ?? false
                if reading || together {
                    message.webView?.evaluateInSearch(ScrollRelay.listen(reading: reading, together: together))
                }
            }
        }
    }

    /// Whether a page says where it is as it scrolls: for the reading fill,
    /// for Scroll Together, or for neither. What isn't given stays as it was.
    static func listen(reading: Bool? = nil, together: Bool? = nil) -> String {
        var said: [String] = []
        if let reading { said.append("reading: \(reading)") }
        if let together { said.append("together: \(together)") }
        return "window.__officeScrollListen && window.__officeScrollListen({ \(said.joined(separator: ", ")) }); 0"
    }

    /// Run in a page that follows the one beside it (Browser.scrollTogether):
    /// down by `dy` at once, whatever the page's own scroll-behavior, and
    /// marked where that left it, for the page's next word to be known as
    /// an echo. Not marked when it could go no further: nothing will be
    /// said of a scroll that didn't happen, and a mark left standing would
    /// swallow your own next one that ended there.
    static func follow(by dy: Double) -> String {
        """
        (function () {
          var was = window.scrollY;
          window.scrollBy({ top: \(dy), left: 0, behavior: 'instant' });
          if (window.scrollY !== was) window.\(mark) = window.scrollY;
        })(); 0
        """
    }

    /// Where Scroll Together last put a page, kept on its window in
    /// Search's own world, out of the page's sight.
    static let mark = "__officeTogether"

    /// Says where the page is at most once a frame, and passively, so a page
    /// that scrolls smoothly without us keeps scrolling smoothly with us; and
    /// only while the reading fill or Scroll Together wants it (#994): each
    /// word can lay the page out and wakes the app's main thread. How tall
    /// the page is, for the tab switcher, is said as it loads and changes
    /// size, whatever is on.
    static let script = """
    (function () {
      var relay = window.webkit.messageHandlers.\(name);
      var frame = null, reading = false, together = false, listening = false, lastSize = -1;
      function height() { return document.documentElement.scrollHeight || 0; }
      function screens(tall) { return tall / Math.max(1, window.innerHeight); }
      function measure(ready) {
        var size = screens(height());
        var rounded = Math.round(Math.max(1, size) * 10);
        if (!ready && rounded === lastSize) return;
        lastSize = rounded;
        relay.postMessage({ screens: size, ready: ready });
      }
      // Whether a hand has been on this document: a wheel, a key, a press.
      // Until one has, what moves it is the page settling in — its place
      // put back after a reload or Back, a #place gone to, its own script —
      // and its word of that says where it is, not that it was moved (see
      // Tab.step). Asked only until the first.
      var hand = false;
      var hands = ['wheel', 'keydown', 'mousedown', 'touchstart'];
      function touched() {
        hand = true;
        hands.forEach(function (kind) { window.removeEventListener(kind, touched, true); });
      }
      hands.forEach(function (kind) { window.addEventListener(kind, touched, { capture: true, passive: true }); });
      function tell(first) {
        var tall = height();
        var y = window.scrollY || document.documentElement.scrollTop || 0;
        var ceiling = Math.max(1, tall - window.innerHeight);
        // Where Scroll Together last put this page (see follow): still
        // there, this scroll was that one, not yours.
        var put = window.\(mark);
        window.\(mark) = null;
        var echo = put != null && Math.abs(y - put) < 1;
        relay.postMessage({ y: y, max: ceiling, screens: screens(tall), first: !!first || !hand, echo: echo });
      }
      function onScroll() {
        if (frame !== null) return;
        frame = requestAnimationFrame(function () { frame = null; tell(false); });
      }
      // Its first word once on says where it is, not that it moved.
      function listen(said) {
        if ('reading' in said) reading = !!said.reading;
        if ('together' in said) together = !!said.together;
        var on = reading || together;
        if (on === listening) return;
        listening = on;
        if (on) {
          window.addEventListener('scroll', onScroll, { passive: true });
          tell(true);
        } else {
          window.removeEventListener('scroll', onScroll);
          if (frame !== null) cancelAnimationFrame(frame);
          frame = null;
        }
      }
      window.__officeScrollListen = listen;
      window.addEventListener('resize', function () { measure(false); }, { passive: true });
      // What loads late can make the page taller with no resize of the window.
      var sizes = new ResizeObserver(function () { measure(false); });
      sizes.observe(document.documentElement);
      if (document.body) sizes.observe(document.body);
      // Back from the back-forward cache, the page starts over where it is,
      // quiet until told again what is on.
      window.addEventListener('pageshow', function (e) {
        if (e.persisted) { listen({ reading: false, together: false }); measure(true); }
      });
      measure(true);
    })();
    """
}



extension WKWebView {
    /// An address, or a file on this Mac. WebKit reads a file only when told
    /// which folder the page may read from, and loads nothing at all
    /// otherwise: an .html double-clicked in the Finder, once Search is the
    /// Mac's browser, opened a tab that stayed empty.
    func open(_ url: URL) {
        if url.isFileURL {
            let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
            loadFileURL(url, allowingReadAccessTo: WKWebView.readAccess(for: url, home: home))
        } else {
            load(URLRequest(url: url))
        }
    }

    /// What a file opened from disk may read: its folder, for the pictures
    /// and styles beside it, and up to two above (readRoot) — unless the
    /// folder is the home folder, the disk or a volume, where the file
    /// alone is what was opened.
    ///
    /// Which folder is decided by its standard path, and it is handed over
    /// as the file's own address spells it. Standardizing drops the
    /// /private of /private/tmp, /private/etc and /private/var, and WebKit
    /// holds the file's path against the folder's as each is written: it
    /// found file:///private/tmp/site/page.html outside /tmp/site and loaded
    /// nothing, with no failure told, the tab loading for ever.
    static func readAccess(for url: URL, home: URL) -> URL {
        let folder = url.deletingLastPathComponent().standardizedFileURL
        let tooWide = folder == home || ["/", "/Users", "/Volumes"].contains(folder.path)
            || folder.deletingLastPathComponent().path == "/Volumes"
            || sameItem(folder, home) || sameItem(folder, URL(fileURLWithPath: "/Users"))
            || isVolume(folder)
        guard !tooWide else { return url }
        let root = readRoot(folder, home: home)
        // As many folders above the file as the root is, in the address's
        // own spelling, its dots taken out as WebKit takes them out.
        var spelled = url.standardized.deletingLastPathComponent()
        for _ in 0..<max(0, folder.pathComponents.count - root.pathComponents.count) {
            spelled = spelled.deletingLastPathComponent()
        }
        // The folder decided on, or else that one as it stood: never a
        // wider one.
        return spelled.standardizedFileURL.path == root.path ? spelled : root
    }

    /// A static site's pages in a folder of their own reach for their
    /// styles and pictures one or two folders up (lessons/one.html and
    /// ../assets/style.css), as Safari and Chrome show them (#1342): the
    /// page may read up to two folders above its own, never as far as the
    /// home folder, a folder directly in it (Documents, Desktop, Downloads,
    /// Library…), the disk, a volume or a folder at the disk's top.
    ///
    /// The folders are told apart by what they are on disk, not by how the
    /// address spells them: /System/Volumes/Data/Users/you, /users/you or a
    /// link to the home folder is the home folder too.
    static func readRoot(_ folder: URL, home: URL) -> URL {
        func spelledBroad(_ candidate: URL) -> Bool {
            let parent = candidate.deletingLastPathComponent()
            return candidate.path == home.path || parent.path == home.path || candidate.pathComponents.count <= 3
                || parent.path == "/Volumes"
        }
        func broad(_ candidate: URL) -> Bool {
            let parent = candidate.deletingLastPathComponent()
            return spelledBroad(candidate) || spelledBroad(candidate.resolvingSymlinksInPath())
                || sameItem(candidate, home) || sameItem(parent, home)
                || isVolume(candidate) || isVolume(parent)
        }
        var root = folder
        for _ in 0..<2 {
            let up = root.deletingLastPathComponent().standardizedFileURL
            guard up.path != root.path, !broad(up) else { break }
            root = up
        }
        return root
    }

    /// The same folder on disk, however each is spelled (links followed,
    /// case, the data volume's own path). False when either can't be read.
    static func sameItem(_ a: URL, _ b: URL) -> Bool {
        func id(_ url: URL) -> NSObject? {
            (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileResourceIdentifierKey]))?
                .fileResourceIdentifier as? NSObject
        }
        guard let first = id(a), let second = id(b) else { return false }
        return first.isEqual(second)
    }

    /// A disk or a volume itself, the data volume's /System/Volumes/Data too.
    static func isVolume(_ url: URL) -> Bool {
        (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isVolumeKey]))?.isVolume == true
    }

    /// JavaScript run in Search's own world (see Web.world), where its page
    /// scripts are, answered the way `evaluateJavaScript` answers: the value,
    /// or nil for none or an error.
    func evaluateInSearch(_ js: String, then: ((Any?) -> Void)? = nil) {
        evaluateJavaScript(js, in: nil, in: Web.world) { result in
            then?(try? result.get())
        }
    }

    /// As `evaluateInSearch`, for a function body: `arguments` arrive as
    /// its named parameters, so what they hold is never part of the source.
    func callInSearch(_ body: String, arguments: [String: Any], then: ((Any?) -> Void)? = nil) {
        callAsyncJavaScript(body, arguments: arguments, in: nil, in: Web.world) { result in
            then?(try? result.get())
        }
    }
}

/// A page's process dying again and again: made again twice a minute at
/// most, then left as it is. Without a limit, a page that takes its process
/// down as it loads reloads for ever. Tabs and the side panel's website go
/// by the same rule.
struct CrashCount {
    private var times: [Date] = []

    /// One more death. Answers whether making the page again is still worth it.
    mutating func another(at now: Date = Date()) -> Bool {
        times = times.filter { now.timeIntervalSince($0) < 60 } + [now]
        return times.count <= 2
    }

    var gaveUp: Bool { times.count > 2 }
}

/// Why WebKit says a page's process went away: its private
/// `_WKProcessTerminationReason`, given to
/// `_webView:webContentProcessDidTerminateWithReason:` (see Dialogs.swift).
/// `unknown` is a WebKit that gives no reason, through the public callback.
enum PageEnd: Int {
    case unknown = -1
    case memory = 0
    case processor = 1
    case asked = 2
    case crash = 3

    init(webKit reason: Int) { self = PageEnd(rawValue: reason) ?? .crash }

    /// For the log: what to look for there the next time a page gives up.
    var name: String {
        switch self {
        case .unknown: return "no reason given"
        case .memory: return "memory limit"
        case .processor: return "CPU limit"
        case .asked: return "on request"
        case .crash: return "crash"
        }
    }

    /// Over the page, once it has stopped being made again.
    var message: String {
        switch self {
        case .memory: return "This page kept running out of memory."
        default: return "This page kept crashing."
        }
    }
}

/// The scripts `Tab.arm` puts in a page, made once for each source and kept:
/// a page's next document usually gets exactly the ones its last one did,
/// and the same objects are what let `arm` see that and leave them be. Kept
/// by the line that asks for them, with the source alongside: hashing every
/// source to look it up cost as much as making the scripts again.
///
/// What goes into the page is the source without its comments (LightScript),
/// taken out as the script is made; the source it is known by stays whole.
@MainActor
enum Armed {
    private struct Place: Hashable {
        let file: UInt
        let line: UInt
        let start: Bool
        let mainFrameOnly: Bool
        let world: ObjectIdentifier
    }
    private static var made: [Place: (source: String, hosts: [String], script: WKUserScript)] = [:]

    /// `on`: the only hosts it is for, exact ones without a port; WebKit
    /// then leaves it out of a frame from anywhere else, which reads none of
    /// it. An empty frame or one written by its page (about:blank, srcdoc)
    /// has no host, so it is left out of those too. Where WebKit can't be
    /// told, every frame gets it as before: a script for some hosts looks at
    /// `location.hostname` itself as well.
    static func script(_ source: String, _ time: WKUserScriptInjectionTime, mainFrameOnly: Bool, in world: WKContentWorld,
                       on hosts: [String] = [], file: StaticString = #fileID, line: UInt = #line) -> WKUserScript {
        let place = Place(file: UInt(bitPattern: file.utf8Start), line: line, start: time == .atDocumentStart,
                          mainFrameOnly: mainFrameOnly, world: ObjectIdentifier(world))
        if let kept = made[place], kept.source == source, kept.hosts == hosts { return kept.script }
        let light = LightScript.of(source)
        let script = (hosts.isEmpty ? nil : only(on: hosts, light, time, mainFrameOnly: mainFrameOnly, in: world))
            ?? WKUserScript(source: light, injectionTime: time, forMainFrameOnly: mainFrameOnly, in: world)
        made[place] = (source, hosts, script)
        return script
    }

    // WebKit's own way to say which addresses a script is for. Private, so
    // asked for before it is used.
    private static let matching = NSSelectorFromString("_initWithSource:injectionTime:forMainFrameOnly:includeMatchPatternStrings:excludeMatchPatternStrings:associatedURL:contentWorld:")
    private typealias Matching = @convention(c) (AnyObject, Selector, NSString, Int, Bool, NSArray, NSArray, NSURL, WKContentWorld) -> Unmanaged<AnyObject>?

    /// Whether WebKit can be told.
    static var canMatch: Bool { WKUserScript.instancesRespond(to: matching) }

    private static func only(on hosts: [String], _ light: String, _ time: WKUserScriptInjectionTime, mainFrameOnly: Bool,
                             in world: WKContentWorld) -> WKUserScript? {
        // The address is the script's own name in an error, "user-script:"
        // and a number, as WebKit names the others.
        named += 1
        guard canMatch, let name = NSURL(string: "user-script:\(named)"),
              let make = class_getMethodImplementation(WKUserScript.self, matching),
              let blank = (WKUserScript.self as AnyObject).perform(NSSelectorFromString("alloc")) else { return nil }
        // `*` is http and https, and a host is met at any port.
        let patterns = hosts.map { "*://\($0)/*" }
        // An initialiser takes over the object it is given and hands one back.
        return unsafeBitCast(make, to: Matching.self)(blank.takeUnretainedValue(), matching, light as NSString, time.rawValue, mainFrameOnly,
                                                      patterns as NSArray, NSArray(), name, world)?.takeRetainedValue() as? WKUserScript
    }

    /// Far past WebKit's own count, so no two scripts have one name.
    private static var named = 900_000
}
