import WebKit
import XCTest
@testable import Search

/// A script for some hosts only (`Armed.script`'s `on`), YouTube's for one:
/// a frame from anywhere else is never given it.
@MainActor
final class ArmedHostsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// Runs wherever it is put, and says so.
    private static let mark = "window.__given = (window.__given || 0) + 1;"

    private func script(on hosts: [String]) -> WKUserScript {
        Armed.script(Self.mark, .atDocumentStart, mainFrameOnly: false, in: .page, on: hosts)
    }

    /// Whether the page at `address`, and the frame it writes itself, got it.
    private func given(_ script: WKUserScript, at address: String) async throws -> (page: Bool, written: Bool) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(script)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
        web.loadHTMLString("<!doctype html><title>there</title><iframe srcdoc='<p>written'></iframe>", baseURL: URL(string: address))
        for _ in 0..<500 {
            if try await web.evaluateJavaScript("document.title === 'there' && document.readyState === 'complete'") as? Bool == true { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let host = try await web.evaluateJavaScript("location.hostname") as? String
        XCTAssertEqual(host, URL(string: address)?.host())
        let page = try await web.evaluateJavaScript("window.__given === 1") as? Bool
        let written = try await web.evaluateJavaScript("frames[0].__given === 1") as? Bool
        return (try XCTUnwrap(page), try XCTUnwrap(written))
    }

    func testOnlyItsHostsAreGivenIt() async throws {
        try XCTSkipUnless(Armed.canMatch, "this WebKit can't be told; every frame gets the script, as before")
        let hosts = ["www.tube.example", "127.0.0.1"]
        for address in ["https://www.tube.example/watch?v=1", "http://www.tube.example/", "http://127.0.0.1:8123/watch"] {
            let got = try await given(script(on: hosts), at: address)
            XCTAssertTrue(got.page, address)
            // Its own look at location.hostname turned it away there before.
            XCTAssertFalse(got.written, address)
        }
        for address in ["https://example.com/", "https://tube.example/", "https://a.www.tube.example/",
                        "https://example.com/?www.tube.example", "http://localhost:8123/watch"] {
            let got = try await given(script(on: hosts), at: address)
            XCTAssertFalse(got.page, address)
            XCTAssertFalse(got.written, address)
        }
        // With no hosts, every frame, a written one too.
        let got = try await given(script(on: []), at: "https://example.com/")
        XCTAssertTrue(got.page && got.written)
    }

    func testItIsAScriptLikeAnyOtherAndMadeOnce() throws {
        let made = script(on: ["www.tube.example"])
        XCTAssertTrue(made === script(on: ["www.tube.example"]), "made again, every script is sent to the page's process again")
        XCTAssertFalse(made === script(on: ["www.tube.example", "tube.example"]))
        XCTAssertEqual(made.source, Self.mark)
        XCTAssertEqual(made.injectionTime, .atDocumentStart)
        XCTAssertFalse(made.isForMainFrameOnly)
        let late = Armed.script(Self.mark, .atDocumentEnd, mainFrameOnly: true, in: Web.world, on: ["www.tube.example"])
        XCTAssertEqual(late.injectionTime, .atDocumentEnd)
        XCTAssertTrue(late.isForMainFrameOnly)
    }

    /// YouTube's own two: nothing runs on another site, and on YouTube the
    /// page's JSON.parse is the script's.
    func testYouTubesScriptsRunOnYouTubeAlone() async throws {
        let shield = Shield.shared
        let was = (shield.enabled, shield.isPaused(on: "youtube.com"))
        defer { shield.enabled = was.0; shield.pause("youtube.com", was.1) }
        shield.enabled = true
        shield.pause("youtube.com", false)
        let first = YouTubeAds.scripts(for: "example.com"), second = YouTubeAds.scripts(for: "example.com")
        XCTAssertTrue(first.elementsEqual(second, by: ===))
        for (address, patched) in [("https://www.youtube.com/watch?v=1", true), ("https://www.youtube-nocookie.com/embed/1", true),
                                   ("https://example.com/", false), ("https://accounts.youtube.com/", false)] {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            first.forEach(configuration.userContentController.addUserScript)
            let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
            web.loadHTMLString("<!doctype html><title>there</title><p>page", baseURL: URL(string: address))
            for _ in 0..<500 {
                if try await web.evaluateJavaScript("document.title === 'there' && document.readyState === 'complete'") as? Bool == true { break }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            let own = try await web.evaluateJavaScript("/\\[native code\\]/.test(Function.prototype.toString.call(JSON.parse))") as? Bool
            XCTAssertEqual(own, !patched, address)
        }
    }
}
