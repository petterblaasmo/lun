import AppKit
import WebKit
import XCTest
@testable import Search

/// Tell sites not to sell or share your data reaches the website already up
/// in the side panel from its next load, as it does a tab: it kept what the
/// switch said as the panel was made (upstream Search #2666).
@MainActor
final class SitePanelPrivacySignalTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
            Shield.shared.whenReady { ready.resume() }
        }
    }

    func testOpenPanelFollowsTheSwitchOnItsNextLoad() async throws {
        try XCTSkipUnless(PrivacySignal.possible, "WebKit does not support Global Privacy Control")
        let browser = Browser(record: WindowRecord())
        let panels = SidePanelPages.shared
        let wasOn = browser.prefs.sendsPrivacySignal
        defer {
            panels.drop(in: browser)
            browser.closeAll()
            browser.prefs.sendsPrivacySignal = wasOn
        }
        // The answer of each document is its own path's: a frame's too.
        var pages: [String: LocalPageServer.Page] = [:]
        for path in ["/on", "/off", "/moved-to"] {
            pages[path] = .init(type: "text/html", body: "<!doctype html><iframe src='\(path)/frame'></iframe>",
                                headers: ["Cache-Control": "no-store"])
            pages[path + "/frame"] = .init(type: "text/html", body: "<!doctype html><p>Frame</p>",
                                           headers: ["Cache-Control": "no-store"])
        }
        pages["/moved"] = .init(status: "302 Found", type: "text/html", body: "", headers: ["Location": "/moved-to"])
        let server = try LocalPageServer(pages)
        defer { server.stop() }

        browser.prefs.sendsPrivacySignal = true
        panels.loadSite(server.url("/on"), space: browser.spaceID, in: browser)
        let panel = try XCTUnwrap(panels.site(in: browser))
        try await check(panel, server, at: "/on", sends: true)

        // The page up keeps what it was asked for with; the next doesn't.
        browser.prefs.sendsPrivacySignal = false
        let still = try await panel.evaluateJavaScript("navigator.globalPrivacyControl")
        XCTAssertEqual(still as? Bool, true)
        panel.load(URLRequest(url: server.url("/off")))
        try await check(panel, server, at: "/off", sends: false)

        browser.prefs.sendsPrivacySignal = true
        panel.load(URLRequest(url: server.url("/moved")))
        try await check(panel, server, at: "/moved-to", sends: true)
        XCTAssertEqual(server.header("Sec-GPC", of: "/moved"), "1")
        XCTAssertTrue(panels.site(in: browser) === panel, "the same page all along")
    }

    private func check(_ web: WKWebView, _ server: LocalPageServer, at path: String, sends: Bool) async throws {
        for _ in 0..<600 {
            if web.url == server.url(path), !web.isLoading, server.requests.contains(path + "/frame") {
                let main = try await web.evaluateJavaScript("navigator.globalPrivacyControl")
                let frame = try await web.evaluateJavaScript("frames[0].navigator.globalPrivacyControl")
                XCTAssertEqual(main as? Bool, sends, "\(path) document")
                XCTAssertEqual(frame as? Bool, sends, "\(path) frame")
                for asked in [path, path + "/frame"] {
                    XCTAssertEqual(server.header("Sec-GPC", of: asked), sends ? "1" : nil, asked)
                }
                return
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("The panel did not finish loading \(path)")
    }
}
