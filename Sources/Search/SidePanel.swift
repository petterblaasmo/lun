import SwiftUI
import WebKit
import Combine

// The side panel: beside the page on the side away from the column (on the
// right with the tabs across the top), closed until something asks for it,
// as wide as you last left it. With the page as a card it is a card of its
// own; edge to edge, it meets the page at a hairline. If it can't be made,
// the extension's panel opens as a tab of its own, as before there was one.
//
// What lives in it is an extension's panel (chrome.sidePanel): ChatGPT's,
// Claude's, Sider, Merlin — their page, made from the extension's own
// configuration so it is one of its pages in every way (runtime messages,
// storage), shown here rather than in a tab. From Office Search Community's
// work in progress (o5-panel).
//
// Or a website (idea 365), for whoever turns on Settings › General ›
// Websites in the side panel: Claude or ChatGPT kept beside the page
// without an extension. It is an ordinary page of the window's space, signed
// in where that space's tabs are, never a private tab's; its address is on
// the panel's own line, since it stays beside every tab. Links it opens in
// a new window go to a tab.
//
// Closed, a website's page is kept, one per window and silent: a message half
// written in it and your place are there when the panel opens again, where
// every opening loaded the site afresh before. No switch for it, since it
// goes by itself (Browser.letPanelPageGo), only never with something typed
// in it. From Search's #2713, which has a switch and no clock.
//
// Where the card goes, its gap, corners and the handle that resizes it are
// the window's layout (ContentView); what is in it is here.

enum SidePanelContent: Equatable {
    /// An extension's panel page. `tab`: the tab it was opened for, when the
    /// extension named one (setOptions with a tabId) — it goes with that tab,
    /// hidden on the others and back on it, as in Chrome. Nil: the window's.
    case page(extensionID: String, url: URL, tab: Tab.ID?)
    /// A website, in the space the window was in when it opened.
    case site(url: URL, space: UUID)
    /// Downloads, for whoever chose it in Settings › Downloads › Open
    /// Downloads: the same list as its tab, beside every page.
    case downloads
}

/// The sites View › Side Panel lists: the last ones you put there yourself,
/// newest first, each once. Lun offers none of its own.
enum PanelSites {
    /// A site as it was put in the panel: its address then, and its name.
    struct Site: Equatable {
        let name: String
        let url: URL

        /// As it is kept in the settings: a plain dictionary, like a SpaceRoute.
        var plist: [String: String] { ["name": name, "url": url.absoluteString] }

        init(name: String, url: URL) {
            self.name = name
            self.url = url
        }

        init?(plist: Any) {
            guard let entry = plist as? [String: String], let name = entry["name"], !name.isEmpty,
                  let url = entry["url"].flatMap(URL.init(string:)), PanelSites.allowed(url)
            else { return nil }
            self.init(name: name, url: url)
        }
    }

    static let most = 5

    /// The list with a page first, its site's older line gone and the oldest
    /// dropped past `most`. Without a title, the site keeps the name it had.
    static func putting(_ url: URL?, title: String = "", in list: [Site]) -> [Site] {
        guard let url, allowed(url), let here = host(url) else { return list }
        let known = title.isEmpty ? list.first { host($0.url) == here }?.name : nil
        let site = Site(name: known ?? name(for: url, title: title), url: url)
        return Array(([site] + list.filter { host($0.url) != here }).prefix(most))
    }

    /// The site's own name where the address field knows it, so a line isn't
    /// named for one chat or one inbox; else the page's title, else the host.
    static func name(for url: URL, title: String) -> String {
        let here = host(url)
        if let known = KnownSites.list(in: Locale.current.region).first(where: { $0.host == here }) { return known.title }
        let said = clean(title)
        if said.isEmpty { return shown(url) }
        return said.count < longest ? said : String(said.dropLast()) + "…"
    }

    /// The site as its name when it has none: the host without www., in its
    /// own alphabet only when that can't pass for another site
    /// (Hosts.display), its punycode otherwise, and its port if it needs one.
    static func shown(_ url: URL) -> String {
        guard let host = url.host(percentEncoded: false), !host.isEmpty else { return "" }
        let ascii = Hosts.ascii(host)
        let bare = ascii.hasPrefix("www.") && ascii.split(separator: ".").count > 2 ? String(ascii.dropFirst(4)) : ascii
        let standard = url.scheme?.lowercased() == "https" ? 443 : 80
        let port = url.port.map { $0 == standard ? "" : ":\($0)" } ?? ""
        return Hosts.display(bare) + port
    }

    /// A name longer than this is cut.
    static let longest = 60

    /// Trimmed, every run of spaces, line breaks and control characters one
    /// space, the characters that turn text around (U+202A–U+202E,
    /// U+2066–U+2069, U+200E/F) taken out so a name can't read backwards,
    /// and cut to `longest` characters.
    static func clean(_ text: String) -> String {
        let turning: Set<UInt32> = [0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069]
        var out = String.UnicodeScalarView()
        var space = false
        for scalar in text.unicodeScalars {
            if turning.contains(scalar.value) { continue }
            if CharacterSet.whitespacesAndNewlines.contains(scalar) || CharacterSet.controlCharacters.contains(scalar) {
                space = true
                continue
            }
            if space, !out.isEmpty { out.append(" ") }
            space = false
            out.append(scalar)
        }
        return String(String(out).prefix(longest))
    }

    /// One site, as the list tells them apart: its host, www. or not.
    private static func host(_ url: URL) -> String? {
        url.host().map(History.stripped).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Only the web: never a file, a script or an extension's page.
    static func allowed(_ url: URL?) -> Bool {
        guard let scheme = url?.scheme?.lowercased() else { return false }
        return scheme == "https" || scheme == "http"
    }

    /// Whether two addresses are one site: host, www. or not, and port.
    /// A page on plain http never stands in for the https one asked for.
    static func same(_ page: URL, as asked: URL) -> Bool {
        guard let host = page.host()?.lowercased(), let wanted = asked.host()?.lowercased(),
              Address.withoutWWW(host) == Address.withoutWWW(wanted), page.port == asked.port else { return false }
        return page.scheme?.lowercased() == "https" || asked.scheme?.lowercased() == "http"
    }
}

extension Preferences {
    /// The side panel's width, as you last left it, within reason.
    static let sidePanelWidths: ClosedRange<CGFloat> = 300...640
    static let sidePanelStart: CGFloat = 380

    /// What View › Side Panel lists. The site last there was kept before
    /// there was a list, so it leads: whoever had one finds it here.
    var panelSites: [PanelSites.Site] {
        PanelSites.putting(URL(string: panelSite), in: panelRecent)
    }

    /// The list and the site last there: Clear List, and with the history
    /// (Browser.clearHistory).
    func forgetPanelSites() {
        if !panelRecent.isEmpty { panelRecent = [] }
        if !panelSite.isEmpty { panelSite = "" }
    }
}

/// What came of asking for the panel. `taken`: the panel dealt with it, up
/// or put away again. `noPanel`: none can be made in this window (a popup
/// window, a page that didn't load), and the caller opens the extension's
/// page as a tab instead, as it did before there was a panel. `notHere`:
/// the tab in front is private and the extension hasn't been let into
/// private tabs, so nothing opens at all, a tab least of all.
enum SidePanelAnswer: Equatable {
    case taken
    case noPanel
    case notHere
}

// MARK: - opening and closing

extension Browser {
    /// An extension's panel page in this window's side panel.
    @available(macOS 15.4, *)
    @discardableResult
    func showSidePanel(_ context: WKWebExtensionContext, url: URL, for tab: Tab.ID? = nil, sliding: Bool = true) -> SidePanelAnswer {
        guard !isPopup else { return .noPanel }
        // An extension not let into private tabs is given nothing of one
        // (Extensions' `hidden`): no address, no title, no view to run a
        // script in. A panel of its own beside that page would be a panel
        // about a page it cannot see, so it doesn't open there.
        guard !Browser.holdsPanel(shy: panelPanes(tab).contains { $0.shy },
                                  letIn: context.hasAccessToPrivateData)
        else { return .notHere }
        let content = SidePanelContent.page(extensionID: context.uniqueIdentifier, url: url, tab: tab)
        guard SidePanelPages.shared.load(url, from: context, in: self, for: tab) else { return .noPanel }
        if let tab { SidePanelPages.shared.bind(content, to: tab, in: self) }
        slidePanel(out: true, sliding: sliding) {
            sidePanel = content
            sidePanelShown = true
        }
        return .taken
    }

    /// The extension's button again, with its panel up: it goes, as a
    /// second press on a popup's button does.
    @available(macOS 15.4, *)
    func toggleSidePanel(_ context: WKWebExtensionContext, url: URL, for tab: Tab.ID? = nil) -> SidePanelAnswer {
        if sidePanelShown, case .page(let id, _, _) = sidePanel, id == context.uniqueIdentifier {
            closeSidePanel()
            return .taken
        }
        return showSidePanel(context, url: url, for: tab)
    }

    /// The panel's page didn't load: it goes, and the page opens as a tab
    /// of its own instead, as before there was a panel.
    func sidePanelFailed(_ url: URL) {
        guard case .page(_, let shown, _) = sidePanel, shown == url else { return }
        closeSidePanel(sliding: false)
        guard #available(macOS 15.4, *), (try? Extensions.mayOpen(url)) != nil else { return }
        open(url, foreground: true)
    }

    /// A website in this window's side panel, signed in as this space's tabs
    /// are (Settings › General › Websites in the side panel). The same site
    /// again closes it, as a second press on an extension's button does.
    /// `title`: the page's, for its line in View › Side Panel.
    /// `resuming`, for a site picked by its name: its page kept since the
    /// panel closed will do, wherever on the site it was left. Otherwise only
    /// a kept page at this very address does.
    @discardableResult
    func showSiteInPanel(_ url: URL, title: String = "", resuming: Bool = false) -> Bool {
        guard prefs.sitesInPanel, PanelSites.allowed(url), !isPopup else { return false }
        if sidePanelShown, case .site = sidePanel, SidePanelPages.shared.siteArrived(in: self)?.host() == url.host() {
            closeSidePanel()
            return true
        }
        if case .page(_, _, let tab?) = sidePanel { SidePanelPages.shared.unbind(tab, in: self) }
        if !resumeSitePanel(if: { resuming ? PanelSites.same($0, as: url) : $0 == url }) {
            SidePanelPages.shared.loadSite(url, space: spaceID, in: self)
            slidePanel(out: true) {
                sidePanel = .site(url: url, space: spaceID)
                sidePanelShown = true
            }
        }
        // Nothing done in a private window is written down. Where no history
        // is kept, only the last site is, as it was before there was a list.
        if !isPrivate {
            if prefs.keepsHistory { prefs.panelRecent = PanelSites.putting(url, title: title, in: prefs.panelSites) }
            prefs.panelSite = url.absoluteString
        }
        return true
    }

    /// The website this window's panel closed on, back as it was left; let go
    /// of meanwhile, its page loads again, there. False with none, one kept
    /// for other sign-ins, or one not `wanted`.
    private func resumeSitePanel(if wanted: (URL) -> Bool = { _ in true }) -> Bool {
        let pages = SidePanelPages.shared
        let url: URL
        if let kept = pages.resumeSite(in: self, if: wanted) {
            url = kept
        } else if let left = pages.siteLeft(in: self), wanted(left) {
            pages.loadSite(left, space: spaceID, in: self)
            url = left
        } else {
            return false
        }
        slidePanel(out: true) {
            sidePanel = .site(url: url, space: spaceID)
            sidePanelShown = true
        }
        return true
    }

    /// View › Side Panel › Show Side Panel: this window's website as it was
    /// left, else the site last there in any, or the page you are on before
    /// there has been one; and closing whatever is there.
    func toggleSitePanel() {
        guard prefs.sitesInPanel else { return }
        if sidePanelShown { return closeSidePanel() }
        if !isPopup, resumeSitePanel() { return }
        if let last = prefs.panelSites.first {
            showSiteInPanel(last.url)
        } else if let tab = active {
            openInSidePanel(tab)
        }
    }

    /// Whether that has anything to show or to close.
    var canToggleSitePanel: Bool {
        guard prefs.sitesInPanel else { return false }
        return sidePanelShown || canPanelPage || (!isPopup && (SidePanelPages.shared.canResume(in: self) || !prefs.panelSites.isEmpty))
    }

    /// Whether the page you are on may go there: a website's, never a
    /// private tab's, and a popup window has no panel.
    var canPanelPage: Bool {
        guard !isPopup, let tab = active, !tab.shy else { return false }
        return PanelSites.allowed(tab.address)
    }

    /// The store this window's tabs use in `space`: that space's, inside the
    /// window's profile (Spaces.store), or the profile's own for a space it
    /// doesn't list. Never another profile's, whatever Spaces.current is.
    func panelStore(_ space: UUID) -> WKWebsiteDataStore {
        spaces.contains(where: { $0.id == space }) ? Spaces.store(for: space) : Profiles.store(profileID)
    }

    /// Downloads in the side panel; again, and it goes. A website that was
    /// there is kept, as when the panel closes. A popup window has no panel,
    /// so there it opens as a tab.
    func toggleDownloadsPanel(closes: Bool = true) {
        if sidePanelShown, sidePanel == .downloads {
            if closes { closeSidePanel() }
            return
        }
        guard !isPopup else { hoarding = true; return }
        if case .page(_, _, let tab?) = sidePanel { SidePanelPages.shared.unbind(tab, in: self) }
        SidePanelPages.shared.putAway(in: self)
        slidePanel(out: true) {
            sidePanel = .downloads
            sidePanelShown = true
        }
    }

    /// The tab's page into the side panel, from the tab's menu. Not a
    /// private tab's: the panel is signed in as the space is.
    func openInSidePanel(_ tab: Tab) {
        guard !tab.shy, let url = tab.address else { return }
        showSiteInPanel(url, title: tab.title)
    }

    /// The site in the panel, as a tab of its own, and the panel closed.
    func sitePanelToTab() {
        guard case .site(let first, _) = sidePanel else { return }
        let url = SidePanelPages.shared.siteArrived(in: self) ?? first
        closeSidePanel(keeping: false, sliding: false)
        open(url, foreground: true)
    }

    /// The window went to another space: the site comes again, signed in as
    /// that space is.
    func sitePanelFollowsSpace() {
        guard case .site(let first, let space) = sidePanel, space != spaceID else { return }
        let url = SidePanelPages.shared.siteArrived(in: self) ?? first
        SidePanelPages.shared.loadSite(url, space: spaceID, in: self)
        sidePanel = .site(url: url, space: spaceID)
    }

    /// Which side of the window the panel is on, as chrome.sidePanel's
    /// getLayout says it: away from the column, so on the left only when
    /// the column is on the right (ContentView's `sideOnRight`).
    var sidePanelSide: String {
        layout.sidebar && prefs.sidePosition == .right ? "left" : "right"
    }

    /// Closed: an extension's page is let go, as Chrome does, and a website's
    /// is kept for next time (SidePanelPages.putAway) unless not `keeping`.
    /// It slides away (slidePanel) unless its tab goes with it, or its
    /// extension, or its page becomes a tab.
    func closeSidePanel(keeping: Bool = true, sliding: Bool = true) {
        if case .page(_, _, let tab?) = sidePanel { SidePanelPages.shared.unbind(tab, in: self) }
        slidePanel(out: false, sliding: sliding) {
            if keeping { SidePanelPages.shared.putAway(in: self) } else { SidePanelPages.shared.drop(in: self) }
            sidePanelShown = false
            sidePanel = nil
        }
    }

    /// How long a website is kept once the panel closed on it: what a tab out
    /// of sight waits before it sleeps (SleepPace.normal). Long enough to look
    /// something up and come back to the panel; after that it is a page in
    /// memory nobody can see. The same whatever pace is chosen for tabs: a
    /// closed panel is no tab, and shows nowhere that it is still there.
    static let panelKeeps: TimeInterval = 30 * 60

    /// The website kept since the panel closed, let go of once it has waited
    /// long enough: sooner when it holds a great deal or memory is short, as
    /// a tab is (sleepWait), at once with the last window closed. Looked at
    /// with the tabs (watchForSleep).
    func letPanelPageGo(pressure: Pressure = .now) {
        guard let kept = SidePanelPages.shared.kept(in: self) else { return }
        let weight = Stuck.process(of: kept.web).flatMap(Heavy.footprint) ?? 0
        let wait = shut ? 0 : Browser.sleepWait(chosen: Browser.panelKeeps, pressure: pressure, heavy: weight >= Heavy.line())
        guard Date().timeIntervalSince(kept.since) >= wait else { return }
        SidePanelPages.shared.letKeptGo(in: self)
    }

    /// Another tab in front: a panel opened for the tab just left goes
    /// with it, and one opened for this tab comes back. A panel whose
    /// extension may not see the tab arriving is neither of those: it is
    /// held back where it stands, which the window works out as it draws
    /// (`sidePanelHeld`).
    func sidePanelFollows(_ tab: Tab) {
        if case .page(_, _, let bound?) = sidePanel, bound != tab.id {
            SidePanelPages.shared.park(bound, in: self)
            slidePanel(out: false, sliding: false) {
                sidePanelShown = false
                sidePanel = nil
            }
        }
        sidePanelReturns(to: tab)
    }

    /// The switch in Settings > Extensions has moved for an extension: a
    /// panel bound to the tab in front comes back if it may be seen there
    /// now, and the window draws again for one let through or held back.
    /// `sidePanelHeld` is worked out, not kept, so every other way a tab
    /// comes to the front is right without knowing about the panel.
    func sidePanelPrivacyChanged() {
        if let active { sidePanelReturns(to: active) }
        objectWillChange.send()
    }

    /// A panel bound to this tab and not up: back, if this tab is one its
    /// extension may see.
    private func sidePanelReturns(to tab: Tab) {
        guard #available(macOS 15.4, *), sidePanel == nil,
              case .page(let id, let url, _)? = SidePanelPages.shared.bound(to: tab.id, in: self),
              let context = Extensions.of(profileID).contexts[id]
        else { return }
        showSidePanel(context, url: url, for: tab.id, sliding: false)
    }

    /// The panel is up and held back beside a private page: one of the
    /// pages on screen is a private tab, and its extension hasn't been let
    /// into private tabs. The window gives the panel's room to the page
    /// meanwhile, and the page in the panel is kept, so it comes back as
    /// you left it on a page the extension may see. An extension gone while
    /// its panel is up is held back too, having nothing left to say it may
    /// be there.
    var sidePanelHeld: Bool {
        guard case .page(let id, _, _) = sidePanel, panelPanes().contains(where: { $0.shy })
        else { return false }
        guard #available(macOS 15.4, *), let context = Extensions.of(profileID).contexts[id] else { return true }
        return Browser.holdsPanel(shy: true, letIn: context.hasAccessToPrivateData)
    }

    /// The decision itself, away from a window: a private page on screen and
    /// an extension not let into private tabs hold its panel back.
    static func holdsPanel(shy: Bool, letIn: Bool) -> Bool { shy && !letIn }

    /// The pages a panel sits beside: the tab it was opened for, else the
    /// one in front, and in Split View the other half of its pair, since
    /// the panel stands beside both at once. A pair holds two tabs of the
    /// same kind today (`canSplit` asks for `first.shy == second.shy`), so
    /// the pair's half says nothing the tab in front hasn't already said;
    /// it is written on what is on screen rather than on that rule holding.
    /// `split(for:)` answers nothing while Split View is off, where a kept
    /// pair shows one page as any other tab does.
    private func panelPanes(_ tab: Tab.ID? = nil) -> [Tab] {
        guard let here = tabs.first(where: { $0.id == (tab ?? activeID) }) else { return [] }
        guard let pair = split(for: here) else { return [here] }
        return [here] + tabs.filter { pair.contains($0.id) && $0.id != here.id }
    }
}

// MARK: - the extension's page

/// Each window's panel page, and the panels bound to its tabs.
@MainActor
final class SidePanelPages: NSObject {
    static let shared = SidePanelPages()

    private final class Page {
        let web: WKWebView
        let delegate: NSObject
        /// The extension it is a page of, and the address it was opened on;
        /// nil for a website's.
        let owner: String?
        let first: URL?
        init(web: WKWebView, delegate: NSObject, owner: String? = nil, first: URL? = nil) {
            self.web = web; self.delegate = delegate; self.owner = owner; self.first = first
        }
    }
    private var pages: [ObjectIdentifier: Page] = [:]
    private var bound: [ObjectIdentifier: [Tab.ID: SidePanelContent]] = [:]
    /// A tab's own panel while another tab is in front: kept alive, as
    /// Chrome keeps it, and put back as it was when its tab is (idea 643).
    /// Claude's came back cold on every return, and now and then blank.
    /// At most `keeps` per window, the one left longest ago let go first.
    private var parked: [ObjectIdentifier: [(tab: Tab.ID, page: Page)]] = [:]
    static let keeps = 4
    /// The page each window's panel closed on, still seen in it while it
    /// slides away (Browser.slidePanel).
    private var leaving: [ObjectIdentifier: Page] = [:]

    /// Each window's website, and when the panel closed on it (putAway).
    private var kept: [ObjectIdentifier: (page: Page, since: Date)] = [:]
    /// Where one was when the clock or short memory let go of it, and whose
    /// sign-ins it had, for the panel to open there again. In memory only.
    private var left: [ObjectIdentifier: (url: URL, store: WKWebsiteDataStore)] = [:]

    /// The page up in this window's panel, for the bench.
    func web(in browser: Browser) -> WKWebView? { pages[ObjectIdentifier(browser)]?.web }

    /// What the panel shows: that page, or the one it closed on until it has
    /// slid away.
    private func seen(in browser: Browser) -> Page? {
        pages[ObjectIdentifier(browser)] ?? leaving[ObjectIdentifier(browser)]
    }
    func seenWeb(in browser: Browser) -> WKWebView? { seen(in: browser)?.web }
    fileprivate func seenSite(in browser: Browser) -> SitePanelDelegate? { seen(in: browser)?.delegate as? SitePanelDelegate }

    /// The panel closing: its page stays in it, and is let go once it is out
    /// of the window (`slidAway`).
    func leave(in browser: Browser) {
        leaving[ObjectIdentifier(browser)] = pages[ObjectIdentifier(browser)]
    }

    func slidAway(in browser: Browser) {
        let key = ObjectIdentifier(browser)
        // Unless the panel was opened on it again first.
        guard let page = leaving.removeValue(forKey: key), pages[key] !== page else { return }
        if kept[key]?.page === page { page.web.removeFromSuperview() } else { close(page) }
    }

    /// Every page in a panel: in front, parked, or kept since it closed.
    var webs: [WKWebView] { (Array(pages.values) + parked.values.joined().map(\.page) + kept.values.map(\.page)).map(\.web) }

    /// The websites up in a panel, or kept since it closed, in every window:
    /// they follow Pages at 120 Hz as tabs do (FrameRate). An extension's own
    /// page is made from the extension's configuration and isn't among them.
    var siteViews: [WKWebView] {
        (pages.values + kept.values.map(\.page)).compactMap { $0.owner == nil ? $0.web : nil }
    }

    /// A website's page that arrived (committed) in this window's panel: what
    /// its line names, what goes to a tab and what follows a space switch.
    /// Not where it is only on its way to.
    func siteArrived(in browser: Browser) -> URL? {
        (pages[ObjectIdentifier(browser)]?.delegate as? SitePanelDelegate)?.arrived
    }

    fileprivate func siteDelegate(in browser: Browser) -> SitePanelDelegate? {
        pages[ObjectIdentifier(browser)]?.delegate as? SitePanelDelegate
    }

    /// For the bench: the website's page as its line shows it, and how often
    /// it was made again after a crash.
    func siteReport(in browser: Browser) -> [String: Any] {
        guard let delegate = siteDelegate(in: browser) else { return [:] }
        return ["arrived": delegate.arrived?.absoluteString ?? "", "line": SiteLine.Seen.name(delegate.arrived),
                "reloads": delegate.reloads, "gaveUp": delegate.gaveUp]
    }

    /// For the bench: WebKit's word that the page's process is gone, as a
    /// crash gives it.
    func siteCrashed(in browser: Browser) {
        guard let page = pages[ObjectIdentifier(browser)], let delegate = page.delegate as? SitePanelDelegate else { return }
        delegate.webViewWebContentProcessDidTerminate(page.web)
    }

    @available(macOS 15.4, *)
    func load(_ url: URL, from context: WKWebExtensionContext, in browser: Browser, for tab: Tab.ID? = nil) -> Bool {
        let key = ObjectIdentifier(browser)
        // The same page already up: left as it is.
        if let page = pages[key], page.web.url == url { return true }
        // This tab's own panel, kept while another tab was in front.
        if let tab, let index = parked[key]?.firstIndex(where: { $0.tab == tab }) {
            let kept = parked[key]!.remove(at: index).page
            if kept.owner == context.uniqueIdentifier, kept.first == url {
                putAway(in: browser)
                pages[key] = kept
                return true
            }
            close(kept)
        }
        putAway(in: browser)
        guard let configuration = context.webViewConfiguration else { return false }
        ExtensionSandbox.attach(configuration, for: context)
        // No window opens from the panel without a click.
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 380, height: 600), configuration: configuration)
        let delegate = PanelDelegate(browser: browser, base: context.baseURL, first: url)
        web.navigationDelegate = delegate
        web.uiDelegate = delegate
        web.allowsMagnification = true
        if #available(macOS 13.3, *) { web.isInspectable = true }
        SidePanelPages.holdForFirstFrame(web)
        web.load(URLRequest(url: url))
        pages[key] = Page(web: web, delegate: delegate, owner: context.uniqueIdentifier, first: url)
        return true
    }

    /// The tab's own panel, its tab no longer in front: out of the window
    /// and kept, page and all, for when the tab comes back.
    func park(_ tab: Tab.ID, in browser: Browser) {
        let key = ObjectIdentifier(browser)
        guard let page = pages.removeValue(forKey: key) else { return }
        guard page.owner != nil else { return close(page) }
        // The keys first, or a password field in it keeps the lock (#693).
        SecureInput.resign(page.web)
        page.web.removeFromSuperview()
        SecureInput.scheduleRelease()
        var kept = (parked[key] ?? []).filter { old in
            guard old.tab == tab else { return true }
            close(old.page)
            return false
        }
        kept.append((tab, page))
        while kept.count > Self.keeps { close(kept.removeFirst().page) }
        parked[key] = kept
    }

    /// How many tabs' panels this window keeps behind, for the bench.
    func parkedCount(in browser: Browser) -> Int { parked[ObjectIdentifier(browser)]?.count ?? 0 }

    /// The panel is done with its page. A website's is taken out of the window
    /// and kept as it is, silent, for when the panel opens on it again; any
    /// other is let go, and so is a website with nothing to come back to (it
    /// never arrived, or keeps crashing) and a private window's, whose pages
    /// leave nothing behind once closed.
    func putAway(in browser: Browser) {
        let key = ObjectIdentifier(browser)
        guard !browser.isPrivate, let page = pages[key], let delegate = page.delegate as? SitePanelDelegate,
              PanelSites.allowed(delegate.arrived), !delegate.gaveUp else { return drop(in: browser) }
        pages[key] = nil
        // Paused before it is suspended, so no song or film starts again by
        // itself once it is back. An AudioContext does go on as it was: WebKit
        // only interrupts that one. Empty handlers, not nil: see Tab.discard
        // (#1031).
        page.web.pauseAllMediaPlayback {}
        page.web.setAllMediaPlaybackSuspended(true) {}
        page.web.closeAllMediaPresentations {}
        // The keys first, or a password field in it keeps the lock (#693).
        SecureInput.resign(page.web)
        // Sliding away with the panel: once it is gone (slidAway).
        if leaving[key] !== page { page.web.removeFromSuperview() }
        SecureInput.scheduleRelease()
        dropKept(key)
        kept[key] = (page, Date())
    }

    /// The website kept since the panel closed, back in it as it was left:
    /// where it is. Only with the sign-ins it had, and if `wanted`; nil
    /// otherwise, and it stays kept.
    func resumeSite(in browser: Browser, if wanted: (URL) -> Bool) -> URL? {
        let key = ObjectIdentifier(browser)
        guard let page = kept[key]?.page, let arrived = (page.delegate as? SitePanelDelegate)?.arrived,
              page.web.configuration.websiteDataStore === browser.panelStore(browser.spaceID), wanted(arrived)
        else { return nil }
        kept[key] = nil
        drop(in: browser)
        page.web.setAllMediaPlaybackSuspended(false) {}
        pages[key] = page
        return arrived
    }

    /// Where the website let go of since the panel closed was, for the same
    /// sign-ins.
    func siteLeft(in browser: Browser) -> URL? {
        guard let left = left[ObjectIdentifier(browser)], left.store === browser.panelStore(browser.spaceID) else { return nil }
        return left.url
    }

    /// Whether the panel has a website of its own to open on again, kept or
    /// let go of since, for this space's sign-ins.
    func canResume(in browser: Browser) -> Bool {
        let store = browser.panelStore(browser.spaceID)
        return kept(in: browser)?.web.configuration.websiteDataStore === store || siteLeft(in: browser) != nil
    }

    /// The website a window keeps, and since when.
    func kept(in browser: Browser) -> (web: WKWebView, since: Date)? {
        kept[ObjectIdentifier(browser)].map { ($0.page.web, $0.since) }
    }

    /// For the bench and the tests: as if the panel had closed so much earlier.
    func age(_ seconds: TimeInterval, in browser: Browser) {
        kept[ObjectIdentifier(browser)]?.since -= seconds
    }

    /// Lets go of the website a window keeps, by the clock or for its memory:
    /// never one holding something typed and not sent, nor one in the middle
    /// of anything (Browser.busy). Those are asked again at the next look.
    /// `done`: whether it went.
    func letKeptGo(in browser: Browser, done: @escaping (Bool) -> Void = { _ in }) {
        let key = ObjectIdentifier(browser)
        guard let (page, since) = kept[key], browser.busy(page.web) == nil else { return done(false) }
        PageDrafts.unsaved(in: page.web as? any DraftHolder) { [weak self, weak browser] typed in
            // Asking took a moment: it may be back in the panel by now.
            guard let self, let browser, !typed, let now = kept[key], now.since == since,
                  browser.busy(now.page.web) == nil else { return done(false) }
            letGo(key)
            done(true)
        }
    }

    /// The kept page gone, and where it was written down for the next opening.
    fileprivate func letGo(_ key: ObjectIdentifier) {
        guard let page = kept[key]?.page else { return }
        left[key] = (page.delegate as? SitePanelDelegate)?.arrived.map { ($0, page.web.configuration.websiteDataStore) }
        dropKept(key)
    }

    private func dropKept(_ key: ObjectIdentifier) {
        guard let page = kept.removeValue(forKey: key)?.page else { return }
        close(page)
        // Its memory is what it goes for: a view something still holds has
        // its page closed by hand, as a tab's has (Tab.discard).
        Web.close(page.web, ifHeldFor: Web.heldGrace)
    }

    /// Sites or history cleared, or a space's sign-ins erased: nothing of a
    /// closed panel stays behind, not where it was either, typed in or not.
    /// Every window's, or only a page on one of `hosts`, or signed in to `store`.
    func forgetKept(on hosts: [String]? = nil, in store: WKWebsiteDataStore? = nil) {
        func goes(_ url: URL?, _ from: WKWebsiteDataStore) -> Bool {
            guard store == nil || store === from else { return false }
            guard let hosts else { return true }
            guard let host = url?.host() else { return false }
            return hosts.contains { Browser.siteOwns(host, host: $0) }
        }
        for (key, (page, _)) in kept
        where goes((page.delegate as? SitePanelDelegate)?.arrived, page.web.configuration.websiteDataStore) { dropKept(key) }
        left = left.filter { !goes($0.value.url, $0.value.store) }
    }

    private func close(_ page: Page) {
        // Still seen, sliding away with the panel: once it is gone.
        if leaving.values.contains(where: { $0 === page }) { return SecureInput.resign(page.web) }
        page.web.stopLoading()
        page.web.navigationDelegate = nil
        page.web.uiDelegate = nil
        SecureInput.resign(page.web)
        page.web.removeFromSuperview()
        SecureInput.scheduleRelease()
    }

    /// A website, in a page made as a tab's is in `space` (Web.configuration):
    /// its store, its user agent, extensions where tabs have them. Never a
    /// private tab's store. No window opens from it without a click.
    /// One website a window: one kept since the panel closed goes for it.
    func loadSite(_ url: URL, space: UUID, in browser: Browser) {
        let key = ObjectIdentifier(browser)
        drop(in: browser)
        dropKept(key)
        left[key] = nil
        // The window's profile's store for that space: signed in where
        // this window's tabs are, never another profile's.
        Store.network()
        let configuration = Web.configuration(space: space, store: browser.panelStore(space))
        FrameRate.apply(to: configuration.preferences)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let web = PanelSiteView(frame: NSRect(x: 0, y: 0, width: 380, height: 600), configuration: configuration)
        let delegate = SitePanelDelegate(browser: browser)
        delegate.watch(web)
        web.navigationDelegate = delegate
        web.uiDelegate = delegate
        web.allowsMagnification = true
        web.allowsBackForwardNavigationGestures = true
        // The Web Inspector as for a tab, by the same rule (Web.inspectable).
        Web.inspectable(web)
        SidePanelPages.holdForFirstFrame(web)
        // Shield, as a tab's page has it (Tab.build): the list now, or as
        // soon as it is ready. Without it the panel loaded every ad and
        // tracker a tab beside it was spared (#1686). And the handlers of
        // Refuse cookie banners and of what is typed, for their scripts (dress).
        let controller = configuration.userContentController
        controller.addScriptMessageHandler(Autoconsent.shared, contentWorld: Autoconsent.world, name: Autoconsent.name)
        controller.add(PageDrafts.shared, contentWorld: Web.world, name: PageDrafts.name)
        Shield.shared.protect(controller)
        SidePanelPages.dress(web, for: url)
        pages[key] = Page(web: web, delegate: delegate)
        // Not before Shield's list is ready, at launch (see Shield.whenReady),
        // nor the sign-ins of the last run (SessionCookies.beforeLoad), and
        // not into a page another site has replaced meanwhile.
        let store = configuration.websiteDataStore
        Shield.shared.whenReady { [weak self, weak web] in
            SessionCookies.beforeLoad(in: store) {
                guard let self, let web, self.pages[key]?.web === web else { return }
                web.load(URLRequest(url: url))
            }
        }
    }

    /// The website's page, nil while the panel holds anything else.
    func site(in browser: Browser) -> WKWebView? {
        guard let page = pages[ObjectIdentifier(browser)], page.delegate is SitePanelDelegate else { return nil }
        return page.web
    }

    /// The website up in this window's panel, and the one kept since it closed.
    func sites(in browser: Browser) -> [WKWebView] {
        [site(in: browser), kept(in: browser)?.web].compactMap { $0 }
    }

    /// What a page of its site wears in a tab, into the website's next
    /// document (Tab.arm): its Boost's sheet and colour (SiteStyles.swift)
    /// and Darken This Site (Dusk.swift). Without them a site's own CSS
    /// was worn in a tab and not beside it (#1649). And what spares a tab
    /// its ads (#1686): Shield's list on or off for the site, as Browser's
    /// decidePolicyFor tunes a tab's, YouTube's ad scripts, the elements
    /// hidden on the site, and Refuse cookie banners. And your own page
    /// scripts (UserScripts.swift), which ran in a tab and not beside it
    /// (upstream Search #2614). And whether something is typed in it, for when
    /// the panel closes (PageDrafts). Only those: the rest of a tab's scripts
    /// talk to a Tab this page doesn't have. Asked for again at each address
    /// on the way, so a redirect gets what the page it ends on wears.
    static func dress(_ web: WKWebView, for url: URL?) {
        let host = SiteStyles.host(of: url)
        let controller = web.configuration.userContentController
        Shield.shared.tune(controller, for: host)
        var scripts: [WKUserScript] = []
        // Ahead of them all, as in a tab.
        if OwnWorlds.closedRoots {
            scripts.append(Armed.script(OwnWorlds.guarding, .atDocumentStart, mainFrameOnly: false, in: Web.world))
        }
        scripts.append(Armed.script(PageDrafts.script, .atDocumentStart, mainFrameOnly: false, in: Web.world))
        if Autoconsent.on, let consent = Autoconsent.script {
            scripts.append(consent)
        }
        scripts += YouTubeAds.scripts(for: host)
        let veils = Shared.curtain.css(on: host)
        if !veils.isEmpty {
            scripts.append(Armed.script(Veiling.style(veils), .atDocumentStart, mainFrameOnly: true, in: Web.world))
        }
        if let style = SiteStyles.shared.css(on: host) {
            scripts.append(Armed.script(SiteStyles.script(style), .atDocumentStart, mainFrameOnly: true, in: Web.world))
        }
        if let colour = BoostColours.script(SiteStyles.shared.tint(on: host)) {
            scripts.append(Armed.script(colour, .atDocumentStart, mainFrameOnly: true, in: Web.world))
        }
        if let dusk = Dusk.shared.script(for: host) {
            scripts.append(Armed.script(dusk, .atDocumentStart, mainFrameOnly: false, in: Web.world))
        }
        scripts += UserScripts.shared.scripts(for: url)
        guard !controller.userScripts.elementsEqual(scripts, by: ===) else { return }
        controller.removeAllUserScripts()
        scripts.forEach(controller.addUserScript)
    }

    /// A site's Boost changed, or Darken This Site (`host` nil: whatever the
    /// page is on): the website's next document, and the page up now or kept
    /// since the panel closed, as Browser.restyle does a tab's.
    func restyleSite(_ host: String?, in browser: Browser) {
        for web in sites(in: browser) {
            let here = SiteStyles.host(of: web.url)
            guard host == nil || here == host else { continue }
            Self.dress(web, for: web.url)
            web.callInSearch(SiteStyles.live, arguments: ["css": SiteStyles.shared.css(on: here) ?? ""])
            web.callInSearch(BoostColours.live, arguments: ["config": BoostColours.config(SiteStyles.shared.tint(on: here))])
            web.evaluateInSearch(Dusk.shared.update(for: here))
        }
    }

    /// A web view that has never drawn is opaque white: in dark mode the
    /// panel flashed it on opening, before its page came (idea 467). Unseen,
    /// over the panel's own ground, until WebKit says the page has drawn
    /// something (firstFrame), as a tab's page is (PageView.holdForFirstFrame).
    static func holdForFirstFrame(_ web: WKWebView) {
        let observe = NSSelectorFromString("_setObservedRenderingProgressEvents:")
        guard web.responds(to: observe) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, UInt) -> Void
        unsafeBitCast(web.method(for: observe), to: Setter.self)(web, observe, PageView.firstFrame)
        web.alphaValue = 0
    }

    /// The panel's page has drawn, or is done: in, quickly.
    static func showFirstFrame(_ web: WKWebView) {
        guard web.alphaValue < 1 else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.duration(.reveal)
            web.animator().alphaValue = 1
        }
    }

    func drop(in browser: Browser) {
        guard let page = pages.removeValue(forKey: ObjectIdentifier(browser)) else { return }
        close(page)
    }

    func bind(_ content: SidePanelContent, to tab: Tab.ID, in browser: Browser) {
        bound[ObjectIdentifier(browser), default: [:]][tab] = content
    }

    /// The tab's panel is done with (closed, the tab gone): its kept page too.
    func unbind(_ tab: Tab.ID, in browser: Browser) {
        let key = ObjectIdentifier(browser)
        bound[key]?[tab] = nil
        parked[key] = parked[key]?.filter { kept in
            guard kept.tab == tab else { return true }
            close(kept.page)
            return false
        }
    }

    func bound(to tab: Tab.ID, in browser: Browser) -> SidePanelContent? {
        bound[ObjectIdentifier(browser)]?[tab]
    }

    /// A window gone for good: none of its tabs will bring a panel back, and
    /// its panel won't open on the website it kept.
    func forget(in browser: Browser) {
        let key = ObjectIdentifier(browser)
        bound[key] = nil
        parked.removeValue(forKey: key)?.forEach { close($0.page) }
        dropKept(key)
        left[key] = nil
        slidAway(in: browser)
    }

    /// An extension gone: its panels with it.
    func forget(_ id: String, in browsers: [Browser]) {
        for browser in browsers {
            if case .page(let shown, _, _) = browser.sidePanel, shown == id { browser.closeSidePanel(sliding: false) }
            bound[ObjectIdentifier(browser)] = bound[ObjectIdentifier(browser)]?.filter {
                if case .page(let owner, _, _) = $0.value { return owner != id }
                return true
            }
            parked[ObjectIdentifier(browser)] = parked[ObjectIdentifier(browser)]?.filter { kept in
                guard kept.page.owner == id else { return true }
                close(kept.page)
                return false
            }
        }
    }
}

/// The website's page view. It says whether something is typed in it, as a
/// tab's does.
final class PanelSiteView: WKWebView, DraftHolder {
    var draftFrames: [WKFrameInfo] = []
}

/// A website in the panel: its own pages stay in it, a window it opens goes
/// to a tab, only on a click, and nothing but the web loads in it. It never
/// gets the camera, the microphone or the screen: it stays beside every tab,
/// so nobody could tell which page is listening.
@MainActor
private final class SitePanelDelegate: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    weak var browser: Browser?
    init(browser: Browser) { self.browser = browser }

    /// The window, for a page that asks its size: a site in the panel reads
    /// it as a tab's page does (see Browser.windowFrame, #666).
    @objc(_webView:getWindowFrameWithCompletionHandler:)
    func webView(_ webView: WKWebView, getWindowFrameWithCompletionHandler done: @escaping (CGRect) -> Void) {
        done(browser?.windowFrame(for: webView) ?? webView.window?.frame ?? .zero)
    }

    /// The page that arrived: set when a main-frame navigation commits, and
    /// as the address moves inside the same site (a link the page handles
    /// itself, history.pushState). A page only asked for, or on its way,
    /// leaves it as it was, so the line never names a site not yet there.
    @Published private(set) var arrived: URL?
    private var watching: NSKeyValueObservation?

    func watch(_ web: WKWebView) {
        watching = web.observe(\.url, options: [.new]) { [weak self] web, _ in
            let now = web.url
            DispatchQueue.main.async {
                guard let self, let now, let was = self.arrived, Self.sameSite(now, was) else { return }
                self.arrived = now
            }
        }
    }

    static func sameSite(_ a: URL, _ b: URL) -> Bool {
        a.scheme?.lowercased() == b.scheme?.lowercased() && a.host()?.lowercased() == b.host()?.lowercased() && a.port == b.port
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        arrived = webView.url
        (webView as? PanelSiteView)?.draftFrames.removeAll()
    }

    /// Kept since the panel closed, out of sight.
    private func isKept(_ web: WKWebView) -> Bool {
        browser.flatMap { SidePanelPages.shared.kept(in: $0) }?.web === web
    }

    /// WebKit's warning about a fraudulent site: its Go Back closes the panel
    /// where there is nothing before the page (FraudWarning.swift).
    @objc(_webViewDidShowSafeBrowsingWarning:)
    func webViewDidShowSafeBrowsingWarning(_ webView: WKWebView) {
        FraudWarning.shown(over: webView) { [weak self] _ in self?.browser?.closeSidePanel(keeping: false) }
    }

    @objc(_webView:renderingProgressDidChange:)
    func webView(_ webView: WKWebView, renderingProgressDidChange events: UInt) {
        if events & PageView.firstFrame != 0 { SidePanelPages.showFirstFrame(webView) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        SidePanelPages.showFirstFrame(webView)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        SidePanelPages.showFirstFrame(webView)
    }

    /// Crashes in a row: the page is made again twice a minute at most, then
    /// left as it is (the panel's line still closes it or opens it in a tab).
    private var crashes = CrashCount()

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        if navigationAction.shouldPerformDownload { return decisionHandler(.cancel, preferences) }
        guard navigationAction.targetFrame?.isMainFrame == true else { return decisionHandler(.allow, preferences) }
        let url = navigationAction.request.url
        guard PanelSites.allowed(url) || url?.scheme?.lowercased() == "about" else { return decisionHandler(.cancel, preferences) }
        // The last moment before the next document: its site's Boost, as a
        // tab's is put in here too (Browser's decidePolicyFor).
        SidePanelPages.dress(webView, for: url)
        // Never a private tab's store, so by the switch alone.
        PrivacySignal.apply(to: preferences, shy: false)
        decisionHandler(.allow, preferences)
    }

    /// A link to a new window: a tab, after a click in the panel. Never from
    /// a page nobody sees.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if !isKept(webView), PanelSites.allowed(navigationAction.request.url), let url = navigationAction.request.url {
            browser?.open(url, foreground: true)
        }
        return nil
    }

    /// No camera, no microphone.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }

    /// No screen sharing: answered here, as no (0), so WebKit never shows
    /// its picker for the panel.
    @objc(_webView:requestDisplayCapturePermissionForOrigin:initiatedByFrame:withSystemAudio:decisionHandler:)
    func displayCapture(_ web: WKWebView, origin: WKSecurityOrigin, frame: WKFrameInfo, systemAudio: Bool,
                        decisionHandler: @escaping (Int) -> Void) {
        decisionHandler(0)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // Kept, there is nothing left to keep: it loads as the panel opens.
        if let browser, isKept(webView) { return SidePanelPages.shared.letGo(ObjectIdentifier(browser)) }
        guard crashes.another() else { return }
        reloads += 1
        webView.reload()
    }

    /// How many times the page was made again, for the bench.
    private(set) var reloads = 0
    var gaveUp: Bool { crashes.gaveUp }
}

/// The panel page's own delegate: a link it opens elsewhere goes to a tab,
/// its camera and microphone are asked for as any extension page's are, and
/// recording the screen is Search's own call only (see ExtensionCapture).
@MainActor
private final class PanelDelegate: NSObject, WKNavigationDelegate, WKUIDelegate {
    weak var browser: Browser?
    /// The extension's own pages, the only ones the panel itself shows.
    let base: URL
    /// The touch a tab was last opened for: one click, one tab, whatever a
    /// script does with it in the second after.
    private var usedTouch: Date?
    /// The page the panel was opened on, a tab's if it fails to load.
    let first: URL
    /// The first page came up: a failure after it is the page's own.
    private var loaded = false
    init(browser: Browser, base: URL, first: URL) { self.browser = browser; self.base = base; self.first = first }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        SidePanelPages.showFirstFrame(webView)
    }

    @objc(_webView:renderingProgressDidChange:)
    func webView(_ webView: WKWebView, renderingProgressDidChange events: UInt) {
        if events & PageView.firstFrame != 0 { SidePanelPages.showFirstFrame(webView) }
    }

    /// A frame of the page's that can't work in the panel here, as its
    /// response arrives: the page is told what the site would tell it, and
    /// shows what it shows without that frame (PanelFrameFallback). Every
    /// other answer is WebKit's default.
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if !navigationResponse.isForMainFrame, let script = PanelFrameFallback.script(for: navigationResponse.response.url) {
            webView.evaluateJavaScript(script) { _, _ in }
        }
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .cancel)
    }

    /// The panel's page never came up (a missing file, a page WebKit
    /// refuses): it opens as a tab instead, as it did before the panel.
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fellThrough(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fellThrough(error)
    }

    private func fellThrough(_ error: Error) {
        // Cancelled is the panel's own doing (a link sent to a tab, a
        // download refused), not a page that failed.
        guard !loaded, (error as NSError).code != NSURLErrorCancelled,
              (error as NSError).code != 102 // WebKitErrorFrameLoadInterruptedByPolicyChange
        else { return }
        loaded = true
        // After WebKit's turn: this delegate goes with the page it drops.
        let url = first
        DispatchQueue.main.async { [weak browser] in browser?.sidePanelFailed(url) }
    }

    /// Its web process gone: the page is made again where it was.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if loaded { webView.reload() } else { fellThrough(NSError(domain: "Search", code: 1)) }
    }

    /// The same rule as tabs.create and a popup's links: never a file on
    /// this Mac, never javascript:.
    private func openInTab(_ url: URL?) {
        guard #available(macOS 15.4, *), let url, (try? Extensions.mayOpen(url)) != nil, let browser else { return }
        browser.open(url, foreground: true)
    }

    /// One of this extension's pages.
    private func own(_ url: URL) -> Bool {
        url.scheme?.lowercased() == base.scheme?.lowercased() && url.host?.lowercased() == base.host?.lowercased()
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        openInTab(navigationAction.request.url)
        return nil
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        guard let browser else { return decisionHandler(.deny) }
        browser.askedForCapture(webView, origin: origin, frame: frame, type: type, decisionHandler: decisionHandler)
    }

    @objc(_webView:requestDisplayCapturePermissionForOrigin:initiatedByFrame:withSystemAudio:decisionHandler:)
    func displayCapture(_ web: WKWebView, origin: WKSecurityOrigin, frame: WKFrameInfo, systemAudio: Bool,
                        decisionHandler: @escaping (Int) -> Void) {
        if #available(macOS 15.4, *) { decisionHandler(ExtensionCapture.shared.displayDecision(for: web)) } else { decisionHandler(0) }
    }

    /// navigator.permissions for the camera or microphone: what was answered
    /// for the extension (Browser.extensionPermission, #2122).
    @objc(_webView:queryPermission:forOrigin:completionHandler:)
    func webView(_ webView: WKWebView, queryPermission name: String, forOrigin origin: WKSecurityOrigin,
                 completionHandler: @escaping (WKPermissionDecision) -> Void) {
        completionHandler(Browser.extensionPermission(name, origin: origin, in: webView))
    }

    /// A download the panel starts is the browser's, as from any page. The
    /// panel itself only ever shows the extension's own pages: it has no
    /// address to read, and stays beside every tab, so a website in it would
    /// be a page nobody can tell the address of. A site the panel goes to
    /// opens in a tab instead. Frames inside the page are the page's business
    /// (ChatGPT's and Claude's panels show their site in one).
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.shouldPerformDownload { return decisionHandler(.cancel) }
        guard navigationAction.targetFrame?.isMainFrame == true, let url = navigationAction.request.url else {
            return decisionHandler(.allow)
        }
        if own(url) { return decisionHandler(.allow) }
        // A blank document, only as the extension's own page asks for one.
        if url.scheme?.lowercased() == "about",
           let from = navigationAction.sourceFrame.request.url, own(from) {
            return decisionHandler(.allow)
        }
        decisionHandler(.cancel)
        // Into a tab only for a link followed or a form sent by a hand: a
        // real click or key in the panel this last second (a script's own
        // element.click() counts as a link too). A page setting `location`
        // over and over by itself would otherwise fill the window with tabs.
        guard #available(macOS 15.4, *), [.linkActivated, .formSubmitted].contains(navigationAction.navigationType),
              let browser, let touch = base.host.flatMap({ Extensions.touched[Extensions.of(browser.profileID).scoped($0)] }),
              Date().timeIntervalSince(touch) < 1, touch != usedTouch
        else { return }
        usedTouch = touch
        openInTab(url)
    }
}

/// Frames an extension's panel shows that can't work in Search, and what
/// the extension does without them.
///
/// Claude in Chrome (idea 686): for paid accounts its panel is claude.ai
/// itself, /cic/new in a frame, signed in by claude.ai's own session
/// cookies. Those are SameSite=Lax, and WebKit counts a frame in an
/// extension's page as another site, so it sends them none (Chrome counts
/// a site the extension may reach as the same site). The frame is signed
/// out, sends the panel nothing and stays empty; and the panel's own call
/// to claude.ai, which Search signs in (ExtensionFetch), says you are
/// signed in, so it never shows its "can't load" page either: a blank
/// panel. Claude's panel has its own way out, for a claude.ai that can't
/// host it there: claude.ai posts `cic_sidepanel_cowork_unavailable`, and
/// the panel shows the chat it had before, which runs on the extension's
/// own sign-in. That message is what the panel is given here, as the frame
/// starts, before it has shown anything. Drop this once WebKit sends a
/// frame in an extension's page its site's Lax cookies.
enum PanelFrameFallback {
    /// claude.ai's hosts, as Claude's panel accepts its messages from them.
    static let claudeHosts = ["claude.ai", "preview.claude.ai"]

    /// Test runs can add a local stand-in for claude.ai
    /// (`test.claudeHosts` in the test settings), so a fixture extension
    /// can be checked without claude.ai.
    static var claudeHostsThisRun: [String] {
        guard Store.testing else { return claudeHosts }
        return claudeHosts + (Store.settings.stringArray(forKey: "test.claudeHosts") ?? [])
    }

    /// What to run in the panel's page for a frame of it loading `url`:
    /// nil for every frame but Claude's panel on claude.ai.
    static func script(for url: URL?, hosts: [String] = claudeHostsThisRun) -> String? {
        guard let url, let host = url.host?.lowercased(), hosts.contains(host),
              url.path == "/cic" || url.path.hasPrefix("/cic/")
        else { return nil }
        let local = !claudeHosts.contains(host)
        // Its listener takes claude.ai's origin only; a stand-in's https.
        guard url.scheme?.lowercased() == "https" || local else { return nil }
        return """
        window.dispatchEvent(new MessageEvent("message", { origin: "https://claude.ai", \
        data: { type: "cic_sidepanel_cowork_unavailable" } }));
        """
    }
}

// MARK: - what the card shows

/// What is in the side panel, filling the card the window gives it.
struct SidePanelView: View {
    @ObservedObject var browser: Browser

    var body: some View {
        switch browser.sidePanel ?? browser.foldHold.closing {
        case .page(let id, _, _):
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    if #available(macOS 15.4, *), let icon = Extensions.of(browser.profileID).contexts[id]?.webExtension.icon(for: CGSize(width: 16, height: 16)) {
                        Image(nsImage: icon).resizable().interpolation(.high).frame(width: 14, height: 14)
                    }
                    Text(Browser.extensionName(id))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Door(icon: "xmark", help: "Close") { browser.closeSidePanel() }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                Rectangle().fill(Palette.hairline).frame(height: 1)
                PanelPage(web: SidePanelPages.shared.seenWeb(in: browser))
            }
        case .site:
            VStack(spacing: 0) {
                // Its own line for each page made: a new site's line
                // watches the new page, not the one let go.
                if let delegate = SidePanelPages.shared.seenSite(in: browser) {
                    SiteLine(browser: browser, delegate: delegate).id(ObjectIdentifier(delegate))
                }
                Rectangle().fill(Palette.hairline).frame(height: 1)
                PanelPage(web: SidePanelPages.shared.seenWeb(in: browser))
            }
        case .downloads:
            // As tall as the panel, as its list is in a tab.
            DownloadsPanel(browser: browser, loot: browser.loot, compact: true,
                           close: { browser.closeSidePanel() })
                .environment(\.asTab, true)
                .asksSitesForIcons(in: browser)
        case nil:
            Color.clear
        }
    }
}

/// A website's line above it in the panel: where it is, since it stays
/// beside every tab, then into a tab of its own, and close.
private struct SiteLine: View {
    @ObservedObject var browser: Browser
    @StateObject private var seen: Seen

    init(browser: Browser, delegate: SitePanelDelegate) {
        self.browser = browser
        _seen = StateObject(wrappedValue: Seen(delegate))
    }

    /// The address of the page that arrived, as it changes.
    @MainActor final class Seen: ObservableObject {
        @Published var host = ""
        private var watch: AnyCancellable?
        init(_ delegate: SitePanelDelegate) {
            host = Seen.name(delegate.arrived)
            watch = delegate.$arrived.receive(on: DispatchQueue.main).sink { [weak self] url in
                self?.host = Seen.name(url)
            }
        }
        nonisolated static func name(_ url: URL?) -> String {
            guard let url, let host = url.host() else { return "" }
            return Address.withoutWWW(host) + (url.scheme?.lowercased() == "http" ? " (not secure)" : "")
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(seen.host)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            Door(icon: "arrow.up.forward.square", help: "Open in a Tab") { browser.sitePanelToTab() }
            Door(icon: "xmark", help: "Close") { browser.closeSidePanel() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// The page in the panel. It is handed the page itself, not the window:
/// SwiftUI only updates a representable whose values changed, and the window
/// stays the same object when another site (or the same one again, from
/// View › Side Panel) replaces the page. Holding the window, the holder kept
/// the page just let go, taken out of it, and the panel stayed white.
private struct PanelPage: NSViewRepresentable {
    let web: WKWebView?

    func makeNSView(context: Context) -> NSView {
        let holder = NSView()
        place(in: holder)
        return holder
    }

    func updateNSView(_ holder: NSView, context: Context) { place(in: holder) }

    private func place(in holder: NSView) {
        guard let web else {
            holder.subviews.forEach { $0.removeFromSuperview() }
            return
        }
        guard web.superview !== holder else { return }
        holder.subviews.forEach { $0.removeFromSuperview() }
        web.removeFromSuperview()
        // Not laid out yet, it has no size: a kept page put in it at none
        // would be laid out so too, and lose its place.
        if holder.bounds.isEmpty { holder.setFrameSize(web.frame.size) }
        web.frame = holder.bounds
        web.autoresizingMask = [.width, .height]
        holder.addSubview(web)
    }
}

/// The panel beside the page, on the side away from the column. With the
/// page as a card it is a card of its own after the same gap; edge to edge,
/// it meets the page at a hairline. The gap, or a strip along the hairline,
/// is its handle, with a small pill in the middle (see Grip): dragged, the panel is wider or narrower, kept within
/// reason and remembered; double-clicked, back to where it starts.
struct SidePanelBeside: View {
    @ObservedObject var browser: Browser
    @ObservedObject var prefs: Preferences
    /// On the left of the page, the column being on its right.
    let onLeft: Bool
    /// The page as a card, and so this one.
    let card: Bool
    /// As wide as it is drawn: the width asked for, or less in a narrow window.
    let width: CGFloat
    /// The width while the handle is held, nil once it is let go, for the
    /// window to draw the panel and the page at (see HeldEdges).
    var onDrag: (CGFloat?) -> Void = { _ in }

    @State private var start: CGFloat?
    /// The width while the handle is held. The setting is written once, when
    /// it is let go, as the column's is (see SideBar.edge).
    @State private var live: CGFloat?
    @State private var over = false

    var body: some View {
        HStack(spacing: 0) {
            if !onLeft { edge }
            SidePanelView(browser: browser)
                .background(Palette.ground)
                .modifier(CardEdge(on: card))
                .frame(width: width)
            if onLeft { edge }
        }
    }

    /// The card's gap, or the hairline, with the handle on it.
    @ViewBuilder private var edge: some View {
        if card {
            handle.frame(width: Metrics.cardGap)
        } else {
            Rectangle().fill(Palette.hairline).frame(width: 1)
                .overlay { handle.frame(width: 7) }
        }
    }

    /// The whole edge takes the pointer; a small pill in the middle of it
    /// shows under the pointer and while held (see Grip).
    private var handle: some View {
        EdgeGrip(lit: over || start != nil)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { inside in
                guard inside != over else { return }
                over = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let from = start ?? prefs.sidePanelWidth
                        if start == nil { start = from }
                        let moved = drag.translation.width
                        let wanted = from + (onLeft ? moved : -moved)
                        let kept = Preferences.sidePanelWidths
                        live = min(max(wanted, kept.lowerBound), kept.upperBound)
                        onDrag(live)
                    }
                    .onEnded { _ in
                        if let live { prefs.sidePanelWidth = live }
                        live = nil
                        start = nil
                        onDrag(nil)
                    }
            )
            // Double-click: back to where it starts.
            .onTapGesture(count: 2) { prefs.sidePanelWidth = Preferences.sidePanelStart }
            // Gone while held, the gesture never ends (see SideBar).
            .onDisappear {
                guard live != nil else { return }
                live = nil
                start = nil
                onDrag(nil)
            }
    }
}
