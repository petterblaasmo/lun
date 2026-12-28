import AppKit
import WebKit
import XCTest
@testable import Search

/// The site the field has filled in is asked to be ready a moment after the
/// last key, and only where that says nothing the page itself wouldn't.
@MainActor
final class ServerAheadTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    // MARK: - what decides

    private func site(_ place: String?, shy: Bool = false, proxied: Bool = false, sameStore: Bool = true,
                      asked: Set<String> = [], visited: Bool = true) -> String? {
        ServerAhead.site(for: place.flatMap(URL.init(string:)), shy: shy, proxied: proxied, sameStore: sameStore,
                         asked: asked, visited: { _ in visited })?.absoluteString
    }

    func testOnlyTheSiteIsNamed() {
        XCTAssertEqual(site("https://shop.example/a/page?q=words#there"), "https://shop.example/")
        XCTAssertEqual(site("https://someone:made-up@shop.example:8443/a"), "https://shop.example:8443/")
        XCTAssertEqual(site("https://shop.example"), "https://shop.example/")
    }

    func testNothingIsAskedWhereItCouldSayMoreThanThePage() {
        let place = "https://shop.example/"
        XCTAssertNotNil(site(place))
        XCTAssertNil(site(nil))
        XCTAssertNil(site(place, shy: true), "a private tab")
        XCTAssertNil(site(place, proxied: true), "a proxy is set")
        XCTAssertNil(site(place, sameStore: false), "the page will load in another store")
        XCTAssertNil(site(place, visited: false), "never been there")
        XCTAssertNil(site(place, asked: ["shop.example"]), "asked already")
        XCTAssertNotNil(site(place, asked: ["other.example"]))
    }

    func testThisMacAndItsNetworkAreLeftAlone() {
        for place in ["https://localhost:3000/", "https://app.localhost/", "https://site.test/", "https://studio.local/",
                      "https://127.0.0.1/", "https://192.168.1.10/", "https://[::1]/", "https://router/",
                      "http://shop.example/", "file:///Users/", "about:blank"] {
            XCTAssertNil(site(place), place)
        }
    }

    // MARK: - in a window

    func testAskedOnceAfterTheLastKey() async throws {
        try await withBrowser { browser, asked in
            for text in ["tu", "tube", "tubefin"] { browser.typed = text }
            XCTAssertNotNil(browser.ending)
            XCTAssertEqual(asked(), [], "not while typing")
            try await settle()
            XCTAssertEqual(asked(), ["https://www.tubefinish.example/"])

            browser.typed = "tubefinis"
            try await settle()
            browser.typed = ""
            browser.typed = "tubefin"
            try await settle()
            XCTAssertEqual(asked().count, 1, "once for each site")
        }
    }

    func testNotForWordsOrASiteYouHaveNotBeenTo() async throws {
        try await withBrowser { browser, asked in
            browser.typed = "tube finishing tools"
            try await settle()
            browser.typed = "neverbeen.example"
            try await settle()
            XCTAssertEqual(asked(), [])
        }
    }

    func testReturnBeforeThePauseAsksNothing() async throws {
        try await withBrowser { browser, asked in
            browser.typed = "tubefin"
            browser.typed = ""
            try await settle()
            XCTAssertEqual(asked(), [])
        }
    }

    func testNotInAPrivateWindow() async throws {
        try await withBrowser(privately: true) { browser, asked in
            browser.typed = "tubefinish.example"
            try await settle()
            XCTAssertEqual(asked(), [])
        }
    }

    func testNotWithTheSpacesProxySet() async throws {
        try await withBrowser { browser, asked in
            let key = SpaceProxy.key(for: browser.spaceID)
            var proxy = ProxySettingsValue()
            proxy.mode = .socks5
            proxy.host = "127.0.0.1"
            proxy.port = "1"
            try BrowserProxy.shared.setRoute(.custom(proxy), for: key)
            defer { try? BrowserProxy.shared.setRoute(nil, for: key) }
            browser.typed = "tubefin"
            try await settle()
            XCTAssertEqual(asked(), [])
        }
    }

    private func settle() async throws {
        try await Task.sleep(for: .seconds(ServerAhead.pause * 3))
    }

    private func withBrowser(privately: Bool = false, _ body: (Browser, () -> [String]) async throws -> Void) async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord(), privately: privately)
        browser.welcoming = false
        let suggests = browser.prefs.engineSuggests
        browser.prefs.engineSuggests = false
        let home = try XCTUnwrap(URL(string: "https://www.tubefinish.example/"))
        browser.history.record(home, title: "Tube Finish")
        defer {
            browser.history.forget(History.identity(for: home))
            browser.closeAll()
            browser.prefs.engineSuggests = suggests
        }
        XCTAssertEqual(browser.active?.isBlank, true)
        var asked: [String] = []
        browser.serverAhead.connect = { _, site in asked.append(site.absoluteString) }
        try await body(browser) { asked }
    }
}
