import AppKit
import WebKit

// How Watch This… sees a page (PageWatch.swift): the picking, on the page
// in front, and the looks after that, at the page opened again out of sight.

/// One look: the page opened in a view of its own, the part's words read
/// once they hold still, and the view gone again.
@MainActor
final class WatchLook: NSObject {
    private let url: URL
    private let path: [String]
    private let web: WKWebView
    /// The page's document has come, and all it asked for as it loaded.
    private var came = false
    private var loaded: Date?
    private var broken = false

    /// Longest a look takes, and how long a loaded page gets to put the part
    /// there: many build themselves from a script afterwards.
    private static let most: TimeInterval = 40
    private static let settles: TimeInterval = 10

    init(_ url: URL, path: [String], width: Double, space: UUID, signedIn: Bool) {
        self.url = url
        self.path = path
        // Signed out: a store of its own that goes with the view, by the
        // space's own proxy as its tabs go. No extension sees either.
        let config = signedIn ? Web.configuration(space: space, extensions: false)
            : Web.configuration(shy: true, space: space, extensions: false)
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.preferences.isElementFullscreenEnabled = false
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: min(max(width, 320), 2560), height: 900), configuration: config)
        super.init()
        Shield.shared.protect(config.userContentController)
        Shield.shared.tune(config.userContentController, for: url.host().map(Address.withoutWWW))
        web.navigationDelegate = self
        web.uiDelegate = self
    }

    func run() async -> PageWatch.Found {
        if let plain = await Self.plain() { web.configuration.userContentController.add(plain) }
        // In the agents' room, off every screen: with no window a page
        // counts as hidden, and one that draws itself frame by frame never
        // gets to the part.
        PageRoom.headless.made().contentView?.addSubview(web)
        PageRoom.seen(web)
        defer {
            web.stopLoading()
            web.navigationDelegate = nil
            web.uiDelegate = nil
            web.removeFromSuperview()
        }
        // The page as it is now, not as it was kept from the last look.
        web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        let ends = Date().addingTimeInterval(Self.most)
        var last: String?, door = false
        while Date() < ends {
            try? await Task.sleep(for: .milliseconds(500))
            if broken { return .failed }
            guard came else { continue }
            let read = await Self.read(path, in: web)
            door = read?.door ?? door
            if let words = read?.words, !words.isEmpty {
                // The same twice, half a second apart, on a page that has
                // loaded: no "Loading…", and no price still on its way.
                if words == last, loaded != nil { return .said(words) }
                last = words
            }
            if let loaded, Date().timeIntervalSince(loaded) > Self.settles { break }
        }
        guard came else { return .failed }
        // A part that never holds still is read as it is.
        return last.map { .said($0) } ?? .missing(door: door)
    }

    // MARK: - reading

    struct Read { let words: String?; let door: Bool }

    /// The part's words, or nil when it isn't there, and whether the page
    /// is one to sign in on.
    static func read(_ path: [String], in web: WKWebView) async -> Read? {
        await withCheckedContinuation { done in
            web.callInSearch(script + "return look(path);", arguments: ["path": path]) { value in
                let said = value as? [String: Any]
                done.resume(returning: said.map { Read(words: $0["words"] as? String, door: $0["door"] as? Bool == true) })
            }
        }
    }

    static let script = #"""
    // What an element says, the open components inside it with it.
    function words(el) {
      var text = el.innerText === undefined ? el.textContent : el.innerText;
      [el].concat(Array.prototype.slice.call(el.querySelectorAll('*'), 0, 3000)).forEach(function (one) {
        if (!one.shadowRoot) return;
        Array.prototype.forEach.call(one.shadowRoot.children, function (inside) {
          if (!/^(STYLE|SCRIPT|LINK|TEMPLATE)$/.test(inside.tagName)) text += ' ' + words(inside);
        });
      });
      return String(text || '').replace(/\s+/g, ' ').trim();
    }
    function find(path) {
      var root = document, el = null;
      for (var i = 0; i < path.length; i++) {
        try { el = root && root.querySelector(path[i]); } catch (e) { return null; }
        if (!el) return null;
        root = el.shadowRoot;
      }
      return el;
    }
    function look(path) {
      var el = find(path);
      var door = Array.prototype.some.call(document.querySelectorAll('input[type=password]'), function (field) {
        var r = field.getBoundingClientRect();
        return r.width > 0 && r.height > 0;
      });
      return { words: el ? words(el) : null, door: door };
    }
    """#

    /// No pictures, films or typefaces: only the words are read, and a look
    /// every quarter of an hour should cost the site and the Mac little.
    private static func plain() async -> WKContentRuleList? {
        if let made { return made }
        let rules = #"[{"trigger":{"url-filter":".*","resource-type":["image","media","font"]},"action":{"type":"block"}}]"#
        made = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "lun-watch", encodedContentRuleList: rules)
        return made
    }
    private static var made: WKContentRuleList?
}

extension WatchLook: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // The web and nothing else: no other app is opened from out of sight.
        let scheme = action.request.url?.scheme?.lowercased() ?? ""
        decisionHandler(["http", "https", "about", "blob", "data"].contains(scheme) ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard response.isForMainFrame else { return decisionHandler(response.canShowMIMEType ? .allow : .cancel) }
        // "Not found", "too many requests" and "try later" are no page to
        // read the part from, and never a download.
        let status = (response.response as? HTTPURLResponse)?.statusCode ?? 200
        broken = status >= 400 || !response.canShowMIMEType
        decisionHandler(broken ? .cancel : .allow)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        came = true
        loaded = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded = Date() }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { failed(error) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { failed(error) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { broken = true }

    private func failed(_ error: any Error) {
        // A page that goes on to another cancels its own first load.
        if (error as NSError).code != NSURLErrorCancelled { broken = true }
    }

    // Asked for nothing: nobody is there to answer.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) { decisionHandler(.deny) }

    @objc(_webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:)
    func askedForLocation(_ webView: WKWebView, origin: WKSecurityOrigin, frame: WKFrameInfo,
                          decisionHandler: @escaping (WKPermissionDecision) -> Void) { decisionHandler(.deny) }
}

// MARK: - picking

@MainActor
enum WatchPicker {
    /// A web page of yours: never a private one, which leaves nothing
    /// behind, and never one of Lun's own.
    static func can(_ tab: Tab?) -> Bool {
        guard let tab, tab.isWeb, !tab.shy, tab.page == nil, tab.store.isPersistent, let url = tab.address else { return false }
        return ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host()?.isEmpty == false && url.user == nil
    }

    /// Said on the page while you point: what it will do, before it does it.
    static let words = "Click what to watch. Lun looks every 15 minutes while it’s open."

    /// Points at the page in front, or at `clicked`'s, starting on what was
    /// right-clicked there (AgentPicks.watch, which has it from the page: the
    /// point in the event a menu comes with isn't always the click's).
    static func start(in browser: Browser, clicked: Tab? = nil) {
        guard let tab = clicked ?? browser.active, can(tab), let web = tab.built else { return }
        guard PageWatches.shared.all.count < PageWatches.most else {
            return tell("Lun watches \(PageWatches.most) pages at most", "Stop one under View › Watched Pages first.", over: web)
        }
        browser.pointsAtNotes()
        // The keyboard to the page, for ↑, ↓, Return and Escape.
        if let window = web.window, window.firstResponder !== web { window.makeFirstResponder(web) }
        turn += 1
        pointing = web
        let mine = turn
        Task { await pick(mine, in: browser, tab: tab, web: web, fresh: clicked == nil ? 0 : AgentPicks.fresh) }
    }

    /// Counts the pickers started, and the page the last one is on: one
    /// started while another is up takes its place, and only it acts on the
    /// click.
    private static var turn = 0
    private static weak var pointing: WKWebView?

    private static func pick(_ mine: Int, in browser: Browser, tab: Tab, web: WKWebView, fresh: TimeInterval) async {
        let accent = "rgb(\(SnapGeometry.accent))"
        guard await run(web, PageScripts.call(AgentPicks.picker, [words, fresh * 1000, accent])) as? String == "picking" else { return }
        let ends = Date().addingTimeInterval(180)
        while Date() < ends {
            try? await Task.sleep(for: .milliseconds(150))
            // Another tab in front, or another page: the pointing is over.
            guard mine == turn, browser.visibleTabIDs.contains(tab.id) else { break }
            switch await run(web, "window.__lunPickerState || ''") as? String ?? "" {
            case "picking": continue
            case "picked": return await picked(in: browser, tab: tab, web: web)
            default: return
            }
        }
        if mine != turn, pointing === web { return }
        await run(web, "window.__lunPicker && window.__lunPicker.stop('timeout'); true")
    }

    /// Where what was clicked is, and what it says.
    private static let place = WatchLook.script + #"""
    var el = window.__lunPicked, path = [], root;
    if (!el || !el.isConnected || !window.__officeVeil) return null;
    var text = words(el);
    // Inside an open component: its place there, then the component's own.
    while ((root = el.getRootNode()) !== document) {
      if (!root.host) return null;
      var steps = [];
      for (var n = el; n; n = n.parentElement) {
        var kin = Array.prototype.filter.call((n.parentNode || root).children, function (c) { return c.tagName === n.tagName; });
        steps.unshift(CSS.escape(n.tagName.toLowerCase()) + ':nth-of-type(' + (kin.indexOf(n) + 1) + ')');
      }
      path.unshift(steps.join(' > '));
      el = root.host;
    }
    var found = window.__officeVeil.named(el);
    if (!found) return null;
    path.unshift(found.s);
    return { path: path, words: text, width: innerWidth, title: document.title };
    """#

    private static func picked(in browser: Browser, tab: Tab, web: WKWebView) async {
        guard let url = tab.address, can(tab) else { return }
        let said: [String: Any]? = await withCheckedContinuation { done in
            web.callInSearch(place, arguments: [:]) { done.resume(returning: $0 as? [String: Any]) }
        }
        guard let said, let path = said["path"] as? [String], let here = said["words"] as? String else {
            return tell("Lun can’t watch that part", "It has no place of its own on this page. Try what is around it, with ↑.", over: web)
        }
        guard !here.isEmpty else {
            return tell("There are no words there", "Lun tells you when the words of a part change. Pick one that says something.", over: web)
        }
        guard !PageWatches.shared.on(url).contains(where: { $0.path == path }) else { return browser.announce("Already watching that") }
        browser.announce("Opening the page out of sight to try it…")
        let width = said["width"] as? Double ?? 1280, space = browser.spaceID
        func look(signedIn: Bool) async -> PageWatch.Found {
            await WatchLook(url, path: path, width: width, space: space, signedIn: signedIn).run()
        }
        let made: (Bool, String) -> Void = { signedIn, words in
            let now = Date()
            PageWatches.shared.add(PageWatch(address: url, title: said["title"] as? String ?? "", path: path, width: width, space: space,
                                             signedIn: signedIn, since: now, said: String(words.prefix(PageWatch.keeps)),
                                             digest: PageWatch.digest(words), looked: now))
            browser.announce("Watching “\(PageWatch.short(words, 40))”")
            allow(over: web)
        }
        let out = await look(signedIn: false)
        if case .said(let words) = out, words == here { return made(false, words) }
        // Something else, signed out. Twice something else is a part that
        // never holds still, and would be news at every look.
        if case .said(let words) = out {
            let again = await look(signedIn: false)
            if case .said(let next) = again, next != words { return restless(over: web) }
        }
        let host = Address.withoutWWW(url.host() ?? "This site")
        guard await ask("Look at this page as you?", """
            Without your sign-in \(host) shows something else here. Lun can open the page with it instead, every 15 minutes while \
            it’s open. To the site that is you visiting: it may keep you signed in for longer, and count what you have seen.
            """, confirm: "Watch as Me", over: web) else { return }
        browser.announce("Opening the page out of sight to try it…")
        guard case .said(let words) = await look(signedIn: true) else {
            return tell("Lun can’t see that part on its own", "It isn’t there when the page is opened afresh, so there is nothing to compare.", over: web)
        }
        if words != here {
            guard case .said(let next) = await look(signedIn: true), next == words else { return restless(over: web) }
        }
        made(true, words)
    }

    private static func restless(over web: WKWebView) {
        tell("That part never holds still", "It says something new each time the page is opened. Try a smaller part, only the price or the one line.", over: web)
    }

    /// Whether Lun may notify at all, asked of macOS the first time.
    private static func allow(over web: WKWebView) {
        SiteNotifications.shared.authorize { granted in
            guard !granted else { return }
            tell("macOS doesn’t let Lun notify you", """
                Turn it on in System Settings › Notifications › Lun. Until then, View › Watched Pages shows what has changed.
                """, over: web)
        }
    }

    /// The part on its own page, outlined for a moment, once it is there.
    static func show(_ watch: PageWatch, in tab: Tab) async {
        // The page it had is still there for a moment after a reload.
        try? await Task.sleep(for: .milliseconds(600))
        for _ in 0..<24 {
            if let web = tab.built, !tab.loading {
                let done = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
                    web.callInSearch(WatchLook.script + flash, arguments: ["path": watch.path, "accent": SnapGeometry.accent]) {
                        done.resume(returning: $0 as? Bool == true)
                    }
                }
                if done { return }
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private static let flash = #"""
    var el = find(path);
    if (!el) return false;
    el.scrollIntoView({ block: 'center' });
    var r = el.getBoundingClientRect(), mark = document.createElement('div');
    mark.style.cssText = 'all:initial;position:fixed;pointer-events:none;z-index:2147483647;box-sizing:border-box;border-radius:6px;' +
      'border:2px solid rgb(' + accent + ');background:rgba(' + accent + ',.12);transition:opacity .4s;' +
      'left:' + (r.left - 6) + 'px;top:' + (r.top - 6) + 'px;width:' + (r.width + 12) + 'px;height:' + (r.height + 12) + 'px';
    document.documentElement.appendChild(mark);
    setTimeout(function () { mark.style.opacity = '0'; }, 1600);
    setTimeout(function () { mark.remove(); }, 2100);
    return true;
    """#

    // MARK: - said and asked

    private static func tell(_ title: String, _ detail: String, over web: WKWebView) {
        Dialogs.show(Question(title, detail: detail, confirm: "OK", cancel: nil), over: web) { _ in }
    }

    private static func ask(_ title: String, _ detail: String, confirm: String, over web: WKWebView) async -> Bool {
        await withCheckedContinuation { done in
            Dialogs.show(Question(title, detail: detail, confirm: confirm), over: web) { done.resume(returning: $0) }
        }
    }

    @discardableResult
    private static func run(_ web: WKWebView, _ script: String) async -> Any? {
        await withCheckedContinuation { done in
            web.evaluateInSearch(script) { done.resume(returning: $0) }
        }
    }
}
