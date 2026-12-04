import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// One site's cookies and data, cleared from its card (#455). A store of the
/// test's own, in memory, holds two sites; only the one asked for goes.
@MainActor
final class SiteDataTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []
    private var views: [WKWebView] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        views.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    // MARK: - which records are the site's

    func testARecordIsTheHostsSite() {
        XCTAssertTrue(Browser.siteOwns("example.com", host: "example.com"))
        XCTAssertTrue(Browser.siteOwns("example.com", host: "shop.example.com"))
        XCTAssertTrue(Browser.siteOwns("Example.COM", host: "www.example.com"))
        // Its subdomains go with it, as the issue asks.
        XCTAssertTrue(Browser.siteOwns("shop.example.com", host: "example.com"))
        // A name that only ends the same is another site.
        XCTAssertFalse(Browser.siteOwns("example.com", host: "notexample.com"))
        XCTAssertFalse(Browser.siteOwns("ample.com", host: "example.com"))
        XCTAssertFalse(Browser.siteOwns("other.org", host: "example.com"))
        XCTAssertFalse(Browser.siteOwns("", host: "example.com"))
    }

    // MARK: - clearing, in a store of the test's own

    func testClearsOnlyThatSitesCookies() async throws {
        let store = WKWebsiteDataStore.nonPersistent()
        let jar = store.httpCookieStore
        for (name, domain) in [("shop", "shop.example.com"), ("all", ".example.com"), ("kept", "other.org")] {
            let cookie = try XCTUnwrap(HTTPCookie(properties: [
                .name: name, .value: "1", .domain: domain, .path: "/",
                .expires: Date().addingTimeInterval(3600),
            ]))
            await jar.setCookie(cookie)
        }
        let before = await jar.allCookies().map(\.name).sorted()
        XCTAssertEqual(before, ["all", "kept", "shop"])

        await Browser.clearSite("shop.example.com", in: store)

        let after = await jar.allCookies().map(\.name)
        XCTAssertEqual(after, ["kept"], "only example.com's cookies, every host of it, go")
    }

    func testClearsThatSitesStorage() async throws {
        let store = WKWebsiteDataStore.nonPersistent()
        for site in ["https://shop.example.com/", "https://other.org/"] {
            try await write(localStorageOf: site, in: store)
        }
        let types: Set<String> = [WKWebsiteDataTypeLocalStorage]
        let before = await store.dataRecords(ofTypes: types).map(\.displayName).sorted()
        XCTAssertEqual(before, ["example.com", "other.org"])

        await Browser.clearSite("shop.example.com", in: store)

        let after = await store.dataRecords(ofTypes: types).map(\.displayName)
        XCTAssertEqual(after, ["other.org"])
    }

    /// A page of the site, from a string, that keeps something in its
    /// localStorage: nothing goes to the network.
    private func write(localStorageOf site: String, in store: WKWebsiteDataStore) async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 100, height: 100), configuration: configuration)
        views.append(view)
        view.loadHTMLString("<p>hi</p>", baseURL: URL(string: site))
        for _ in 0..<100 where view.isLoading || view.url == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        _ = try await view.evaluateJavaScript("localStorage.setItem('kept', 'yes'); localStorage.getItem('kept')")
    }

    // MARK: - the card, drawn

    /// The site card for a page of shop.example.com, light and dark.
    /// LUN_PICTURES keeps the pictures.
    func testTheCardDrawn() async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.welcoming = false
        let tab = try XCTUnwrap(browser.tabs.last)
        tab.restore(url: try XCTUnwrap(URL(string: "https://shop.example.com/")), title: "Shop")
        browser.select(tab)
        for dark in [false, true] {
            let card = SiteCard(browser: browser, tab: tab) {}
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            try await draw(card, size: CGSize(width: 360, height: 520), name: "site-card", dark: dark)
        }
    }

    private func draw<V: View>(_ view: V, size: CGSize, name: String, dark: Bool) async throws {
        let root = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Palette.frame))
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = root
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(500))
        root.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        root.cacheDisplay(in: root.bounds, to: rep)
        guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }
}
