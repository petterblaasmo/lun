import WebKit
import XCTest
@testable import Search

/// EasyList's rules as WebKit's (FilterRules.swift). What a rule does is asked
/// of WebKit itself: a page on a made-up scheme asks for what the test names,
/// and the scheme's handler sees which requests got past the rules. Then the
/// two lists Lun ships are read whole: how many rules come out, how many can't
/// be used and why, and that WebKit takes every shape among them.
@MainActor
final class FilterRulesTests: XCTestCase {
    // MARK: - WebKit, asked

    private final class Pages: NSObject, WKURLSchemeHandler {
        var html = ""
        var seen: Set<String> = []
        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            let url = task.request.url!
            seen.insert(url.absoluteString)
            let type = url.path.hasSuffix(".js") ? "text/javascript" : url.path.hasSuffix(".css") ? "text/css"
                : url.path.hasSuffix(".png") ? "image/png" : "text/html"
            let body = Data((type == "text/html" ? (url == webView.url || task.request.mainDocumentURL == url ? html : "<p class=ad>ad</p>") : "").utf8)
            task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [
                "Content-Type": type, "Content-Length": "\(body.count)", "Access-Control-Allow-Origin": "*",
            ])!)
            task.didReceive(body)
            task.didFinish()
        }
        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    }

    private final class Windows: NSObject, WKUIDelegate, WKNavigationDelegate {
        var opened: [String] = []
        var failure: Error?
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            opened.append(action.request.url?.absoluteString ?? "")
            return nil
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failure = error }
    }

    private static let store: WKContentRuleListStore = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("filter-rules-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return WKContentRuleListStore(url: folder)
    }()

    private struct Opened {
        let web: WKWebView
        let pages: Pages
        let windows: Windows
        @MainActor func got(_ url: String) -> Bool { pages.seen.contains(url) }
        func display(_ selector: String) async -> String? {
            try? await web.evaluateJavaScript("(e => e && getComputedStyle(e).display)(document.querySelector('\(selector)'))") as? String
        }
    }

    /// `page` opened with `filters` at work.
    private func open(_ page: String, _ html: String = "", filters: String, own: FilterRules.Own = .init(), blocksPerPart: Int? = nil) async throws -> Opened {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        for part in FilterRules.convert([filters], own: own, blocksPerPart: blocksPerPart).parts {
            let list = try await Self.store.compileContentRuleList(forIdentifier: UUID().uuidString, encodedContentRuleList: part.json)
            config.userContentController.add(try XCTUnwrap(list))
        }
        let pages = Pages(), windows = Windows()
        pages.html = html
        config.setURLSchemeHandler(pages, forURLScheme: "probe")
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: config)
        web.uiDelegate = windows
        web.navigationDelegate = windows
        web.load(URLRequest(url: URL(string: page)!))
        for _ in 0..<300 where web.isLoading || (web.estimatedProgress < 1 && windows.failure == nil) {
            try await Task.sleep(for: .milliseconds(10))
        }
        objc_setAssociatedObject(web, "keep", [pages, windows], .OBJC_ASSOCIATION_RETAIN)
        return Opened(web: web, pages: pages, windows: windows)
    }

    /// Which of these a page on `page` gets, each asked for as its kind, with
    /// `filters` at work: the ones it didn't are named.
    private func blocked(_ filters: String, on page: String = "probe://site.invalid/", _ asks: [(kind: String, url: String)],
                         blocksPerPart: Int? = nil) async throws -> Set<String> {
        let html = asks.map { ask in
            switch ask.kind {
            case "script": return "<script src='\(ask.url)'></script>"
            case "style": return "<link rel=stylesheet href='\(ask.url)'>"
            case "frame": return "<iframe src='\(ask.url)'></iframe>"
            case "fetch": return "<script>fetch('\(ask.url)').catch(() => 0)</script>"
            case "events": return "<script>new EventSource('\(ask.url)')</script>"
            default: return "<img src='\(ask.url)'>"
            }
        }.joined()
        let opened = try await open(page, html, filters: filters, blocksPerPart: blocksPerPart)
        // A fetch isn't waited for by the page's load.
        for _ in 0..<20 where asks.contains(where: { ["fetch", "events"].contains($0.kind) && !opened.got($0.url) }) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(opened.got(page), "the page itself loads")
        return Set(asks.map(\.url).filter { !opened.got($0) })
    }

    private func images(_ urls: String...) -> [(kind: String, url: String)] { urls.map { ("image", $0) } }

    func testAHostIsBlockedWithItsSubdomainsAndNothingElse() async throws {
        let blocked = try await blocked("||ads.invalid^", images(
            "probe://ads.invalid/1.png", "probe://a.b.ads.invalid/2.png", "probe://ads.invalid:8443/3.png", "probe://ADS.invalid/4.png",
            "probe://myads.invalid/5.png", "probe://ads.invalid.example.invalid/6.png", "probe://example.invalid/ads.invalid/7.png"))
        XCTAssertEqual(blocked, ["probe://ads.invalid/1.png", "probe://a.b.ads.invalid/2.png", "probe://ads.invalid:8443/3.png", "probe://ADS.invalid/4.png"])
    }

    func testAnAddressIsReadAsEasyListWritesIt() async throws {
        // Part of an address, a separator, a star, a start and an end.
        let blocked = try await blocked("""
            /banner/ads/*
            ||cdn.invalid/track*.png
            ||cdn.invalid/end^
            |probe://start.invalid/a
            .gif?x|
            -Case-$match-case
            """, images(
            "probe://x.invalid/banner/ads/1.png", "probe://x.invalid/banner/adsense.png",
            "probe://cdn.invalid/tracker/2.png", "probe://cdn.invalid/other.png",
            "probe://cdn.invalid/end", "probe://cdn.invalid/end?3", "probe://cdn.invalid/ending",
            "probe://start.invalid/abc", "probe://x.invalid/probe://start.invalid/a",
            "probe://x.invalid/4.gif?x", "probe://x.invalid/5.gif?xy",
            "probe://x.invalid/a-Case-b", "probe://x.invalid/a-case-b"))
        XCTAssertEqual(blocked, [
            "probe://x.invalid/banner/ads/1.png", "probe://cdn.invalid/tracker/2.png", "probe://cdn.invalid/end", "probe://cdn.invalid/end?3",
            "probe://start.invalid/abc", "probe://x.invalid/4.gif?x", "probe://x.invalid/a-Case-b",
        ])
    }

    func testARuleForSomeKindsOnly() async throws {
        let asks = [("script", "probe://ads.invalid/a.js"), ("image", "probe://ads.invalid/a.png"), ("style", "probe://ads.invalid/a.css"),
                    ("frame", "probe://ads.invalid/a.html"), ("fetch", "probe://ads.invalid/a.json")]
        let script = try await blocked("||ads.invalid^$script", asks)
        XCTAssertEqual(script, ["probe://ads.invalid/a.js"])
        let two = try await blocked("||ads.invalid^$subdocument,xmlhttprequest", asks)
        XCTAssertEqual(two, ["probe://ads.invalid/a.html", "probe://ads.invalid/a.json"])
        let others = try await blocked("||ads.invalid^$~script,~image", asks)
        XCTAssertEqual(others, ["probe://ads.invalid/a.css", "probe://ads.invalid/a.html", "probe://ads.invalid/a.json"])
    }

    /// EasyPrivacy's `*$ping,third-party`, every beacon to somebody else. To
    /// WebKit those are of the same kind as a page's live updates.
    func testARuleForEveryBeaconLeavesLiveUpdatesAlone() async throws {
        let asks = [("events", "probe://live.invalid/news")]
        let every = try await blocked("*$ping,third-party\n$beacon,domain=site.invalid", asks)
        XCTAssertEqual(every, [])
        let named = try await blocked("||live.invalid^$ping", asks)
        XCTAssertEqual(named, ["probe://live.invalid/news"], "a host that is named is stopped, whichever of them it is")
        let excepted = try await blocked("||live.invalid^$ping\n@@*$ping,domain=site.invalid", asks)
        XCTAssertEqual(excepted, [], "and an exception lets both through")
    }

    /// Lun's own script for YouTube reads the page's requests as blobs, and so
    /// do plenty of sites their own files. Every rule here would stop one.
    func testAPageReadsWhatItMadeItself() async throws {
        let filters = "*$ping,third-party\n*$other,third-party\n$xmlhttprequest,image,other,domain=site.invalid\nblob:\ndata:"
        let opened = try await open("probe://site.invalid/", "<p>a page</p>", filters: filters)
        let read = try await opened.web.callAsyncJavaScript("""
            const blob = new Blob(["mine"]), said = {};
            const tries = {
                stream: () => new Response(blob.stream()).text(),
                text: () => blob.text(),
                fetched: async () => (await fetch(URL.createObjectURL(blob))).text(),
                file: () => new Promise((yes, no) => { const f = new FileReader(); f.onload = () => yes(f.result); f.onerror = () => no(f.error); f.readAsText(blob); }),
                data: async () => (await fetch("data:text/plain,mine")).text(),
                picture: async () => { const i = new Image(); i.src = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"; await i.decode(); return "mine"; },
            };
            for (const [name, read] of Object.entries(tries)) { try { said[name] = await read(); } catch (e) { said[name] = String(e); } }
            return said;
            """, contentWorld: .page) as? [String: String]
        XCTAssertEqual(read, ["stream": "mine", "text": "mine", "fetched": "mine", "file": "mine", "data": "mine", "picture": "mine"])
    }

    func testARuleForOtherSitesOrForTheSitesOwn() async throws {
        let asks = images("probe://t.invalid/1.png", "probe://t.site.invalid/2.png")
        let third = try await blocked("/1.png$third-party\n/2.png$third-party", asks)
        XCTAssertEqual(third, ["probe://t.invalid/1.png"])
        let first = try await blocked("/1.png$~third-party\n/2.png$~third-party", asks)
        XCTAssertEqual(first, ["probe://t.site.invalid/2.png"])
    }

    func testARuleForSomeSites() async throws {
        let ask = images("probe://ads.invalid/1.png")
        func stops(_ filter: String, _ page: String) async throws -> Bool { try await !blocked(filter, on: page, ask).isEmpty }
        for (page, on, off) in [("probe://site.invalid/", true, false), ("probe://www.site.invalid/", true, false), ("probe://mysite.invalid/", false, true)] {
            let named = try await stops("||ads.invalid^$domain=other.invalid|site.invalid", page)
            XCTAssertEqual(named, on, page)
            let others = try await stops("||ads.invalid^$domain=~site.invalid", page)
            XCTAssertEqual(others, off, page)
        }
        // Whatever its name ends in.
        let ending = try await stops("||ads.invalid^$domain=site.*", "probe://www.site.co.invalid/")
        XCTAssertTrue(ending)
    }

    func testAnExceptionLetsThroughAndOnlyThat() async throws {
        let asks = images("probe://ads.invalid/1.png", "probe://ok.ads.invalid/2.png", "probe://ok.ads.invalid:x@tracker.invalid/3.png")
        // Cut in parts of a thousand, an exception still reaches the block
        // it is about: each part has them all.
        let filler = (0..<2500).map { "||filler\($0).invalid^" }.joined(separator: "\n")
        for parts in [nil, 1000] as [Int?] {
            let filters = "||ads.invalid^\n||tracker.invalid^\n\(filler)\n@@||ok.ads.invalid^"
            XCTAssertEqual(FilterRules.convert([filters], blocksPerPart: parts).parts.count, parts == nil ? 1 : 3)
            let stopped = try await blocked(filters, asks, blocksPerPart: parts)
            XCTAssertEqual(stopped, ["probe://ads.invalid/1.png", "probe://ok.ads.invalid:x@tracker.invalid/3.png"])
        }
        // `important` has the last word, and a whole page let through has it over that.
        let important = try await blocked("||ok.ads.invalid^$important\n@@||ok.ads.invalid^", asks)
        XCTAssertTrue(important.contains("probe://ok.ads.invalid/2.png"))
        let page = try await blocked("||ads.invalid^\n@@||site.invalid^$document", asks)
        XCTAssertEqual(page, [])
    }

    func testAFrameOfASiteCountsAsThatSite() async throws {
        // A player in somebody else's page: its rules, and what lets it work.
        let frame = "<script>const i = new Image(); i.src = 'probe://ads.invalid/' + location.host + '.png'</script>"
        final class Framed: NSObject, WKURLSchemeHandler {
            var seen: Set<String> = []
            let frame: String
            init(_ frame: String) { self.frame = frame }
            func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
                let url = task.request.url!
                seen.insert(url.absoluteString)
                let body = url.host == "site.invalid" ? "<iframe src='probe://player.invalid/'></iframe>" : url.host == "player.invalid" ? frame : ""
                task.didReceive(URLResponse(url: url, mimeType: "text/html", expectedContentLength: body.utf8.count, textEncodingName: "utf-8"))
                task.didReceive(Data(body.utf8))
                task.didFinish()
            }
            func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
        }
        for (filters, through) in [("||ads.invalid^$domain=player.invalid", false), ("||ads.invalid^$domain=elsewhere.invalid", true),
                                   ("||ads.invalid^\n@@||ads.invalid^$domain=player.invalid", true)] {
            let config = WKWebViewConfiguration()
            for part in FilterRules.convert([filters]).parts {
                let list = try await Self.store.compileContentRuleList(forIdentifier: UUID().uuidString, encodedContentRuleList: part.json)
                config.userContentController.add(try XCTUnwrap(list))
            }
            let pages = Framed(frame)
            config.setURLSchemeHandler(pages, forURLScheme: "probe")
            let web = WKWebView(frame: .zero, configuration: config)
            web.load(URLRequest(url: URL(string: "probe://site.invalid/")!))
            for _ in 0..<200 where !pages.seen.contains("probe://player.invalid/") { try await Task.sleep(for: .milliseconds(10)) }
            for _ in 0..<(through ? 200 : 20) where !pages.seen.contains("probe://ads.invalid/player.invalid.png") { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertTrue(pages.seen.contains("probe://player.invalid/"))
            XCTAssertEqual(pages.seen.contains("probe://ads.invalid/player.invalid.png"), through, filters)
        }
    }

    // MARK: Pages and pop-ups

    func testAPageIsRefusedOnlyByARuleThatSaysSo() async throws {
        // A link to a tracker's own site still leads there.
        let plain = try await open("probe://ads.invalid/", "<p>us</p>", filters: "||ads.invalid^")
        XCTAssertNil(plain.windows.failure)
        XCTAssertTrue(plain.got("probe://ads.invalid/"))
        let refused = try await open("probe://ads.invalid/", "<p>us</p>", filters: "||ads.invalid^$document")
        XCTAssertFalse(refused.got("probe://ads.invalid/"))
        XCTAssertEqual((refused.windows.failure as NSError?)?.code, 104, "blocked by a content blocker")
    }

    func testPopUpsAreStoppedByTheirRules() async throws {
        func opens(_ url: String, _ filters: String, on page: String = "probe://site.invalid/") async throws -> Bool {
            let opened = try await open(page, "<p>a page</p>", filters: filters)
            _ = try? await opened.web.evaluateJavaScript("window.open('\(url)'); 1")
            try await Task.sleep(for: .milliseconds(50))
            return !opened.windows.opened.isEmpty
        }
        let named = try await opens("probe://ads.invalid/", "||ads.invalid^$popup")
        XCTAssertFalse(named)
        // A block that says nothing of windows isn't about them.
        let plain = try await opens("probe://ads.invalid/", "||ads.invalid^")
        XCTAssertTrue(plain)
        // A streaming site's: any window for another site, with no address at all.
        let streaming = "$popup,third-party,domain=site.invalid"
        let other = try await opens("probe://whatever.invalid/", streaming)
        XCTAssertFalse(other)
        let own = try await opens("probe://help.site.invalid/", streaming)
        XCTAssertTrue(own)
        let elsewhere = try await opens("probe://whatever.invalid/", streaming, on: "probe://blog.invalid/")
        XCTAssertTrue(elsewhere)
        let excepted = try await opens("probe://pay.invalid/", streaming + "\n@@||pay.invalid^$popup,domain=site.invalid")
        XCTAssertTrue(excepted)
    }

    // MARK: Hiding

    private let slots = "<p class=ad>1</p><p class=promo>2</p><p id=text>3</p>"

    func testHidingEverywhereAndOnOneSite() async throws {
        let filters = """
            ##.ad
            site.invalid,shop.*##.promo
            blog.invalid#@#.ad
            www.site.invalid#@#.promo
            """
        for (page, ad, promo) in [("site.invalid", "none", "none"), ("m.site.invalid", "none", "none"), ("other.invalid", "none", "block"),
                                  ("blog.invalid", "block", "block"), ("www.site.invalid", "none", "block"), ("shop.co.invalid", "none", "none"),
                                  ("notsite.invalid", "none", "block")] {
            let opened = try await open("probe://\(page)/", slots, filters: filters)
            let shown = await [opened.display(".ad"), opened.display(".promo"), opened.display("#text")]
            XCTAssertEqual(shown, [ad, promo, "block"], page)
        }
    }

    func testPagesWhereNothingGeneralIsHidden() async throws {
        let filters = "##.ad\nsite.invalid##.promo\nblog.invalid##.promo\n@@||site.invalid^$generichide\n@@$generichide,domain=blog.invalid\n@@||help.invalid^$elemhide"
        // An image after the document: WebKit adds the general style sheet to
        // a page with any of its requests, not only the first.
        let html = slots + "<img src='probe://site.invalid/a.png'>"
        for (page, ad, promo) in [("site.invalid", "block", "none"), ("blog.invalid", "block", "none"), ("help.invalid", "block", "block"), ("other.invalid", "none", "block")] {
            let opened = try await open("probe://\(page)/", html, filters: filters)
            let shown = await [opened.display(".ad"), opened.display(".promo")]
            XCTAssertEqual(shown, [ad, promo], page)
        }
    }

    // MARK: Lun's own

    func testLunsOwnRulesTakeTheirPlace() async throws {
        let own = FilterRules.Own(
            first: [["trigger": ["url-filter": "^probe://first\\.invalid/"], "action": ["type": "block"]],
                    ["trigger": ["url-filter": ".*"], "action": ["type": "css-display-none", "selector": ".promo"]]],
            last: [["trigger": ["url-filter": "^probe://ads\\.invalid/test\\.js"], "action": ["type": "ignore-previous-rules"]],
                   ["trigger": ["url-filter": ".*"], "action": ["type": "css-display-none", "selector": "#text"]]])
        let filters = "||ads.invalid^\n" + (0..<2500).map { "||filler\($0).invalid^" }.joined(separator: "\n") + "\n@@||first.invalid/ok.js"
        let html = slots + ["first.invalid/a.js", "first.invalid/ok.js", "ads.invalid/a.js", "ads.invalid/test.js"].map { "<script src='probe://\($0)'></script>" }.joined()
        let opened = try await open("probe://site.invalid/", html, filters: filters, own: own, blocksPerPart: 1000)
        XCTAssertFalse(opened.got("probe://first.invalid/a.js"))
        XCTAssertTrue(opened.got("probe://first.invalid/ok.js"), "a list's exception undoes Lun's first rules")
        XCTAssertFalse(opened.got("probe://ads.invalid/a.js"))
        XCTAssertTrue(opened.got("probe://ads.invalid/test.js"), "and Lun's last ones undo a list's, in every part")
        let shown = await [opened.display(".promo"), opened.display("#text")]
        XCTAssertEqual(shown, ["none", "none"])
    }

    // MARK: - What can't be used

    func testWhatWebKitCantDoIsCountedByReason() {
        let reasons: [(String, FilterRules.Skipped)] = [
            ("site.invalid#?#.post:has-text(Sponsored)", .procedural),
            ("site.invalid#?#.post:-abp-contains(Ad)", .procedural),
            ("site.invalid##.post:style(display: block)", .procedural),
            ("site.invalid#$#abort-on-property-read adblock", .snippet),
            ("||ads.invalid/v.mp4$rewrite=abp-resource:blank-mp4,domain=site.invalid", .substitute),
            ("||ads.invalid^$redirect=noopjs,script", .substitute),
            ("$csp=script-src 'self' 'unsafe-inline',domain=site.invalid", .policy),
            ("||ads.invalid^$method=POST", .option),
            ("||ads.invalid^$domain=site.invalid|~www.site.invalid", .mixedSites),
            ("/ads\\.invalid\\/(?!ok)/", .expression),
            ("/one|*;two;", .malformed),
            ("||ads.invalid^$domain=[::1]", .malformed),
            ("$third-party", .malformed),
        ]
        for (filter, reason) in reasons {
            let report = FilterRules.convert([filter]).report
            XCTAssertEqual(report.skipped, [reason: 1], filter)
            XCTAssertEqual(report.used, 0, filter)
        }
        let nothing = FilterRules.convert(["[Adblock Plus 2.0]\n! Title: a list\n\n!##.not-a-rule\n"]).report
        XCTAssertEqual(nothing.rules, 0)
        // The older word for :has(), which WebKit knows.
        XCTAssertEqual(FilterRules.convert(["site.invalid#?#.post:-abp-has(> .ad)"]).report.hiding, 1)
        XCTAssertEqual(FilterRules.convert(["site.invalid#?#.a:has(b) .c:has(d)"]).report.hiding, 1)
        XCTAssertEqual(FilterRules.convert(["site.invalid#?#.a:has(b) .c:has(d:has(e))"]).report.skipped, [.procedural: 1])
    }

    func testExpressionsAreWrittenOut() {
        XCTAssertEqual(FilterRules.expressions(#"^https?:\/\/.*\.(club|xyz)\/"#), [#"^https?://.*\.club/"#, #"^https?://.*\.xyz/"#])
        XCTAssertEqual(FilterRules.expressions(#"\/[0-9a-f]{4}\/invoke\.js"#), [#"/[0-9a-f][0-9a-f][0-9a-f][0-9a-f]/invoke\.js"#])
        XCTAssertEqual(FilterRules.expressions(#"a(\d){1,3}\w{2,}.*"#), ["a([0-9])([0-9])?([0-9])?[A-Za-z0-9_][A-Za-z0-9_][A-Za-z0-9_]*"])
        XCTAssertEqual(FilterRules.expressions(#"\.(php|j$)"#), [#"\.php"#, #"\.j$"#])
        // Looking ahead, looking back, too many to write out, an end inside,
        // a hundred of anything.
        for text in ["a(?=b)", #"(a)\1"#, "[abc", "(a|b)(c|d)(e|f)(g|h)(i|j)(k|l)", "(a|b$)c", #"104\..{100,}"#, "a|", "(a|b)+"] {
            XCTAssertNil(FilterRules.expressions(Substring(text)), text)
        }
    }

    // MARK: - The lists in the app

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    /// Read once: some seconds in a debug build.
    private static let shipped: (texts: [String], converted: FilterRules.Converted) = {
        let texts = ["easylist.txt", "easyprivacy.txt"].compactMap { try? String(contentsOf: root.appendingPathComponent("FilterLists/\($0)"), encoding: .utf8) }
        return (texts, FilterRules.convert(texts))
    }()

    /// Every rule is used or counted as skipped, few are skipped, and each
    /// kind comes in about the numbers it did when this was written. A new
    /// version that moves one a lot is worth a look before it ships.
    func testTheShippedListsConvertWhole() {
        let report = Self.shipped.converted.report
        print("Filter lists: \(report)")
        let lines = Self.shipped.texts.joined(separator: "\n").split(separator: "\n").filter { !$0.hasPrefix("!") && !$0.hasPrefix("[Adblock") }
        XCTAssertEqual(report.rules, lines.count)
        XCTAssertEqual(report.used + report.left, report.rules, "none is lost quietly")
        XCTAssertLessThan(Double(report.left) / Double(report.rules), 0.006)
        XCTAssertTrue((90_000...140_000).contains(report.blocks), "\(report.blocks) blocks")
        XCTAssertTrue((2_000...6_000).contains(report.pages), "\(report.pages) pages and pop-ups")
        XCTAssertTrue((1_000...3_000).contains(report.exceptions), "\(report.exceptions) exceptions")
        XCTAssertTrue((18_000...32_000).contains(report.hiding), "\(report.hiding) hiding rules")
        for (reason, most) in [.procedural: 700, .snippet: 20, .substitute: 100, .policy: 20, .option: 20, .mixedSites: 20, .expression: 20, .malformed: 20] as [FilterRules.Skipped: Int] {
            XCTAssertLessThanOrEqual(report.skipped[reason] ?? 0, most, "\(reason)")
        }
        // Room to grow before a part is full and the lists take one more.
        XCTAssertEqual(Self.shipped.converted.parts.count, 2)
        for part in Self.shipped.converted.parts { XCTAssertLessThan(part.count, FilterRules.limit) }
        XCTAssertTrue(Self.shipped.converted.parts.allSatisfy { $0.json.utf8.allSatisfy { $0 < 128 } }, "ASCII: WebKit keeps the source, at twice the size otherwise")
    }

    /// WebKit drops a rule whose selector it can't read without a word.
    func testWebKitReadsEverySelectorInThem() async throws {
        let rules = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Self.shipped.converted.parts[1].json.utf8)) as? [[String: Any]])
        let selectors = Set(rules.compactMap { ($0["action"] as? [String: Any])?["selector"] as? String })
        XCTAssertGreaterThan(selectors.count, 15_000)
        let web = WKWebView(frame: .zero)
        let unread = try await web.callAsyncJavaScript("""
            const page = document.createDocumentFragment();
            return selectors.filter(s => { try { page.querySelector(s); return false; } catch { return true; } });
            """, arguments: ["selectors": Array(selectors)], contentWorld: .page) as? [String]
        XCTAssertEqual(unread, [])
    }

    /// Every rule with anything to it, and one host in fifty: each shape WebKit
    /// is given, in a list it compiles in a second. One rule it refuses would
    /// take the whole list with it.
    func testWebKitTakesEveryShapeInThem() async throws {
        for part in Self.shipped.converted.parts {
            let rules = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(part.json.utf8)) as? [[String: Any]])
            var kept: [[String: Any]] = []
            for (index, rule) in rules.enumerated() where index % 50 == 0 || (rule["trigger"] as? [String: Any])?.count != 1 { kept.append(rule) }
            let json = String(decoding: try JSONSerialization.data(withJSONObject: kept), as: UTF8.self)
            let list = try await Self.store.compileContentRuleList(forIdentifier: UUID().uuidString, encodedContentRuleList: json)
            XCTAssertNotNil(list)
        }
    }
}
