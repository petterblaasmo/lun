import AppKit
import WebKit
import XCTest
@testable import Search

/// Open This Site as Chrome (AsChrome.swift): which sites it is for, what a
/// page and each of its requests say, and the sign-ins that never see it.
/// Every server here is made up and on this Mac.
@MainActor
final class AsChromeTests: XCTestCase {
    /// Never kept in a property: a test case is made before its world is.
    private var choice: AsChrome { .shared }

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    override func tearDown() async throws {
        AsChrome.shared.forget()
        AsChrome.isThisMac = { DevMode.isLocal($0) }
        Store.settings.removeObject(forKey: "test.signInHosts")
    }

    // MARK: - which sites

    func testASiteIsItsRegistrableDomainOnTheWebAlone() {
        func site(_ address: String) -> String? { AsChrome.site(of: URL(string: address)) }
        XCTAssertEqual(site("https://video.example/watch?v=1"), "video.example")
        XCTAssertEqual(site("https://www.youtube.com/watch"), "youtube.com")
        XCTAssertEqual(site("http://M.YouTube.com:8080/"), "youtube.com")
        XCTAssertEqual(site("https://www.bbc.co.uk/news"), "bbc.co.uk")
        XCTAssertNil(AsChrome.site(of: nil))
        for address in ["file:///tmp/page.html", "about:blank", "data:text/html,hello",
                        "chrome-extension://abcdefgh/options.html", "webkit-extension://abcdefgh/options.html",
                        "http://localhost:3000/", "http://127.0.0.1:8080/", "http://[::1]:8080/", "https://shop.localhost/",
                        "https://shop.test/", "http://printer/"] {
            XCTAssertNil(site(address), address)
        }
    }

    func testSignInsAreKeptOut() {
        for host in ["accounts.google.com", "google.com", "www.google.co.uk", "accounts.youtube.com",
                     "www.recaptcha.net", "login.microsoftonline.com", "login.microsoft.com", "login.live.com",
                     "account.live.com", "appleid.apple.com", "idmsa.apple.com", "account.apple.com"] {
            XCTAssertTrue(AsChrome.keepsOut(host), host)
            XCTAssertNil(AsChrome.site(of: URL(string: "https://\(host)/")), host)
        }
        for host in ["www.youtube.com", "video.example", "notgoogle.com", "blog.google", "www.apple.com",
                     "teams.microsoft.com", "notlogin.live.com.example"] {
            XCTAssertFalse(AsChrome.keepsOut(host), host)
        }
    }

    func testOfferedInYourOwnTabsAlone() {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let tab = browser.open(URL(string: "http://127.0.0.1:9/")!, foreground: false)
        XCTAssertNil(choice.offered(for: tab), "not for this Mac")
        AsChrome.isThisMac = { _ in false }
        XCTAssertEqual(choice.offered(for: tab), "127.0.0.1")
        tab.agent = true
        XCTAssertNil(choice.offered(for: tab), "not in an agent's headless page")
        tab.asYou = true
        XCTAssertEqual(choice.offered(for: tab), "127.0.0.1", "an agent's page signed in as you is yours")
        XCTAssertFalse(Search.Tab(shy: true).takesSiteNames, "not in a private tab")
    }

    func testKeptPerSiteAndNothingLeftOnceOff() throws {
        let suite = "as-chrome-\(UUID().uuidString)"
        let settings = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { settings.removePersistentDomain(forName: suite) }
        let video = URL(string: "https://video.example/a"), other = URL(string: "https://other.example/")
        let first = AsChrome(settings: settings)
        XCTAssertFalse(first.opens(video), "off until turned on")
        first.set(true, for: "video.example")
        XCTAssertTrue(first.opens(video))
        XCTAssertFalse(first.opens(other))
        XCTAssertTrue(AsChrome(settings: settings).opens(video), "and after a relaunch")
        first.set(false, for: "video.example")
        XCTAssertFalse(first.opens(video))
        XCTAssertNil(settings.object(forKey: AsChrome.key))
    }

    func testForgottenWithTheOtherSiteChoices() {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        choice.set(true, for: "video.example")
        browser.forgetCaptureChoices()
        XCTAssertTrue(choice.sites.isEmpty)
        XCTAssertNil(Store.settings.object(forKey: AsChrome.key))
    }

    // MARK: - the names

    func testLunsNameIsWhatWebKitSays() async throws {
        let web = WKWebView(frame: .zero, configuration: Web.configuration(shy: true))
        let said = try await web.evaluateJavaScript("navigator.userAgent") as? String
        XCTAssertEqual(said, AsChrome.own)
        XCTAssertTrue(AsChrome.chrome.contains(" Chrome/\(Crx.chromeVersion) "))
        XCTAssertFalse(AsChrome.chrome.contains("Version/"))
    }

    /// The name a request to `address` goes out with by the rules, as WebKit
    /// goes by their priorities; nil when none is about it.
    private func name(_ rules: [[String: Any]], _ address: String, page: Bool = true) throws -> String? {
        var best: (priority: Int, name: String?) = (-1, nil)
        for rule in rules {
            let trigger = try XCTUnwrap(rule["trigger"] as? [String: Any])
            let action = try XCTUnwrap(rule["action"] as? [String: Any])
            let filter = try NSRegularExpression(pattern: XCTUnwrap(trigger["url-filter"] as? String))
            guard page || trigger["resource-type"] == nil,
                  filter.firstMatch(in: address, range: NSRange(address.startIndex..., in: address)) != nil else { continue }
            let header = try XCTUnwrap((action["request-headers"] as? [[String: String]])?.first)
            XCTAssertEqual(header["header"], "User-Agent")
            let priority = try XCTUnwrap(action["priority"] as? Int)
            XCTAssertNotEqual(priority, best.priority, "two rules that say different things, neither ahead: \(address)")
            if priority > best.priority { best = (priority, header["value"]) }
        }
        return best.name
    }

    func testTheRulesNameEveryStepOfAPage() throws {
        let rules = AsChrome.rules(for: ["video.example", "youtube.com"])
        for address in ["https://video.example/", "http://video.example:8080/a", "https://www.youtube.com/watch"] {
            XCTAssertEqual(try name(rules, address), AsChrome.chrome, address)
            XCTAssertNil(try name(rules, address, page: false), address)
        }
        for address in ["https://other.example/", "https://notyoutube.com/", "https://youtube.com.example/",
                        "https://other.example/?next=https://youtube.com/"] {
            XCTAssertEqual(try name(rules, address), AsChrome.own, address)
            XCTAssertNil(try name(rules, address, page: false), address)
        }
        // Kept out on the site's own domain too, and in a frame.
        for address in ["https://accounts.youtube.com/accounts/SetSID", "https://accounts.google.com/signin",
                        "https://www.google.co.uk/recaptcha", "https://login.microsoftonline.com/common",
                        "https://appleid.apple.com/auth"] {
            XCTAssertEqual(try name(rules, address), AsChrome.own, address)
            XCTAssertEqual(try name(rules, address, page: false), AsChrome.own, address)
        }
    }

    // MARK: - a page's preferences

    /// The name `request` is given and whether the rules may change it.
    private func told(_ address: String, carrying header: String? = nil, mainFrame: Bool = true,
                      in web: WKWebView) async throws -> (name: String?, ruled: Bool) {
        let preferences = WKWebpagePreferences()
        var request = URLRequest(url: try XCTUnwrap(URL(string: address)))
        if let header { request.setValue(header, forHTTPHeaderField: "User-Agent") }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            choice.apply(to: preferences, for: request, mainFrame: mainFrame, in: web,
                         web.configuration.userContentController) { done.resume() }
        }
        let name = preferences.value(forKey: "_customUserAgent") as? String
        let patterns = preferences.value(forKey: "_activeContentRuleListActionPatterns") as? [String: Any]
        return (name?.isEmpty == false ? name : nil, patterns?.isEmpty == false)
    }

    func testOnlyAPageThatHasToDoWithChromeIsTouched() async throws {
        let web = WKWebView(frame: .zero, configuration: Web.configuration(shy: true))
        var said = try await told("https://video.example/", in: web)
        XCTAssertNil(said.name, "nothing until it is turned on")
        XCTAssertFalse(said.ruled)

        // Not waited for: the first page does (whenReady).
        choice.set(true, for: "video.example")
        said = try await told("https://video.example/", in: web)
        XCTAssertTrue(choice.works, "the rules compile")
        XCTAssertEqual(said.name, AsChrome.chrome)
        XCTAssertTrue(said.ruled)

        for address in ["https://other.example/", "https://accounts.google.com/signin", "about:blank"] {
            said = try await told(address, in: web)
            XCTAssertNil(said.name, address)
            XCTAssertFalse(said.ruled, address)
        }
        // A redirect away from the site, which brings its header.
        said = try await told("https://accounts.google.com/signin", carrying: AsChrome.chrome, in: web)
        XCTAssertNil(said.name)
        XCTAssertTrue(said.ruled, "the rules put Lun's name back")
        // WebKit throws at a name for a frame.
        said = try await told("https://video.example/", mainFrame: false, in: web)
        XCTAssertNil(said.name)

        web.customUserAgent = "A made-up device"
        said = try await told("https://video.example/", in: web)
        XCTAssertNil(said.name, "a device picked for the page wins")
        XCTAssertFalse(said.ruled)
        web.customUserAgent = nil

        choice.set(false, for: "video.example")
        said = try await told("https://video.example/", in: web)
        XCTAssertNil(said.name)
        XCTAssertFalse(said.ruled)
    }

    // MARK: - real pages

    /// 127.0.0.1 is the site opened as Chrome, and localhost every other one.
    private final class Servers {
        let site, other, back: LocalPageServer

        init() throws {
            func page(_ body: String) -> LocalPageServer.Page {
                .init(type: "text/html", body: "<!doctype html>\(body)", headers: ["Cache-Control": "no-store"])
            }
            func moved(to url: String) -> LocalPageServer.Page {
                .init(status: "302 Found", type: "text/html", body: "", headers: ["Location": url, "Cache-Control": "no-store"])
            }
            // What the frame's own script sees, as an address it asks for.
            let says = "<script>new Image().src = /Chrome/.test(navigator.userAgent + navigator.appVersion) ? '/says-chrome' : '/says-lun'</script>"
            other = try LocalPageServer(["/b": page("<p>B"), "/frame": page(says)])
            site = try LocalPageServer([
                "/a": page("<p>A"), "/c": page("<p>C"),
                "/framed": page("<iframe src='\(Self.localhost(other, "/frame"))'></iframe>"),
                "/away": moved(to: Self.localhost(other, "/b").absoluteString),
            ])
            back = try LocalPageServer(["/home": moved(to: site.url("/c").absoluteString)])
        }

        static func localhost(_ server: LocalPageServer, _ path: String) -> URL {
            URL(string: "http://localhost:\(server.port)\(path)")!
        }

        func stop() { [site, other, back].forEach { $0.stop() } }
    }

    private func loaded(_ web: WKWebView, _ url: URL, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<600 {
            if web.url == url, !web.isLoading { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("never loaded \(url)", file: file, line: line)
        throw CancellationError()
    }

    /// The page and the request it came by, both `name`.
    private func check(_ web: WKWebView, _ server: LocalPageServer, _ url: URL, says name: String,
                       _ step: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await loaded(web, url, file: file, line: line)
        XCTAssertEqual(server.header("User-Agent", of: url.path), name, "\(step): the header", file: file, line: line)
        let page = try await web.evaluateJavaScript("navigator.userAgent") as? String
        XCTAssertEqual(page, name, "\(step): the page", file: file, line: line)
        let version = try await web.evaluateJavaScript("navigator.appVersion") as? String
        XCTAssertEqual(version, String(name.dropFirst("Mozilla/".count)), "\(step): appVersion", file: file, line: line)
    }

    /// In a tab: on, by link and redirect to another site and back, Back, and
    /// off again. `signIn`: the other site is one of the sign-ins kept out.
    private func wander(signIn: Bool) async throws {
        AsChrome.isThisMac = { _ in false }
        if signIn { Store.settings.set(["localhost"], forKey: "test.signInHosts") }
        let servers = try Servers()
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll(); servers.stop() }
        let a = servers.site.url("/a"), c = servers.site.url("/c"), b = Servers.localhost(servers.other, "/b")

        let tab = browser.open(a, foreground: true)
        try await check(tab.web, servers.site, a, says: AsChrome.own, "before")
        choice.set(true, for: try XCTUnwrap(choice.offered(for: tab))) { tab.reload() }
        for _ in 0..<600 where servers.site.header("User-Agent", of: "/a") != AsChrome.chrome {
            try await Task.sleep(for: .milliseconds(25))
        }
        try await check(tab.web, servers.site, a, says: AsChrome.chrome, "turned on")
        XCTAssertEqual(servers.site.requests.filter { $0 == "/a" }.count, 2, "loaded again once")

        tab.go(to: b)
        try await check(tab.web, servers.other, b, says: AsChrome.own, "another site")
        tab.back()
        try await check(tab.web, servers.site, a, says: AsChrome.chrome, "Back")
        tab.go(to: servers.site.url("/away"))
        try await check(tab.web, servers.other, b, says: AsChrome.own, "redirected away")
        XCTAssertEqual(servers.site.header("User-Agent", of: "/away"), AsChrome.chrome)
        tab.go(to: Servers.localhost(servers.back, "/home"))
        try await check(tab.web, servers.site, c, says: AsChrome.chrome, "redirected back")
        XCTAssertEqual(servers.back.header("User-Agent", of: "/home"), AsChrome.own)

        choice.set(false, for: "127.0.0.1") { tab.reload() }
        for _ in 0..<600 where servers.site.header("User-Agent", of: "/c") != AsChrome.own {
            try await Task.sleep(for: .milliseconds(25))
        }
        try await check(tab.web, servers.site, c, says: AsChrome.own, "turned off")
    }

    func testHeaderAndPageAgreeOnTheWayToAnotherSiteAndBack() async throws { try await wander(signIn: false) }

    func testASignInOnTheWaySeesLun() async throws { try await wander(signIn: true) }

    func testASignInInAFrameSeesLun() async throws {
        AsChrome.isThisMac = { _ in false }
        Store.settings.set(["localhost"], forKey: "test.signInHosts")
        choice.set(true, for: "127.0.0.1")
        let servers = try Servers()
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll(); servers.stop() }
        let framed = servers.site.url("/framed")
        let tab = browser.open(framed, foreground: true)
        try await check(tab.web, servers.site, framed, says: AsChrome.chrome, "the page")
        try await frame(servers)

        // And in the side panel, whose website goes by it as a tab does.
        let panels = SidePanelPages.shared
        defer { panels.drop(in: browser) }
        panels.loadSite(framed, space: browser.spaceID, in: browser)
        let panel = try XCTUnwrap(panels.site(in: browser))
        try await check(panel, servers.site, framed, says: AsChrome.chrome, "the panel")
        try await frame(servers, times: 2)
    }

    private func frame(_ servers: Servers, times: Int = 1) async throws {
        for _ in 0..<600 where servers.other.requests.filter({ $0.hasPrefix("/says-") }).count < times {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(servers.other.requests.filter { $0.hasPrefix("/says-") }, Array(repeating: "/says-lun", count: times))
        XCTAssertEqual(servers.other.header("User-Agent", of: "/frame"), AsChrome.own)
    }
}
