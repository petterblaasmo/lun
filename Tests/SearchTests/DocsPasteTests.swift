import Foundation
import WebKit
import XCTest
@testable import Search

/// Google Docs turns on "Paste without formatting", and with it "Paste from
/// Markdown", only for Chrome or Firefox by name (#1181): in a document's
/// editor, and only there, it is told Chrome.
@MainActor
final class DocsPasteTests: XCTestCase {
    func testOnlyADocumentsEditor() {
        XCTAssertTrue(DocsPaste.applies(URL(string: "https://docs.google.com/document/d/abc123/edit")))
        XCTAssertTrue(DocsPaste.applies(URL(string: "https://DOCS.google.com/document/d/abc123/edit?tab=t.0")))
        XCTAssertTrue(DocsPaste.applies(URL(string: "https://docs.google.com/document/u/1/d/abc123/edit")))
        XCTAssertFalse(DocsPaste.applies(URL(string: "http://docs.google.com/document/d/abc123/edit")))
        XCTAssertFalse(DocsPaste.applies(URL(string: "https://docs.google.com/document/u/0/")))
        XCTAssertFalse(DocsPaste.applies(URL(string: "https://docs.google.com/document/create")))
        XCTAssertFalse(DocsPaste.applies(URL(string: "https://docs.google.com/spreadsheets/d/abc123/edit")))
        XCTAssertFalse(DocsPaste.applies(URL(string: "https://accounts.google.com/")))
        XCTAssertFalse(DocsPaste.applies(nil))
    }

    private func userAgent(at address: String) async throws -> (ua: String, appVersion: String, chrome: String) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.applicationNameForUserAgent = Web.userAgentName
        config.userContentController.addUserScript(WKUserScript(
            source: DocsPaste.page, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200), configuration: config)
        let mark = UUID().uuidString
        web.loadHTMLString("<!doctype html><p>page</p><script>window.ready = '\(mark)'</script>", baseURL: URL(string: address))
        for _ in 0..<200 {
            if (try? await web.evaluateJavaScript("window.ready")) as? String == mark { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let ua = try await web.evaluateJavaScript("navigator.userAgent") as? String ?? ""
        let appVersion = try await web.evaluateJavaScript("navigator.appVersion") as? String ?? ""
        let chrome = try await web.evaluateJavaScript("typeof window.chrome") as? String ?? ""
        return (ua, appVersion, chrome)
    }

    func testADocumentSeesChromesNameAndNothingElse() async throws {
        let seen = try await userAgent(at: "https://docs.google.com/document/d/abc123/edit")
        XCTAssertTrue(seen.ua.contains(" Chrome/\(Crx.chromeVersion) Safari/537.36"), seen.ua)
        XCTAssertTrue(seen.ua.contains("Macintosh") && seen.ua.contains("AppleWebKit"), seen.ua)
        XCTAssertFalse(seen.ua.contains("Version/"), "no Safari version beside Chrome's")
        XCTAssertTrue(seen.appVersion.contains("Chrome/"), seen.appVersion)
        XCTAssertEqual(seen.chrome, "undefined", "the name only: no window.chrome")
    }

    /// The Docs home, Sheets and the sign-in still see Lun.
    func testOtherGooglePagesAreLeftAlone() async throws {
        for address in ["https://docs.google.com/document/u/0/", "https://docs.google.com/spreadsheets/d/abc123/edit",
                        "https://accounts.google.com/"] {
            let seen = try await userAgent(at: address)
            XCTAssertFalse(seen.ua.contains("Chrome/"), "\(address): \(seen.ua)")
        }
    }
}
