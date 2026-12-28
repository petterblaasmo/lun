import CryptoKit
import WebKit

// The ad blocker. No settings, no counter, no shield icon going green — it is
// prepared at launch and then it is simply true that the page is lighter.
//
// A content rule list is enforced inside WebKit's networking, before a request
// is made and before a stylesheet is applied, so this costs nothing at run time
// in the way a JavaScript blocker does.
//
// What is blocked is EasyList's and EasyPrivacy's to say (FilterLists.swift),
// with YouTube's ads and a few of Lun's own rules added. Until those are
// compiled, the first minutes of a new Lun, a short list of its own is at
// work. Whichever it is, a page has all of it or none: on, off and paused on a
// site are said once, here.

@MainActor
final class Shield: ObservableObject {
    static let shared = Shield()

    private let store: WKContentRuleListStore?
    private let filters: FilterLists?

    convenience init() {
        self.init(store: WKContentRuleListStore.default(), filters: .shared)
    }

    init(store: WKContentRuleListStore?, filters: FilterLists? = nil) {
        self.store = store
        self.filters = filters
        filters?.ready = { [weak self] in self?.replace(with: $0) }
    }

    /// What is enforced now: the short list, or the big ones' parts. Empty
    /// until one of them is ready.
    private(set) var lists: [WKContentRuleList] = []
    private var waiting: [WKUserContentController] = []
    private var preparing = false

    // The list is prepared in the background at launch, and a page that
    // starts loading before it is ready makes its first requests without
    // it: `waiting` gives it the list a moment later, after the ad and
    // tracker requests have gone. The tab restored in front started loading
    // 50–150 ms before the list was ready. So the first loads wait for it,
    // at most a second, once per launch: after that nothing waits, even on
    // Try again in Settings.
    private var held: [() -> Void] = []
    private var settled = false

    /// Runs `load` now, or, while the list is being prepared, once it is
    /// ready, compiling it failed, or a second has passed.
    func whenReady(_ load: @escaping () -> Void) {
        guard !settled, preparing, enabled else { return load() }
        if held.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                MainActor.assumeIsolated { self?.release() }
            }
        }
        held.append(load)
    }

    private func release() {
        settled = true
        let loads = held
        held = []
        loads.forEach { $0() }
    }

    /// Set the one time compiling the list didn't work. The toggle in
    /// Settings can say "on" all it wants; nothing is actually blocked until
    /// this is nil, so it is the one thing worth telling a person about
    /// rather than failing the quiet way a missing ad is quiet.
    @Published private(set) var trouble: String?

    /// On unless somebody said otherwise. Every tab's controller is told when
    /// this changes, so it takes effect on the next request rather than the
    /// next launch.
    var enabled = true {
        didSet { if enabled != oldValue, !lists.isEmpty { filters?.want(enabled) } }
    }

    /// Sites it is off for — the ones it broke. A checkout that never
    /// finishes, a video that never starts: switching off here, for this site,
    /// beats switching off everywhere and forgetting to switch back.
    private(set) var paused: Set<String> = Set(
        Store.settings.stringArray(forKey: "shield.paused") ?? []
    )

    func isPaused(on host: String?) -> Bool {
        guard let host else { return false }
        return paused.contains(host)
    }

    func pause(_ host: String, _ off: Bool) {
        if off { paused.insert(host) } else { paused.remove(host) }
        Store.settings.set(Array(paused).sorted(), forKey: "shield.paused")
    }

    /// Before each page: the list goes on or off for the site this tab is
    /// heading to. A rule list is enforced from the moment it is added, so
    /// doing this at the navigation is what makes "off for this site" true
    /// for the whole page rather than for the second half of it.
    func tune(_ controller: WKUserContentController, for host: String?) {
        guard !lists.isEmpty else { return }
        set(controller, on: enabled && !isPaused(on: host))
    }

    /// Whether each page's controller has the lists, as they were last given
    /// or taken: one heading to another page with Shield on, as before, is
    /// left as it is, rather than the lists taken out and put back — sent to
    /// the page's process both ways — on every link followed.
    private let holding = NSMapTable<WKUserContentController, NSNumber>.weakToStrongObjects()

    private func set(_ controller: WKUserContentController, on: Bool, again: Bool = false) {
        guard !lists.isEmpty else { return }
        if !again, holding.object(forKey: controller)?.boolValue == on { return }
        for list in lists {
            controller.remove(list)
            if on { controller.add(list) }
        }
        holding.setObject(NSNumber(value: on), forKey: controller)
    }

    /// The big lists, compiled while Lun was running, in place of what was
    /// there: in every page that has it, and in none it is off for. In before
    /// the old goes out, so no request finds neither.
    private func replace(with new: [WKContentRuleList]) {
        guard !new.isEmpty else { return }
        let old = lists
        lists = new
        trouble = nil
        for case let controller as WKUserContentController in holding.keyEnumerator().allObjects
            where holding.object(forKey: controller)?.boolValue == true {
            for list in new { controller.add(list) }
            for list in old where !new.contains(where: { $0.identifier == list.identifier }) { controller.remove(list) }
        }
    }

    /// Third parties whose only job is to watch or to sell. First-party
    /// requests are untouched: a site's own scripts are the site. The big
    /// lists know nearly all of them and more; they stay, before the lists'
    /// exceptions, for the few hosts EasyPrivacy leaves in part.
    private static let unwanted = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com",
        "googletagservices.com", "google-analytics.com", "googletagmanager.com",
        "adservice.google.com", "amazon-adsystem.com", "adnxs.com", "adsrvr.org",
        "criteo.com", "criteo.net", "taboola.com", "outbrain.com",
        "rubiconproject.com", "pubmatic.com", "openx.net", "casalemedia.com",
        "smartadserver.com", "sharethrough.com", "indexww.com", "bidswitch.net",
        "33across.com", "teads.tv", "moatads.com", "adroll.com",
        "scorecardresearch.com", "quantserve.com", "chartbeat.com",
        "hotjar.com", "mouseflow.com", "fullstory.com", "clarity.ms",
        "mixpanel.com", "amplitude.com", "segment.com", "segment.io",
        "branch.io", "appsflyer.com", "adjust.com", "analytics.tiktok.com",
        "connect.facebook.net", "ads-twitter.com", "analytics.twitter.com",
        // Playwire's ad stack and the scripts that come with it to bring ads
        // back past a blocker, or to see one (albumoftheyear.org): each a
        // whole-domain block in EasyList, as the beacon is in EasyPrivacy.
        "intergient.com", "btloader.com", "ad-delivery.net", "mentorsticks.com",
        "dns-finder.com", "confiant-integrations.net", "cloudflareinsights.com",
    ]

    /// The few slots that are reliably an advertisement and nothing else. Kept
    /// deliberately short — a generous cosmetic list is how a blocker starts
    /// eating the page it was meant to clean.
    ///
    /// The second half are the boxes a site keeps open for the ad while it
    /// loads: with the ad blocked they stay, empty, a banner's height of
    /// nothing (#159). Each is a whole class name from EasyList's generic
    /// hiding list, matched as a whole word: an element whose class is
    /// `ad-slot` goes, one whose class merely contains "ad" stays.
    private static let slots = [
        ".adsbygoogle", "ins.adsbygoogle", "[id^=\"google_ads_\"]",
        "[id^=\"div-gpt-ad\"]", "[id^=\"taboola-\"]", "#taboola-below-article",
        "iframe[src*=\"doubleclick.net\"]", "iframe[src*=\"googlesyndication\"]",
        "iframe[src*=\"amazon-adsystem\"]",
        ".ad-slot", ".ad-slot-container", ".top-banner-ad-container",
        ".ad-leaderboard", ".ad-billboard", ".ad-giga", ".ad-mpu", ".ad-mrec",
        ".ad-unit", ".adunit", ".adslot", ".dfp-ad", ".gpt-ad", ".w_ad",
    ]

    /// Slots with names too plain, or too much a site's own, to hide
    /// everywhere — AS and El País call theirs just `.ad` — hidden only on
    /// the sites EasyList's own site rules hide them on.
    private static let slotsBySite: [(sites: [String], selector: String)] = [
        (["*as.com", "*elpais.com"], ".ad"),
        (["*theguardian.com"], ".top-fronts-banner-ad-container"),
        (["*independent.co.uk", "*the-independent.com"], "#billboard-wrapper"),
        (["*cnn.com"], ".ad-slot-header__wrapper"),
        (["*albumoftheyear.org"], ".headerAd, .homePageAdSquare"),
    ]

    /// Reddit's own promoted posts: custom elements the page puts straight
    /// in its light DOM (the feed, a post's comments, the sidebar), so a
    /// plain hiding rule reaches them. Only reddit.com; a normal post is a
    /// `shreddit-post`, never one of these. Test runs can add a local
    /// stand-in for Reddit (`test.redditHosts`).
    private static let reddit = [
        "shreddit-ad-post", "shreddit-comments-page-ad", "shreddit-sidebar-ad",
        "shreddit-dynamic-ad-link", "comment-tree-ad", ".promotedlink",
    ]

    static var redditSites: [String] {
        let extra = Store.testing ? (Store.settings.stringArray(forKey: "test.redditHosts") ?? []) : []
        return ["*reddit.com"] + extra.map { "*" + $0 }
    }

    static func networkFilter(for domain: String) -> String {
        let escaped = domain.replacingOccurrences(of: ".", with: "\\.")
        // WebKit's canonical HTTP URLs end the host with a port or a slash.
        return "^https?://([^/]+\\.)?\(escaped)[:/]"
    }

    /// Lun's own rules beside the big lists': the short list's ads and
    /// trackers, which an exception in EasyList may undo on a site that
    /// breaks, then the ones Lun knows better about, which nothing undoes.
    static var own: FilterRules.Own {
        // What YouTube's pages ask YouTube for is YouTubeAds' to decide: its
        // player tests for a blocker, and answers a failed test with a wall.
        // EasyPrivacy blocks a few of the video's own reports there.
        let youtube: [String: Any] = [
            "trigger": ["url-filter": "^https?://([^/]+\\.)?youtube(-nocookie)?\\.com[:/]"],
            "action": ["type": "ignore-previous-rules"],
        ]
        return FilterRules.Own(first: adsAndTrackers, last: [youtube] + sitesOwnAds)
    }

    private static var adsAndTrackers: [[String: Any]] {
        var rules: [[String: Any]] = Shield.unwanted.map { domain in
            return [
                "trigger": [
                    "url-filter": Shield.networkFilter(for: domain),
                    "load-type": ["third-party"],
                ],
                "action": ["type": "block"],
            ]
        }
        rules.append([
            "trigger": ["url-filter": ".*"],
            "action": ["type": "css-display-none", "selector": Shield.slots.joined(separator: ", ")],
        ])
        return rules
    }

    private static var sitesOwnAds: [[String: Any]] {
        // YouTube's ad reports and ad paths (see YouTubeAds.swift).
        var rules = YouTubeAds.rules
        rules += Shield.slotsBySite.map { entry in
            [
                "trigger": ["url-filter": ".*", "if-domain": entry.sites],
                "action": ["type": "css-display-none", "selector": entry.selector],
            ]
        }

        rules.append([
            "trigger": ["url-filter": ".*", "if-domain": Shield.redditSites],
            "action": ["type": "css-display-none", "selector": Shield.reddit.joined(separator: ", ")],
        ])
        return rules
    }

    func compile() {
        guard lists.isEmpty, !preparing else { return }
        trouble = nil
        guard let filters else { return compileShort() }
        // The big lists, if they were compiled by a launch before this one.
        preparing = true
        filters.find(own: Shield.own) { [weak self] found in
            guard let self else { return }
            if found.isEmpty { self.compileShort() } else { self.settle(found) }
        }
    }

    /// The short list, compiled in some hundredths of a second.
    private func compileShort() {
        guard let data = try? JSONSerialization.data(withJSONObject: Shield.adsAndTrackers + Shield.sitesOwnAds, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8)
        else { return fail("Couldn't build the block list") }

        guard let store else { return fail("WebKit has nowhere to compile it") }
        // Dictionary order isn't stable between launches; the sorted JSON is
        // both the rules WebKit sees and the identity of their compiled form.
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let identifier = "office-shield-" + hash
        preparing = true
        store.lookUpContentRuleList(forIdentifier: identifier) { [weak self] found, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let found {
                    self.ready(found, store: store, identifier: identifier)
                } else {
                    store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { [weak self] compiled, error in
                        MainActor.assumeIsolated {
                            guard let self else { return }
                            guard let compiled else {
                                self.fail(error?.localizedDescription ?? "Compiling the block list failed")
                                return
                            }
                            self.ready(compiled, store: store, identifier: identifier)
                        }
                    }
                }
            }
        }
    }

    private func fail(_ why: String) {
        preparing = false
        trouble = why
        release()
    }

    /// Something to enforce, at last.
    private func settle(_ found: [WKContentRuleList]) {
        preparing = false
        lists = found
        // Tabs that opened while this was still preparing get it now.
        if enabled { waiting.forEach { set($0, on: true, again: true) } }
        waiting = []
        release()
        filters?.want(enabled)
    }

    private func ready(_ compiled: WKContentRuleList, store: WKContentRuleListStore, identifier: String) {
        settle([compiled])
        // Leave other users of WebKit's store alone, including extensions.
        store.getAvailableContentRuleListIdentifiers { identifiers in
            for old in identifiers ?? [] where old != identifier && (old == "office-shield" || old.hasPrefix("office-shield-")) {
                store.removeContentRuleList(forIdentifier: old) { _ in }
            }
        }
    }

    /// Every tab asks for it; whoever asks before it is ready is remembered.
    func protect(_ controller: WKUserContentController) {
        if !lists.isEmpty {
            if enabled { set(controller, on: true, again: true) }
        } else {
            waiting.append(controller)
        }
    }

    /// Switched on or off for every page that is already open.
    func apply(to controllers: [WKUserContentController]) {
        guard !lists.isEmpty else { return }
        for controller in controllers { set(controller, on: enabled, again: true) }
    }
}
