import WebKit

// An address opened with nothing of Lun's in it: no blocker, no extension,
// no script, no cookie and no cache, only WebKit, as near as Lun can come to
// Safari on a Mac that has never seen the site. A slow page is compared with
// it (SlowPage.swift): as slow there, it is the page; quicker, it is
// something Lun or an extension does to it.
//
// It is loaded once, out of sight, and gone as soon as it has been timed.
// Nothing in it can be heard, ask for anything or leave anything behind: it
// has no window to open, no file to save and no question to put to anyone.

@MainActor
final class PlainPage: NSObject, WKNavigationDelegate, WKUIDelegate {
    /// How long it has, from when it is asked for.
    nonisolated static let limit: TimeInterval = 15
    /// How long it is watched once it has loaded: a page that keeps a
    /// processor busy by itself does so here too.
    static let after: TimeInterval = 2

    private var web: WKWebView?
    private var ended: CheckedContinuation<Bool?, Never>?

    /// Loads `url` the way the tab's own pages go (its proxy, if it has
    /// one), at the tab's own size, and times it.
    static func time(_ url: URL, as tab: Tab, size: NSSize) async -> SlowReport.Plain {
        let store = WKWebsiteDataStore.nonPersistent()
        let proxy = BrowserProxy.shared
        proxy.attach(store, private: tab.shy, route: proxy.route(of: tab.store))
        return await PlainPage().time(url, store: store, size: size)
    }

    func time(_ url: URL, store: WKWebsiteDataStore, size: NSSize) async -> SlowReport.Plain {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        // Told apart from a browser, a site can serve another page (Web.configuration).
        configuration.applicationNameForUserAgent = Web.userAgentName
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let web = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: configuration)
        web.navigationDelegate = self
        web.uiDelegate = self
        Muter.set(true, on: web)
        self.web = web
        defer { close() }
        // Seen, as the tab's page is, or it would be loaded at half speed;
        // in the room no screen shows (PageRoom).
        PageRoom.headless.made().contentView?.addSubview(web)
        PageRoom.seen(web)

        let deadline = Date().addingTimeInterval(Self.limit)
        let loaded = await withCheckedContinuation { (done: CheckedContinuation<Bool?, Never>) in
            ended = done
            web.load(URLRequest(url: url, timeoutInterval: Self.limit))
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.limit) { [weak self] in self?.end(nil) }
        }
        guard let loaded else { return .late }
        guard loaded, let load = await SlowPage.load(of: web) else { return .failed }
        let elsewhere = web.url.map { $0.host() != url.host() || $0.path() != url.path() } ?? false

        var cpu: Double?, memory: UInt64?
        if let pid = Stuck.process(of: web), let before = Stuck.cpu(pid) {
            let rest = min(Self.after, max(0.5, deadline.timeIntervalSinceNow))
            let began = Date()
            try? await Task.sleep(for: .seconds(rest))
            cpu = Stuck.cpu(pid).map { Double($0 &- min(before, $0)) / 1e9 / Date().timeIntervalSince(began) }
            memory = Heavy.footprint(pid)
        }
        return .loaded(load, elsewhere: elsewhere, cpu: cpu, memory: memory)
    }

    /// Loaded, or failed; nil when its time was up.
    private func end(_ loaded: Bool?) {
        ended?.resume(returning: loaded)
        ended = nil
    }

    /// Gone, with its process: one that won't stop by itself is ended, as a
    /// closed tab's is (Stuck).
    private func close() {
        end(false)
        guard let web else { return }
        self.web = nil
        web.navigationDelegate = nil
        web.uiDelegate = nil
        web.stopLoading()
        web.removeFromSuperview()
        Stuck.watch(web)
        Web.close(web)
    }

    // MARK: - what it may do

    /// Pages from the web and nothing else, asked for and never sent
    /// anything: no app's own links, no download, no form that sends itself.
    nonisolated static func may(_ request: URLRequest, main: Bool, download: Bool) -> Bool {
        guard !download, let scheme = request.url?.scheme?.lowercased() else { return false }
        if ["http", "https"].contains(scheme) { return !main || (request.httpMethod ?? "GET").uppercased() == "GET" }
        return ["about", "blob", "data"].contains(scheme)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let main = action.targetFrame?.isMainFrame ?? true
        decisionHandler(Browser.staying(Self.may(action.request, main: main, download: action.shouldPerformDownload) ? .allow : .cancel,
                                        to: action.request.url))
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(response.canShowMIMEType ? .allow : .cancel)
    }

    /// The site's own certificate is judged as ever; a password or a
    /// certificate of the person's is never asked for.
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let trust = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
        completionHandler(trust ? .performDefaultHandling : .rejectProtectionSpace, nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { end(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { end(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { end(false) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { end(false) }

    // A window, an alert, a file to pick and where the Mac is: WebKit takes
    // no answer here for no. The camera it would ask about itself.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
}
