import AppKit
import Foundation
import WebKit
import XCTest
@testable import Search

/// A web address stays in Search: WebKit is told to load it without first
/// trying it as an app link, which a Safari "Add to Dock" web app claims for
/// its site (#1140). A link to another app's own scheme still goes to it.
@MainActor
final class AppLinkTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// WebKit's `_WKNavigationActionPolicyAllowWithoutTryingAppLink`.
    private let withoutAppLink = WKNavigationActionPolicy.allow.rawValue + 2

    func testAWebAddressAllowedIsLoadedWithoutTryingItsApp() {
        XCTAssertEqual(Browser.staying(.allow, to: URL(string: "https://example.com/x")).rawValue, withoutAppLink)
        XCTAssertEqual(Browser.staying(.allow, to: URL(string: "HTTP://example.com")).rawValue, withoutAppLink)
    }

    func testEverythingElseIsAnsweredAsBefore() {
        XCTAssertEqual(Browser.staying(.cancel, to: URL(string: "https://example.com")), .cancel)
        XCTAssertEqual(Browser.staying(.download, to: URL(string: "https://example.com/a.zip")), .download)
        XCTAssertEqual(Browser.staying(.allow, to: URL(string: "about:blank")), .allow)
        XCTAssertEqual(Browser.staying(.allow, to: URL(string: "data:text/html,x")), .allow)
        XCTAssertEqual(Browser.staying(.allow, to: nil), .allow)
    }

    /// Through the window's own answer, on a real page: the page is loaded
    /// with the app-link-free answer and arrives; a link to another app's
    /// scheme is still cancelled here and handed to that app.
    func testThePageStaysAndAnAppLinkStillGoesToItsApp() async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        let server = try LocalPageServer(["/page": .init(type: "text/html", body: "<title>Page</title>")])
        let saved = Browser.handedOff
        Browser.handedOff = []
        defer {
            Browser.handedOff = saved
            server.stop()
            browser.closeAll()
        }
        let spy = Spy(browser)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        web.navigationDelegate = spy

        web.load(URLRequest(url: server.url("/page")))
        try await until { spy.finished }
        XCTAssertEqual(spy.answers.first?.url?.path, "/page")
        XCTAssertEqual(spy.answers.first?.policy.rawValue, withoutAppLink, "a web page is loaded without trying its app")
        XCTAssertEqual(web.url?.path, "/page")

        _ = try? await web.evaluateJavaScript("location.href = 'zoommtg://zoom.us/join?confno=1'")
        try await until { spy.answers.contains { $0.url?.scheme == "zoommtg" } }
        XCTAssertEqual(spy.answers.last?.policy, .cancel, "another app's link isn't loaded here")
        XCTAssertTrue(Browser.handedOff.contains { $0.hasPrefix("zoommtg:") }, "and is handed to its app: \(Browser.handedOff)")
    }

    private func until(_ done: () -> Bool, timeout: TimeInterval = 5) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !done() {
            guard Date() < deadline else { return XCTFail("timed out") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Passes each question to the window and notes its answer.
    private final class Spy: NSObject, WKNavigationDelegate {
        let browser: Browser
        var answers: [(url: URL?, policy: WKNavigationActionPolicy)] = []
        var finished = false

        init(_ browser: Browser) { self.browser = browser }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences,
                     decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
            let url = action.request.url
            browser.webView(webView, decidePolicyFor: action, preferences: preferences) { [weak self] policy, preferences in
                self?.answers.append((url, policy))
                decisionHandler(policy, preferences)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            finished = true
        }
    }
}
