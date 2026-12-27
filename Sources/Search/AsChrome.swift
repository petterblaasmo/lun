import Combine
import WebKit

// Open This Site as Chrome: a switch on the site card for a site that turns
// other browsers away by name alone, or keeps something for Chrome that works
// here once it is told so. YouTube Premium's downloads are the best known
// (upstream Search #2317, #2432). Off for every site until you turn it on
// there, and undone in the same place.
//
// What the site is told, and nothing else: Chrome's name, with the one Chrome
// version Lun gives anywhere (Crx.chromeVersion), in the request's header and
// in navigator.userAgent and appVersion. Nothing pretends to be Chrome's
// engine: no window.chrome, and no navigator.userAgentData, which WebKit
// hasn't got.
//
// The name goes with the page, not with the view. WKWebView's customUserAgent
// is the view's: a link out of the site, a redirect or Back would leave under
// the name of the page before. WebKit also takes a name for one navigation,
// from the same preferences a site's sound goes in by (Autoplay), and what
// the page then does goes by it: its scripts, its workers, what they fetch.
//
// Two things don't follow it by themselves, and a small rule list puts them
// right (`rules`), which WebKit asks at every step of a redirect:
//   - a redirect that stays in the page's process is sent on with the header
//     the first request had, so a sign-in on the site's own domain, or in a
//     window a page opened, was told the wrong one;
//   - a frame goes by its page's name.
//
// Because some pages must never be told: Google's own (its sign-in and its
// reCAPTCHA), and Microsoft's and Apple's sign-ins, turn away a Safari engine
// that says it is Chrome (see ExtensionExternal.allowed). They see Lun as
// the page itself, in a frame, and on the way there and back, and the switch
// isn't offered on them.
//
// Not covered: a site whose own service worker answers its page loads keeps
// the name the worker started with, until WebKit ends it some ten seconds
// after the site's last page is closed. And a worker a sign-in starts inside
// a frame, which goes by the page's name.
//
// A private tab has no such line and goes by no such choice, as with the
// card's other switches. Nor does a coding agent's headless page: its own
// tools say what it is there (AgentDevices). An agent's page signed in as you
// is your page, and does; so does the side panel's website. A device picked
// for a page wins over all of this, being the view's.

@MainActor
final class AsChrome: ObservableObject {
    static let shared = AsChrome()

    static let key = "sites.asChrome"

    /// The sites opened as Chrome, by registrable domain: www. and the
    /// site's other hosts are the same site.
    @Published private(set) var sites: Set<String>

    private let settings: UserDefaults

    init(settings: UserDefaults = Store.settings) {
        self.settings = settings
        sites = Set(settings.stringArray(forKey: Self.key) ?? [])
        prepare()
    }

    // MARK: - the names

    /// Chrome on a Mac, to the letter: it says 10_15_7 and AppleWebKit/537.36
    /// whatever the Mac.
    nonisolated static let chrome = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) "
        + "Chrome/\(Crx.chromeVersion) Safari/537.36"

    /// Lun's own, as WebKit puts it together from Web.userAgentName. Only for
    /// the pages that must see it where the page around them doesn't; a test
    /// holds it to what WebKit says.
    nonisolated static let own = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) "
        + Web.userAgentName

    // MARK: - which sites

    /// Sign-ins that are never told it is Chrome, each with its subdomains.
    /// Google's own sites are kept out whole (`keepsOut`).
    private static let signIns = [
        "accounts.youtube.com", "recaptcha.net",
        "microsoftonline.com", "microsoftonline.us", "login.microsoft.com", "account.microsoft.com",
        "login.live.com", "account.live.com", "login.windows.net",
        "idmsa.apple.com", "appleid.apple.com", "account.apple.com",
    ]

    /// Those, and in a test run a local stand-in for one.
    static var keptOut: [String] {
        signIns + (Store.testing ? Store.settings.stringArray(forKey: "test.signInHosts") ?? [] : [])
    }

    static func keepsOut(_ host: String) -> Bool {
        if host.split(separator: ".").dropLast().contains("google") { return true }
        return keptOut.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Whether a host is this Mac, whose pages have no need of it. The unit
    /// tests' server is.
    static var isThisMac: @MainActor (String) -> Bool = { DevMode.isLocal($0) }

    /// The site a page is on, for the choice: a website's registrable
    /// domain. nil for a page that isn't a website's, for this Mac, and for
    /// the sign-ins above. A one-word name on your network has no domain to
    /// keep it by.
    static func site(of url: URL?) -> String? {
        guard let url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host()?.lowercased(), !isThisMac(host), !keepsOut(host) else { return nil }
        let site = Vault.registrable(host)
        // It goes into a rule as it stands: nothing but what a name is made of.
        guard site.contains("."), site.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) })
        else { return nil }
        return site
    }

    /// Whether the page at `url` is told it is Chrome, in a tab that goes by
    /// the choice (Tab.takesSiteNames).
    func opens(_ url: URL?) -> Bool {
        guard works, !sites.isEmpty, let site = Self.site(of: url) else { return false }
        return sites.contains(site)
    }

    /// The site the card's switch is about, when the card has it.
    func offered(for tab: Tab) -> String? {
        guard works, tab.takesSiteNames else { return nil }
        return Self.site(of: tab.pageAddress)
    }

    /// Off keeps nothing. `then`: once the next page goes by it.
    func set(_ on: Bool, for site: String, then: @escaping @MainActor () -> Void = {}) {
        guard on != sites.contains(site) else { return }
        if on { sites.insert(site) } else { sites.remove(site) }
        keep(then)
    }

    /// With the other site choices (Browser.forgetCaptureChoices).
    func forget() {
        guard !sites.isEmpty else { return }
        sites = []
        keep {}
    }

    private func keep(_ then: @escaping @MainActor () -> Void) {
        if sites.isEmpty {
            settings.removeObject(forKey: Self.key)
        } else {
            settings.set(sites.sorted(), forKey: Self.key)
        }
        prepare()
        whenReady(then)
    }

    // MARK: - the rules

    /// WebKit's names for what this asks of it, none of them in the public
    /// framework: asked for first, and without them there is no switch.
    private static let setName = NSSelectorFromString("_setCustomUserAgent:")
    private static let setActions = NSSelectorFromString("_setActiveContentRuleListActionPatterns:")

    /// Whether a site can be opened as Chrome here, and kept from a sign-in:
    /// false once the rules didn't compile. Then every page sees Lun, rather
    /// than a sign-in seeing Chrome.
    @Published private(set) var works = WKWebpagePreferences.instancesRespond(to: AsChrome.setName)
        && WKWebpagePreferences.instancesRespond(to: AsChrome.setActions)

    private static let listName = "lun-as-chrome"
    private var list: WKContentRuleList?
    /// The compile under way, which a newer choice overtakes, and who waits
    /// for it.
    private var turn = 0
    private var compiling = false
    private var waiting: [@MainActor () -> Void] = []
    /// The list each page's controller has, so it is sent to the page's
    /// process once and not on every link followed (as Shield.holding).
    private let holding = NSMapTable<WKUserContentController, WKContentRuleList>.weakToStrongObjects()

    /// The header at every step of a page `apply` lets them on: Lun's name;
    /// Chrome's for a site opened as Chrome; and Lun's again for a sign-in,
    /// whatever asks for it. By priority, for with ignore-previous-rules
    /// WebKit drops the last of these: it takes the two alike for one rule.
    /// From 0, under the 1 an extension's own rules for a header start at.
    static func rules(for sites: Set<String>) -> [[String: Any]] {
        func says(_ name: String, _ filter: String, _ priority: Int, pagesOnly: Bool = false) -> [String: Any] {
            var trigger: [String: Any] = ["url-filter": filter]
            if pagesOnly { trigger["resource-type"] = ["top-document"] }
            return ["trigger": trigger,
                    "action": ["type": "modify-headers", "priority": priority,
                               "request-headers": [["header": "User-Agent", "operation": "set", "value": name]]] as [String: Any]]
        }
        return [says(own, ".*", 0, pagesOnly: true)]
            + sites.sorted().map { says(chrome, Shield.networkFilter(for: $0), 1, pagesOnly: true) }
            + (keptOut.map { Shield.networkFilter(for: $0) } + ["^https?://([^/]+\\.)?google\\.[^/]+[:/]"]).map { says(own, $0, 2) }
    }

    /// Compiles the rules for the sites as they stand: some milliseconds,
    /// off the main thread. Nothing at all until a site is opened as Chrome,
    /// and WebKit's own copy of them goes with the last one.
    private func prepare() {
        turn += 1
        compiling = false
        let store = WKContentRuleListStore.default()
        guard works, !sites.isEmpty else {
            if list != nil { store?.removeContentRuleList(forIdentifier: Self.listName) { _ in } }
            return compiled(nil)
        }
        guard let store, let data = try? JSONSerialization.data(withJSONObject: Self.rules(for: sites)),
              let json = String(data: data, encoding: .utf8)
        else {
            works = false
            return compiled(nil)
        }
        let mine = turn
        compiling = true
        store.compileContentRuleList(forIdentifier: Self.listName, encodedContentRuleList: json) { [weak self] list, _ in
            MainActor.assumeIsolated {
                guard let self, self.turn == mine else { return }
                self.works = list != nil
                self.compiled(list)
            }
        }
    }

    private func compiled(_ list: WKContentRuleList?) {
        self.list = list
        compiling = false
        let ready = waiting
        waiting = []
        ready.forEach { $0() }
    }

    /// At once, or when the rules are in: the first page after a launch and
    /// the one a switch loads again wait for them, rather than go out under
    /// the wrong name.
    private func whenReady(_ go: @escaping @MainActor () -> Void) {
        if compiling { waiting.append(go) } else { go() }
    }

    // MARK: - a page

    /// For a page or a frame about to make `request` in `web`, from its
    /// policy decision, which is asked again at every redirect; `then` goes
    /// on with it. Only the page itself is given a name: WebKit refuses one
    /// for a frame. A page that has nothing to do with Chrome isn't touched.
    func apply(to preferences: WKWebpagePreferences, for request: URLRequest, mainFrame: Bool, in web: WKWebView,
               _ controller: WKUserContentController, then: @escaping @MainActor () -> Void) {
        guard works, !sites.isEmpty, web.customUserAgent?.isEmpty ?? true else { return then() }
        whenReady { [self] in
            // A frame's page: the one showing, which while a link is being
            // followed is the history's and no longer web.url.
            let told = mainFrame ? opens(request.url) : opens(web.url) || opens(web.backForwardList.currentItem?.url)
            // A redirect brings the header the request before it had.
            if let list, told || request.value(forHTTPHeaderField: "User-Agent") == Self.chrome {
                if holding.object(forKey: controller) !== list {
                    controller.remove(list)
                    controller.add(list)
                    holding.setObject(list, forKey: controller)
                }
                // A list changes a header only for a page that lets it, so
                // one left on a controller does nothing to the next page.
                preferences.perform(Self.setActions, with: [Self.listName: Set(["*://*/*"])] as NSDictionary)
            }
            if mainFrame, told { preferences.perform(Self.setName, with: Self.chrome) }
            then()
        }
    }

    /// In the page's own world, every frame of a page opened as Chrome, ahead
    /// of its scripts: a sign-in in a frame is told what its header said.
    /// Page-world patches show their source, never hidden (see LiveRate.swift).
    static var frames: String {
        let names = keptOut.map { "'\($0)'" }.joined(separator: ", ")
        return """
        (function () {
          'use strict';
          if (window.top === window || !/ Chrome\\//.test(navigator.userAgent)) return;
          var host = location.hostname, own = '\(own)', version = own.replace(/^Mozilla\\//, '');
          var kept = host.split('.').slice(0, -1).indexOf('google') >= 0 ||
            [\(names)].some(function (name) { return host === name || host.slice(-name.length - 1) === '.' + name; });
          if (!kept) return;
          try {
            Object.defineProperty(Navigator.prototype, 'userAgent', { get: function () { return own; }, configurable: true, enumerable: true });
            Object.defineProperty(Navigator.prototype, 'appVersion', { get: function () { return version; }, configurable: true, enumerable: true });
          } catch (e) {}
        })();
        """
    }
}

extension Tab {
    /// Whether the sites you open as Chrome are opened so in this tab: not
    /// a private one, nor an agent's headless page.
    var takesSiteNames: Bool { !shy && (!agent || asYou) }
}
