import AppKit
import WebKit
import XCTest
@testable import Search

/// Open in Another Browser (OtherBrowsers.swift).
@MainActor
final class OtherBrowsersTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func app(_ name: String, _ id: String) -> OtherBrowsers.App {
        .init(id: id, name: name, path: URL(fileURLWithPath: "/Applications/\(name).app"))
    }

    func testPrivateOrNonWebAddressesNeverLookUpApps() {
        let tab = Tab()
        let url = URL(string: "https://site.example/")
        func unexpected() -> [OtherBrowsers.App] { XCTFail("No browser lookup expected"); return [] }
        XCTAssertNil(OtherBrowsers(url, from: nil, installed: unexpected))
        XCTAssertNil(OtherBrowsers(url, from: Tab(shy: true), installed: unexpected))
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        XCTAssertNil(OtherBrowsers(url, from: Tab(configuration: config), installed: unexpected))
        for address in ["about:blank", "lun://settings", "file:///test.html", "javascript:void(0)",
                        "https:///noHost", "https://name:password@site.example", "http://name@site.example"] {
            XCTAssertNil(OtherBrowsers(URL(string: address), from: tab, installed: unexpected), address)
        }
    }

    func testOnlyOtherAppsOnceEachAndTheChosenOneGetsTheAddress() throws {
        _ = NSApplication.shared
        let tab = Tab()
        let url = try XCTUnwrap(URL(string: "http://site.example:8080/a%20b?x=1#c"))
        let ours = [app("Lun", "com.lunbrowser.lun"), app("Lun Dev", "com.lunbrowser.lun.dev")]
        let safari = app("Safari", "com.apple.Safari")
        let firefox = app("Firefox", "org.mozilla.firefox")
        XCTAssertNil(OtherBrowsers(url, from: tab) { ours }, "no other browser: no line at all")
        let options = try XCTUnwrap(OtherBrowsers(url, from: tab) {
            [safari] + ours + [firefox, app("Safari Copy", safari.id)]
        })
        XCTAssertEqual(options.url, url)
        let menu = try XCTUnwrap(options.linkItem.submenu)
        XCTAssertEqual(menu.items.map(\.title), ["Firefox", "Safari"])
        let before = Browser.handedOff
        defer { Browser.handedOff = before }
        menu.performActionForItem(at: 0)
        XCTAssertEqual(Browser.handedOff, before + ["browser: org.mozilla.firefox \(url.absoluteString)"])
    }

    /// Safari is on every Mac, so there is one once macOS has answered.
    private func askTheMac() async throws {
        for _ in 0..<100 where InstalledBrowsers.shared.current.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
        }
        try XCTSkipIf(InstalledBrowsers.shared.apps.isEmpty, "no browser known to this Mac")
    }

    func testTheAnswerIsKept() async throws {
        try await askTheMac()
        let start = CACurrentMediaTime()
        for _ in 0..<1000 { _ = InstalledBrowsers.shared.current }
        XCTAssertLessThan(CACurrentMediaTime() - start, 0.05, "no menu waits for macOS")
    }

    func testALinksMenuHasItOnlyForTheLinkOfThisPress() async throws {
        _ = NSApplication.shared
        try await askTheMac()
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let tab = browser.benchOpen(try XCTUnwrap(URL(string: "about:blank")))
        let link = try XCTUnwrap(URL(string: "https://site.example/target"))
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                     windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        func titles() -> [String] {
            let menu = NSMenu()
            let open = NSMenuItem()
            open.identifier = NSUserInterfaceItemIdentifier("WKMenuItemIdentifierOpenLinkInNewWindow")
            menu.addItem(open)
            tab.web.willOpenMenu(menu, with: event)
            return menu.items.map(\.title)
        }
        let title = "Open Link in Another Browser"
        let there = OtherBrowsers(link, from: tab) != nil
        XCTAssertFalse(titles().contains(title), "nothing pressed")
        tab.web.pressedLink = (link, Date(timeIntervalSinceNow: -5))
        XCTAssertFalse(titles().contains(title), "an old press")
        tab.web.pressedLink = (link, Date())
        let now = titles()
        XCTAssertEqual(now.contains(title), there)
        if there, let at = now.firstIndex(of: title) {
            XCTAssertEqual(now[at - 1], "Open Link in Private Window")
        }
        XCTAssertFalse(titles().contains(title), "used up by the menu it was for")
    }

    func testABookmarksMenuNamesThem() async throws {
        try await askTheMac()
        for privately in [false, true] {
            let browser = Browser(record: WindowRecord(), privately: privately)
            defer { browser.closeAll() }
            let url = try XCTUnwrap(URL(string: "https://site.example/"))
            let there = OtherBrowsers(url, from: browser.active) != nil
            if privately { XCTAssertFalse(there) }
            XCTAssertEqual(OtherBrowsers.entries(url, in: browser).count, there ? 1 : 0)
        }
    }
}
