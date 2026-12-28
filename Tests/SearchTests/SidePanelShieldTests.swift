import AppKit
import WebKit
import XCTest
@testable import Search

/// The website in the side panel is spared ads as a tab is (#1686): Shield's
/// list, off where it is paused for the site, and YouTube's ad scripts.
@MainActor
final class SidePanelShieldTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    func testWebsitePanelHasShieldAndItsPausePerSite() async throws {
        await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
            Shield.shared.whenReady { ready.resume() }
        }
        let shield = Shield.shared
        guard !shield.lists.isEmpty else { throw XCTSkip("Shield's list didn't compile: \(shield.trouble ?? "")") }
        let host = "example.invalid"
        let was = shield.enabled
        let paused = shield.isPaused(on: host)
        let browser = Browser(record: WindowRecord())
        Browsers.register(browser)
        let pages = SidePanelPages.shared
        defer {
            pages.drop(in: browser)
            Browsers.discard(browser)
            shield.enabled = was
            shield.pause(host, paused)
        }
        shield.enabled = true
        shield.pause(host, false)

        pages.loadSite(try XCTUnwrap(URL(string: "about:blank")), space: browser.spaceID, in: browser)
        let web = try XCTUnwrap(pages.site(in: browser))
        var display = try await markerDisplay(web, host: host)
        XCTAssertEqual(display, "none", "the panel's page has Shield's list")

        shield.pause(host, true)
        display = try await markerDisplay(web, host: host)
        XCTAssertEqual(display, "block", "off for the site it is paused on, from its next page")

        shield.pause(host, false)
        display = try await markerDisplay(web, host: host)
        XCTAssertEqual(display, "none")

        let youtube = try XCTUnwrap(URL(string: "https://www.youtube.com/"))
        SidePanelPages.dress(web, for: youtube)
        let scripts = web.configuration.userContentController.userScripts
        for script in YouTubeAds.scripts(for: SiteStyles.host(of: youtube)) {
            XCTAssertTrue(scripts.contains { $0 === script }, "YouTube's ad scripts, as in a tab")
        }
    }

    private func markerDisplay(_ web: WKWebView, host: String) async throws -> String? {
        let token = UUID().uuidString
        web.loadHTMLString("<body data-token='\(token)'><div id='marker' class='adsbygoogle'>marker</div></body>",
                           baseURL: URL(string: "https://\(host)/"))
        for _ in 0..<500 {
            if let display = try? await web.evaluateJavaScript("document.body?.dataset.token === '\(token)' && getComputedStyle(document.getElementById('marker')).display") as? String {
                return display
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        return nil
    }
}
