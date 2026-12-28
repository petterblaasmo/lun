import AppKit
import WebKit
import XCTest
@testable import Search

/// Feeds and XML as a tree, and JSON set out (DataPages.swift): which files
/// it is for, and what its script makes of them in a page of its own, put in
/// as an answer comes. In a tab: DataPagesTabTests.
@MainActor
final class DataPagesTests: XCTestCase {
    private static var pages: [Page] = []
    private var server: LocalPageServer!

    private static let feed = """
    <?xml version="1.0" encoding="utf-8"?>
    <!-- made up -->
    <rss xmlns:dc="http://purl.org/dc/elements/1.1/" version="2.0"><channel><title><![CDATA[Tea & <cake>]]></title>\
    <link>https://example.com/</link><item><title>One &amp; two</title><dc:creator>Someone</dc:creator>\
    <enclosure url="https://example.com/a.mp3?b=1&amp;c=2" length="3"/></item></channel></rss>
    """
    private static let sitemap = """
    <?xml version="1.0" encoding="utf-8"?>
    <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"><url><loc>https://example.com/one</loc></url>\
    <url><loc>https://example.com/two</loc></url><url><loc>javascript:alert(1)</loc></url></urlset>
    """
    /// What JSON.parse would change: a long number, keys that are numbers,
    /// one key twice. And a string that is markup.
    private static let answer = #"{"id":12345678901234567890,"b":1.0,"2":"two","1":"one","b":-0.10e+2,"#
        + #""note":"<script>document.title='ran'</script><img src=x onerror=\"document.title='ran'\">","#
        + #""site":"https:\/\/example.com\/a?b=1&c=2","not":"javascript:alert(1)","on":true,"off":null,"place":[59.9, 10.7],"#
        + #""list":[{"a":"\u00e5 \\"},{},[]]}"#
    private static let deep = String(repeating: "[", count: 3000) + "1" + String(repeating: "]", count: 3000)
    private static let page = "<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>A page</title></head><body><p>Words</p></body></html>"
    private static let picture = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"9\" height=\"9\"><rect width=\"9\" height=\"9\"/></svg>"

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        server = try LocalPageServer([
            "/feed": .init(type: "application/rss+xml", body: Self.feed),
            "/sitemap.xml": .init(type: "application/xml", body: Self.sitemap),
            "/broken.xml": .init(type: "text/xml", body: "<list><one>first</one><two>second</list>"),
            "/empty.xml": .init(type: "text/xml", body: ""),
            "/page.xhtml": .init(type: "application/xhtml+xml", body: Self.page),
            "/page.xml": .init(type: "application/xml", body: Self.page),
            "/picture.svg": .init(type: "image/svg+xml", body: Self.picture),
            "/picture.xml": .init(type: "application/xml", body: Self.picture),
            "/styled.xml": .init(type: "text/xml", body: "<?xml-stylesheet type=\"text/css\" href=\"/a.css\"?><a><b>c</b></a>"),
            "/carries.xml": .init(type: "text/xml",
                                  body: "<a><style xmlns=\"http://www.w3.org/1999/xhtml\">a{color:red}</style><b>c</b></a>"),
            "/a.css": .init(type: "text/css", body: "a{display:block}"),
            "/answer": .init(type: "application/json; charset=utf-8", body: Self.answer),
            "/deep": .init(type: "application/json", body: Self.deep),
            "/empty.json": .init(type: "application/json", body: ""),
            "/one.json": .init(type: "application/json", body: "42"),
            "/bad.json": .init(type: "application/json", body: "{\"a\": 1,\n \"b\": oops}"),
            "/unnamed": .init(type: "application/json", body: "{\"kafé\":\"blåbær\"}"),
            // The type's line, and another after it.
            "/sandbox": .init(type: "application/json\r\nContent-Security-Policy: sandbox; default-src 'none'", body: Self.answer),
            "/sandbox.xml": .init(type: "text/xml\r\nContent-Security-Policy: sandbox; default-src 'none'", body: Self.sitemap),
        ])
    }

    override func tearDown() async throws {
        Self.pages.forEach { $0.close() }
        Self.pages = []
        server.stop()
        server = nil
        try await super.tearDown()
    }

    // MARK: - Which files, and how they start

    func testOnlyFeedsXMLAndJSON() {
        for type in ["application/json", "text/json", "application/ld+json", "application/feed+json", "Application/JSON"] {
            XCTAssertEqual(DataPages.kind(type), .json, type)
        }
        for type in ["text/xml", "application/xml", "application/rss+xml", "application/atom+xml", "application/rdf+xml"] {
            XCTAssertEqual(DataPages.kind(type), .xml, type)
        }
        for type in ["text/html", "text/plain", "application/xhtml+xml", "image/svg+xml", "application/mathml+xml",
                     "text/javascript", "application/pdf", "application/jsonp", nil] {
            XCTAssertNil(DataPages.kind(type), type ?? "none")
        }
    }

    func testNearIsThisMacAndItsNetwork() {
        for near in ["http://localhost:3000/a", "http://api.localhost/", "http://127.0.0.1:8080/", "http://[::1]:3000/", "http://shop.test/",
                     "http://10.0.0.4/", "http://192.168.1.20:8123/api", "http://172.20.0.2/", "http://printer.local/", "http://nas/",
                     "http://[fd12:3456::1]/", "http://[fe80::1]/", "file:///Users/someone/a.json"] {
            XCTAssertTrue(DataPages.near(URL(string: near)), near)
        }
        for far in ["https://api.example.com/", "https://172.32.0.1/", "http://8.8.8.8/", "https://10.io/", "http://[2001:db8::1]/",
                    "https://localhost.example.com/", "about:blank"] {
            XCTAssertFalse(DataPages.near(URL(string: far)), far)
        }
        XCTAssertFalse(DataPages.near(nil))
    }

    func testTheBoxStaysAsYouLeftIt() {
        let kept = InMemory(), mine = URL(string: "http://localhost:3000/a"), web = URL(string: "https://api.example.com/")
        XCTAssertTrue(DataPages.startsPretty(mine, shy: false, store: kept))
        XCTAssertFalse(DataPages.startsPretty(web, shy: false, store: kept))
        // A private window's is written nowhere, and the others don't hear of it.
        DataPages.chose(true, on: web, shy: true, store: kept)
        XCTAssertTrue(DataPages.startsPretty(web, shy: true, store: kept))
        XCTAssertFalse(DataPages.startsPretty(web, shy: false, store: kept))
        XCTAssertTrue(kept.values.isEmpty)
        DataPages.chose(false, on: web, shy: true, store: kept)
        // One for what is near, one for the rest of the web.
        DataPages.chose(true, on: URL(string: "https://other.example.org/x.json"), shy: false, store: kept)
        XCTAssertTrue(DataPages.startsPretty(web, shy: false, store: kept))
        DataPages.chose(false, on: mine, shy: false, store: kept)
        XCTAssertFalse(DataPages.startsPretty(mine, shy: false, store: kept))
        XCTAssertTrue(DataPages.startsPretty(web, shy: false, store: kept))
    }

    func testSavedUnderItsOwnName() {
        func name(_ address: String, _ kind: DataPages.Kind) -> String { DataPages.name(of: URL(string: address), kind) }
        XCTAssertEqual(name("https://example.com/feed.xml", .xml), "feed.xml")
        XCTAssertEqual(name("https://example.com/feed.rss?page=2", .xml), "feed.xml")
        XCTAssertEqual(name("https://example.com/blog/feed/", .xml), "feed.xml")
        XCTAssertEqual(name("https://api.example.com/v1.2", .json), "v1.2.json")
        XCTAssertEqual(name("https://example.com/", .json), "example.com.json")
    }

    func testColoursAreReadable() throws {
        let colours = [Palette.NS.codeName, Palette.NS.codeString, Palette.NS.codeWord, Palette.NS.codeComment,
                       Palette.NS.ink, Palette.NS.muted]
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            var ratios: [CGFloat] = []
            try XCTUnwrap(NSAppearance(named: look)).performAsCurrentDrawingAppearance {
                let ground = Self.light(Palette.NS.ground)
                ratios = colours.map { colour in
                    let on = Self.light(colour)
                    return (max(on, ground) + 0.05) / (min(on, ground) + 0.05)
                }
            }
            XCTAssertEqual(ratios.count, colours.count)
            XCTAssertGreaterThanOrEqual(ratios.min() ?? 0, 4.5, "\(look.rawValue): \(ratios)")
        }
    }

    private static func light(_ colour: NSColor) -> CGFloat {
        guard let c = colour.usingColorSpace(.sRGB) else { return 0 }
        func part(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * part(c.redComponent) + 0.7152 * part(c.greenComponent) + 0.0722 * part(c.blueComponent)
    }

    // MARK: - XML

    func testAFeedIsATreeOfItsTags() async throws {
        let page = try await open("/feed")
        XCTAssertEqual(page.said.first?["shows"], true)
        XCTAssertEqual(page.said.first?["json"], false)
        let text = try await page.string("document.querySelector('.tree').textContent")
        XCTAssertEqual(text, """
        <!-- made up -->
        <rss xmlns:dc="http://purl.org/dc/elements/1.1/" version="2.0">
          <channel>
            <title><![CDATA[Tea & <cake>]]></title>
            <link>https://example.com/</link>
            <item>
              <title>One &amp; two</title>
              <dc:creator>Someone</dc:creator>
              <enclosure url="https://example.com/a.mp3?b=1&amp;c=2" length="3"/>
            </item>
          </channel>
        </rss>

        """)
        // What Find looks in, and what an agent reads.
        let shown = try await page.string("document.body.innerText")
        XCTAssertTrue(shown.contains("<dc:creator>Someone</dc:creator>"), shown)
        let links = try await page.strings("[...document.links].map((a) => a.href)")
        XCTAssertEqual(links, ["https://example.com/", "https://example.com/a.mp3?b=1&c=2"], "a namespace is no link")
        let folds = try await page.strings("[...document.querySelectorAll('summary')].map((s) => s.getAttribute('aria-label'))")
        XCTAssertEqual(folds, ["rss, 1 element", "channel, 3 elements", "item, 3 elements"])
    }

    func testOnlyWebAddressesInASitemapAreLinks() async throws {
        let page = try await open("/sitemap.xml")
        let links = try await page.strings("[...document.links].map((a) => a.href)")
        XCTAssertEqual(links, ["https://example.com/one", "https://example.com/two"])
        let folded = try await page.string("""
        (() => { const s = document.querySelectorAll('summary')[1]; s.parentNode.open = false; return getComputedStyle(s, '::after').content; })()
        """)
        XCTAssertEqual(folded, "\"…</url>\"")
    }

    func testBrokenXMLSaysSoAndShowsWhatWasRead() async throws {
        let page = try await open("/broken.xml")
        let bar = try await page.string("document.querySelector('.bar').textContent")
        XCTAssertTrue(bar.hasPrefix("This XML is broken, so this is only the start of it: "), bar)
        let tree = try await page.string("document.querySelector('.tree').textContent")
        XCTAssertTrue(tree.contains("<one>first</one>"), tree)
        XCTAssertFalse(tree.contains("parsererror"), tree)
    }

    func testPagesPicturesAndXMLWithALookOfItsOwnAreLeftAlone() async throws {
        for path in ["/page.xhtml", "/page.xml", "/picture.svg", "/picture.xml", "/styled.xml", "/carries.xml", "/empty.xml"] {
            // Asked to draw even what `kind` turns away.
            let page = try await open(path, as: .init(kind: .xml))
            let drawn = try await page.string("""
            [!!document.querySelector('.tree'), '__lunData' in window, document.adoptedStyleSheets.length].join(' ')
            """)
            XCTAssertEqual(drawn, "false false 0", path)
            XCTAssertNotEqual(page.said.last?["shows"], true, path)
        }
    }

    // MARK: - JSON

    func testJSONIsTheFilesOwnText() async throws {
        let page = try await open("/answer")
        XCTAssertEqual(page.said.first?["json"], true)
        let text = try await page.string("document.querySelector('.tree').textContent")
        XCTAssertEqual(bare(text), bare(Self.answer), "every number, key and string as it was sent, in the order it was sent")
        XCTAssertTrue(text.hasPrefix("{\n  \"id\": 12345678901234567890,\n  \"b\": 1.0,\n  \"2\": \"two\",\n  \"1\": \"one\",\n  \"b\": -0.10e+2,\n"), text)
        XCTAssertTrue(text.contains("\n  \"place\": [59.9, 10.7],\n"), text)
        // Markup in it is words, and only a web address is a link.
        let made = try await page.string("document.title + '|' + document.querySelectorAll('script,img').length")
        XCTAssertEqual(made, "|0")
        let links = try await page.strings("[...document.links].map((a) => a.href)")
        XCTAssertEqual(links, ["https://example.com/a?b=1&c=2"])
        // The page itself finds nothing of Lun's.
        let own = try await page.web.evaluateJavaScript("typeof window.__lunData + typeof (window.webkit || {}).messageHandlers") as? String
        XCTAssertEqual(own?.hasPrefix("undefined"), true)
    }

    func testCopyingGivesTheText() async throws {
        let page = try await open("/answer")
        let copied = try await page.string("""
        (() => {
          document.querySelectorAll('details')[1].open = false;
          getSelection().selectAllChildren(document.body);
          const e = new ClipboardEvent('copy', { clipboardData: new DataTransfer(), bubbles: true, cancelable: true });
          document.dispatchEvent(e);
          return e.clipboardData.getData('text/plain');
        })()
        """)
        XCTAssertEqual(bare(copied), bare(Self.answer), "what is folded comes along")
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(copied.utf8)))
    }

    func testTheBoxGoesBetweenTheTextAndTheTree() async throws {
        let page = try await open("/answer", as: .init(kind: .json, pretty: false))
        let look = "getComputedStyle(document.querySelector('pre')).display + ' ' + getComputedStyle(document.querySelector('.tree')).display"
        let first = try await page.string(look)
        XCTAssertEqual(first, "block none")
        let sent = try await page.string("document.querySelector('pre').textContent")
        XCTAssertEqual(sent, Self.answer)
        let label = try await page.string("document.querySelector('input').getAttribute('aria-label')")
        XCTAssertEqual(label, "Pretty-print")
        let then = try await page.string("(document.querySelector('input').click(), \(look))")
        XCTAssertEqual(then, "none block")
        try await page.settled()
        let text = try await page.string("document.querySelector('.tree').textContent")
        XCTAssertEqual(bare(text), bare(Self.answer))
        XCTAssertEqual(page.said.last, ["pretty": true])
    }

    func testDeepNesting() async throws {
        let page = try await open("/deep")
        let text = try await page.string("document.querySelector('.tree').textContent")
        XCTAssertEqual(bare(text), Self.deep)
        let boxes = try await page.string("String(document.querySelectorAll('details').length)")
        XCTAssertEqual(boxes, "100", "past that, its text")
        // However far in, a line has room for a few words, and its arrow is
        // beside it: the page scrolls sideways instead.
        let least = try await page.string("""
        String(Math.min(...[...document.querySelectorAll('.tree .l, .tree summary')].map(l => {
          const s = getComputedStyle(l); return Math.round(l.clientWidth - parseFloat(s.paddingLeft) - parseFloat(s.paddingRight)); })) >= 180)
        """)
        XCTAssertEqual(least, "true")
        let apart = try await page.string("""
        String(Math.round(Math.max(...[...document.querySelectorAll('.tree summary')].map(top => {
          const words = document.createTreeWalker(top, NodeFilter.SHOW_TEXT), range = document.createRange();
          for (let text; (text = words.nextNode());) {
            const from = text.data.search(/\\S/);
            if (from < 0) continue;
            range.setStart(text, from); range.setEnd(text, from + 1);
            return Math.abs(range.getBoundingClientRect().left - top.querySelector('i').getBoundingClientRect().right);
          }
        }))))
        """)
        XCTAssertLessThanOrEqual(try XCTUnwrap(Int(apart)), 2, "pixels between an arrow and what it folds, a hundred boxes in")
    }

    func testNothingToSetOut() async throws {
        for path in ["/empty.json", "/one.json"] {
            let page = try await open(path)
            let made = try await page.string("String(document.querySelectorAll('.tree,input,.bar').length)")
            XCTAssertEqual(made, "0", path)
        }
        let page = try await open("/bad.json")
        let says = try await page.string("document.querySelector('.bar').dataset.says")
        XCTAssertEqual(says, "Not valid JSON: line 2, column 7.")
        let shown = try await page.string("getComputedStyle(document.querySelector('pre')).display")
        XCTAssertEqual(shown, "block", "the text stays")
    }

    func testPastTheLimitItIsText() async throws {
        let long = try await open("/answer", as: .init(kind: .json, pretty: true, text: 100))
        let many = try await open("/answer", as: .init(kind: .json, pretty: true, lines: 5))
        for page in [long, many] {
            let says = try await page.string("document.querySelector('.bar').dataset.says + document.querySelectorAll('.tree').length")
            XCTAssertEqual(says, "Too large to pretty-print.0")
            let sent = try await page.string("getComputedStyle(document.querySelector('pre')).display + document.querySelector('pre').textContent")
            XCTAssertEqual(sent, "block" + Self.answer)
        }
        let tree = try await open("/feed", as: .init(kind: .xml, lines: 5))
        let says = try await tree.string("document.querySelector('.bar').dataset.says")
        XCTAssertEqual(says, "Too large to show as a tree. This is its text.")
        let text = try await tree.string("document.querySelector('pre').textContent")
        XCTAssertTrue(text.contains("<dc:creator>Someone</dc:creator>"), text)
    }

    func testJSONWithNoCharacterSetIsUTF8() async throws {
        for pretty in [true, false] {
            let page = try await open("/unnamed", as: .init(kind: .json, pretty: pretty, unnamed: true))
            let text = try await page.string("document.querySelector('pre').textContent")
            XCTAssertEqual(text, "{\"kafé\":\"blåbær\"}")
        }
    }

    // MARK: - Policies and keys

    func testAFileThatSandboxesItselfIsDrawnToo() async throws {
        let page = try await open("/sandbox")
        let text = try await page.string("document.querySelector('.tree').textContent")
        XCTAssertEqual(bare(text), bare(Self.answer))
        // Its policy turns away styles too, and Lun's is worn all the same.
        let look = try await page.string("getComputedStyle(document.querySelector('pre')).display + getComputedStyle(document.querySelector('summary')).whiteSpace")
        XCTAssertTrue(look.hasPrefix("nonepre"), look)
        let feed = try await open("/sandbox.xml")
        let tree = try await feed.string("document.querySelector('.tree').textContent")
        XCTAssertTrue(tree.contains("<loc>https://example.com/two</loc>"), tree)
    }

    func testArrowsFoldAndMove() async throws {
        let page = try await open("/answer")
        let went = try await page.strings("""
        (() => {
          const tops = [...document.querySelectorAll('summary')], out = [];
          const key = (key, altKey) => {
            document.activeElement.dispatchEvent(new KeyboardEvent('keydown', { key, altKey: !!altKey, bubbles: true, cancelable: true }));
            out.push(tops.indexOf(document.activeElement) + ' ' + tops.map((s) => s.parentNode.open ? 1 : 0).join(''));
          };
          tops[0].focus();
          key('ArrowRight'); key('ArrowDown'); key('ArrowLeft'); key('ArrowLeft'); key('ArrowUp'); key('ArrowLeft', true); key('ArrowRight', true);
          out.push(String(tops.filter((s) => s.tabIndex === 0).length));
          tops[1].firstChild.dispatchEvent(new MouseEvent('click', { detail: 1, altKey: true, bubbles: true, cancelable: true }));
          out.push(tops.map((s) => s.parentNode.open ? 1 : 0).join(''));
          return out;
        })()
        """)
        // Three folds: the whole, the list in it, and an object in that.
        XCTAssertEqual(went, ["1 111", "2 111", "2 110", "1 110", "0 110", "0 000", "0 111", "1", "100"])
    }

    // MARK: -

    /// Without its white space: what a tree adds to JSON and takes from it.
    /// The strings here have a space or none in both.
    private func bare(_ text: String) -> String { text.filter { !$0.isWhitespace } }

    private func open(_ path: String, as start: DataPages.Start? = nil) async throws -> Page {
        let page = Page(start)
        Self.pages.append(page)
        page.web.load(URLRequest(url: server.url(path)))
        try await page.settled()
        return page
    }

    /// A page that gets the script as a tab gives it: as its answer comes.
    private final class Page: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let web: WKWebView
        var said: [[String: Bool]] = []
        private let start: DataPages.Start?
        private var loaded = false

        init(_ start: DataPages.Start?) {
            self.start = start
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            // As a tab's: with the Web Inspector on, WebKit draws a tree of
            // its own for XML, unless the script keeps it from it.
            Web.inspector(configuration.preferences)
            web = WKWebView(frame: NSRect(x: 0, y: 0, width: 700, height: 500), configuration: configuration)
            super.init()
            web.configuration.userContentController.add(self, contentWorld: Web.world, name: DataRelay.name)
            web.navigationDelegate = self
        }

        func close() {
            web.navigationDelegate = nil
            web.stopLoading()
            web.configuration.userContentController.removeAllUserScripts()
            web.configuration.userContentController.removeAllScriptMessageHandlers()
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let body = message.body as? [String: Bool] { said.append(body) }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor response: WKNavigationResponse,
            decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
        ) {
            if let start = start ?? DataPages.start(for: response.response, shy: false, agent: false) {
                let controller = webView.configuration.userContentController
                controller.addUserScript(WKUserScript(source: DataPages.script(start), injectionTime: .atDocumentStart,
                                                      forMainFrameOnly: true, in: Web.world))
                controller.addUserScript(WKUserScript(source: DataPages.end, injectionTime: .atDocumentEnd,
                                                      forMainFrameOnly: true, in: Web.world))
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded = true }

        /// It has all come, and every line of it is drawn.
        func settled() async throws {
            let limit = Date().addingTimeInterval(20)
            while Date() < limit {
                if loaded {
                    let drawing = try await string("String(!!(window.__lunData && window.__lunData.busy))")
                    if drawing == "false" { return }
                }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            throw NSError(domain: "DataPagesTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(web.url?.path ?? "?") never settled"])
        }

        func string(_ js: String) async throws -> String {
            let value = try await web.callAsyncJavaScript("return (\(js));", arguments: [:], in: nil, contentWorld: Web.world)
            return try XCTUnwrap(value as? String)
        }

        func strings(_ js: String) async throws -> [String] {
            let value = try await web.callAsyncJavaScript("return (\(js));", arguments: [:], in: nil, contentWorld: Web.world)
            return try XCTUnwrap(value as? [String])
        }
    }

    /// Settings that are written nowhere.
    private final class InMemory: UserDefaults {
        var values: [String: Any] = [:]
        override func object(forKey name: String) -> Any? { values[name] }
        override func set(_ value: Bool, forKey name: String) { values[name] = value }
    }
}
