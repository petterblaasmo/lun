import Foundation
import WebKit
import XCTest
@testable import Search

/// Superhuman Mail asks for Chrome by name and by Chrome's own functions
/// before it loads (#707): there, and only there, it is told so.
@MainActor
final class ChromeOnlySitesTests: XCTestCase {
    func testOnlySuperhumanOverHTTPS() {
        XCTAssertTrue(ChromeOnlySites.applies(URL(string: "https://mail.superhuman.com/")))
        XCTAssertTrue(ChromeOnlySites.applies(URL(string: "https://MAIL.superhuman.com/~login")))
        XCTAssertFalse(ChromeOnlySites.applies(URL(string: "http://mail.superhuman.com/")))
        XCTAssertFalse(ChromeOnlySites.applies(URL(string: "https://superhuman.com/")))
        XCTAssertFalse(ChromeOnlySites.applies(URL(string: "https://accounts.google.com/")))
        XCTAssertFalse(ChromeOnlySites.applies(nil))
    }

    private func page(at address: String) async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.applicationNameForUserAgent = Web.userAgentName
        config.userContentController.addUserScript(WKUserScript(
            source: ChromeOnlySites.page, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200), configuration: config)
        let mark = UUID().uuidString
        web.loadHTMLString("<!doctype html><p>page</p><script>window.ready = '\(mark)'</script>", baseURL: URL(string: address))
        for _ in 0..<200 {
            if (try? await web.evaluateJavaScript("window.ready")) as? String == mark { return web }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("the page didn't load")
        return web
    }

    /// Superhuman's own test, with the chrome.runtime its extension's
    /// listing gives the page (ExtensionExternal) stood in for.
    private static let superhumanSeesChrome = """
        (function () {
          var m = navigator.appVersion.match(/Chrome\\/([0-9]+)/);
          var chromeVersion = m ? parseInt(m[1], 10) : NaN;
          return !!(window.webkitRequestFileSystem && window.chrome) && chromeVersion >= 114;
        })()
        """

    func testSuperhumanSeesChromeWithItsExtension() async throws {
        let web = try await page(at: "https://mail.superhuman.com/")
        _ = try await web.evaluateJavaScript("window.chrome = { runtime: {} }; 1")
        let sees = try await web.evaluateJavaScript(Self.superhumanSeesChrome) as? Bool
        XCTAssertEqual(sees, true)
        let ua = try await web.evaluateJavaScript("navigator.userAgent") as? String
        XCTAssertTrue(ua?.contains(" Chrome/\(Crx.chromeVersion) Safari/537.36") == true, ua ?? "")
        XCTAssertFalse(ua?.contains("Version/") == true, "no Safari version beside Chrome's")
        let failed = try await web.callAsyncJavaScript("""
            return await new Promise((resolve) => webkitRequestFileSystem(0, 0, () => resolve('opened'), (e) => resolve(e.name)));
            """, contentWorld: .page) as? String
        XCTAssertEqual(failed, "NotSupportedError", "called, it fails as Chrome's does with the old file system off")
    }

    func testWithoutItsExtensionNothingChangesForSuperhuman() async throws {
        let web = try await page(at: "https://mail.superhuman.com/")
        let sees = try await web.evaluateJavaScript(Self.superhumanSeesChrome) as? Bool
        XCTAssertEqual(sees, false, "no window.chrome without the extension: Superhuman offers its app as before")
    }

    /// A sign-in the tab reaches without being armed again, such as
    /// Google's, still sees Lun.
    func testAnotherSiteIsLeftAlone() async throws {
        let web = try await page(at: "https://accounts.google.com/")
        let ua = try await web.evaluateJavaScript("navigator.userAgent") as? String
        XCTAssertFalse(ua?.contains("Chrome/") == true, ua ?? "")
        let kind = try await web.evaluateJavaScript("typeof window.webkitRequestFileSystem") as? String
        XCTAssertEqual(kind, "undefined")
    }
}
