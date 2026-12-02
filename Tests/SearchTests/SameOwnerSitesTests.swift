import WebKit
import XCTest
@testable import Search

/// One company's two sites keep their cookies inside each other with
/// tracking prevention on (SameOwnerSites, #482): what WebKit itself lets a
/// framed page read says so. Two loopback names stand in for Teams and
/// SharePoint: localhost and 127.0.0.1 are two sites to WebKit.
@MainActor
final class SameOwnerSitesTests: XCTestCase {
    func testOnlyAPairOfOneGroupIsAllowedWithoutAsking() {
        XCTAssertTrue(SameOwnerSites.covers(["cloud.microsoft": ["sharepoint.com"]]))
        XCTAssertTrue(SameOwnerSites.covers(["sharepoint.com": ["cloud.microsoft"]]))
        XCTAssertTrue(SameOwnerSites.covers(["youtube.com": ["google.com"]]))
        // Apple's own Microsoft entry is still asked about.
        XCTAssertFalse(SameOwnerSites.covers(["microsoft.com": ["live.com", "microsoftonline.com"],
                                              "live.com": ["microsoftonline.com"]]))
        // Two companies' sites, nothing, or a stranger.
        XCTAssertFalse(SameOwnerSites.covers(["cloud.microsoft": ["google.com"]]))
        XCTAssertFalse(SameOwnerSites.covers(["cloud.microsoft": ["sharepoint.com"], "youtube.com": ["google.com"]]))
        XCTAssertFalse(SameOwnerSites.covers([:]))
        XCTAssertFalse(SameOwnerSites.covers(["tracker.example": ["youtube.com"]]))
    }

    func testApplesEntriesStayAndLunsComeAfter() {
        final class Theirs: NSObject { @objc let quirks: [AnyObject] = [NSString(string: "Microsoft")] }
        let both = SameOwnerSites.withGroups(Theirs()).quirks
        XCTAssertEqual(both.first as? String, "Microsoft")
        XCTAssertEqual(both.count, 1 + SameOwnerSites.groups.count)
        let teams = both.compactMap { $0 as? SameOwnerSites.Entry }.first { $0.name == "Microsoft Teams" }
        XCTAssertEqual(teams?.quirkDomains["cloud.microsoft"], ["sharepoint.com"])
        XCTAssertEqual(teams?.triggerPages, [])
        // An error from WebPrivacy: Lun's still go to WebKit.
        XCTAssertEqual(SameOwnerSites.withGroups(nil).quirks.count, SameOwnerSites.groups.count)
    }

    /// Answers WebKit's question as Browser does, and counts it.
    private final class Asker: NSObject, WKUIDelegate {
        var asked: [[String: [String]]] = []
        @objc(_webView:requestStorageAccessPanelForDomain:underCurrentDomain:forQuirkDomains:completionHandler:)
        func asked(_ webView: WKWebView, domain: String, under current: String,
                   quirkDomains: [String: [String]], completionHandler: @escaping (Bool) -> Void) {
            asked.append(quirkDomains)
            completionHandler(SameOwnerSites.covers(quirkDomains))
        }
        @objc(_webView:requestStorageAccessPanelForDomain:underCurrentDomain:completionHandler:)
        func asked(_ webView: WKWebView, domain: String, under current: String, completionHandler: @escaping (Bool) -> Void) {
            completionHandler(false)
        }
    }

    private final class Loaded: NSObject, WKNavigationDelegate {
        var done = false
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done = true }
    }

    private func load(_ url: URL, in store: WKWebsiteDataStore, asker: Asker) async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 300), configuration: config)
        let loaded = Loaded()
        web.navigationDelegate = loaded
        web.uiDelegate = asker
        web.load(URLRequest(url: url))
        for _ in 0..<400 where !loaded.done { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(loaded.done, "\(url) loaded")
        return web
    }

    /// What the frame of 127.0.0.1 could read of its cookies, framed in localhost.
    private func framedCookie(_ top: URL, in store: WKWebsiteDataStore, asker: Asker) async throws -> String {
        let web = try await load(top, in: store, asker: asker)
        for _ in 0..<200 {
            if let got = try await web.evaluateJavaScript("window.got") as? String { return got }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("the frame never said")
        return ""
    }

    func testAFrameOfTheSameOwnerHasItsCookiesInTheOtherSite() async throws {
        let server = try LocalPageServer([
            "/set": .init(type: "text/html", body: "<script>document.cookie = 'same=owner; max-age=3600; path=/'</script>"),
            "/frame": .init(type: "text/html", body: "<script>parent.postMessage(document.cookie, '*')</script>"),
            // The frame made a moment after the page, as Teams makes
            // SharePoint's: WebKit looks up a page's sister sites once it
            // has started, and a frame made before the answer is too soon.
            "/top": .init(type: "text/html", body: """
                <body><script>
                addEventListener('message', e => { window.got = String(e.data) })
                setTimeout(() => {
                    const frame = document.createElement('iframe')
                    frame.src = 'http://127.0.0.1:' + location.port + '/frame'
                    document.body.appendChild(frame)
                }, 300)
                </script></body>
                """),
        ])
        defer { server.stop() }
        let id = UUID()
        let store = WKWebsiteDataStore(forIdentifier: id)
        let on = NSSelectorFromString("_setResourceLoadStatisticsEnabled:")
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(store.method(for: on), to: Setter.self)(store, on, true)
        let kept = SameOwnerSites.groups
        SameOwnerSites.install()
        let asker = Asker()
        let top = URL(string: "http://localhost:\(server.port)/top")!

        // 127.0.0.1's own cookie, set on its own page.
        _ = try await load(URL(string: "http://127.0.0.1:\(server.port)/set")!, in: store, asker: asker)
        // Framed in another site, tracking prevention keeps it from the frame.
        let blocked = try await framedCookie(top, in: store, asker: asker)
        XCTAssertEqual(blocked, "", "tracking prevention keeps a framed site's cookies from it")

        // The two as one company's: WebKit reads the list again when told it
        // changed (as WebPrivacy tells it), and asks as the frame is made.
        SameOwnerSites.groups.append(.init(name: "Loopback", sites: ["localhost": ["127.0.0.1"], "127.0.0.1": ["localhost"]]))
        defer { SameOwnerSites.groups = kept }
        SameOwnerSites.refresh()
        var got = ""
        for _ in 0..<40 where got.isEmpty {
            got = try await framedCookie(top, in: store, asker: asker)
            if got.isEmpty { try await Task.sleep(for: .milliseconds(250)) }
        }
        XCTAssertEqual(got, "same=owner", "the frame has its cookies")
        XCTAssertTrue(asker.asked.contains { $0["localhost"] == ["127.0.0.1"] }, "WebKit asked, with the pair: \(asker.asked)")

        // Another page of the same site later: still there.
        let again = try await framedCookie(top, in: store, asker: asker)
        XCTAssertEqual(again, "same=owner", "and on the next page")

        await withCheckedContinuation { done in WKWebsiteDataStore.remove(forIdentifier: id) { _ in done.resume() } }
    }
}
