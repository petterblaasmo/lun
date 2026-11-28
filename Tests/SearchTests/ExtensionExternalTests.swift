import Foundation
import WebKit
import XCTest
@testable import Search

/// A page an extension lists gets chrome.runtime (ExtensionExternal), a
/// page that was up before the extension too (#288).
@MainActor
final class ExtensionExternalTests: XCTestCase {
    private let first = String(repeating: "a", count: 32)
    private let elsewhere = String(repeating: "b", count: 32)
    private let second = String(repeating: "c", count: 32)

    func testOnlyPatternsChromeWouldTake() {
        let manifest: [String: Any] = ["externally_connectable": ["matches": [
            "https://claude.ai/*", "*://*/*", "https://*.com/*", "https://www.google.com/*", "https://claude.ai/*", "ftp://a.example/*",
        ]]]
        XCTAssertEqual(ExtensionExternal.patterns(in: manifest), ["https://claude.ai/*"])
        XCTAssertEqual(ExtensionExternal.patterns(in: ["name": "none"]), [])
        XCTAssertNil(ExtensionExternal.matcher(for: [:]), "nothing listed, nothing for any page")
    }

    /// A page with WebKit's `browser.runtime` stood in for (a plain web view
    /// has no extensions), which answers with the id it was asked for, and
    /// a listener of the page's own for what is said to Search's script.
    private func page(_ html: String = "", at address: String = "https://listed.example/a") async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(source: """
            window.browser = { runtime: {
              sendMessage: (id) => Promise.resolve({ to: id }),
              connect: (id) => ({ to: id }),
            } };
            """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200), configuration: config)
        try await load(web, html, at: address)
        return web
    }

    private func load(_ web: WKWebView, _ html: String = "", at address: String = "https://listed.example/a") async throws {
        // Told apart from the document before it, which is still up at first.
        let mark = UUID().uuidString
        web.loadHTMLString("""
            <!doctype html><script>
            window.heard = [];
            for (const name of ["search-external", "search-external-ask"]) addEventListener(name, (e) => { heard.push(String(e.detail)); }, true);
            \(html)
            </script><p>page</p><script>window.ready = "\(mark)"</script>
            """, baseURL: URL(string: address))
        for _ in 0..<200 {
            if (try? await web.evaluateJavaScript("window.ready")) as? String == mark { return }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("the page didn't load")
    }

    private func read(_ web: WKWebView, _ js: String) async throws -> String? {
        try await web.evaluateJavaScript(js) as? String
    }

    /// What a message to `id` comes to, in the page: who answered, or why not.
    private func ask(_ web: WKWebView, _ id: String) async throws -> String? {
        try await web.callAsyncJavaScript(
            "try { return (await chrome.runtime.sendMessage(id, 'hi')).to } catch (e) { return String(e && e.message || e) }",
            arguments: ["id": id], contentWorld: .page) as? String
    }

    /// The page was up, with nothing listed, when its extension arrived:
    /// it gets what a page loaded afterwards gets, without a reload.
    func testAPageUpBeforeItsExtensionIsGivenChromeRuntime() async throws {
        let web = try await page()
        let before = try await read(web, "typeof window.chrome")
        XCTAssertEqual(before, "undefined")
        let matcher = try XCTUnwrap(ExtensionExternal.matcher(for: [first: ["https://listed.example/*"], elsewhere: ["https://other.example/*"]]))
        ExtensionExternal.give(matcher, to: web, web.configuration.userContentController)
        let made = try await read(web, "typeof chrome.runtime.sendMessage + ' ' + typeof chrome.runtime.connect")
        XCTAssertEqual(made, "function function")
        let reached = try await ask(web, first)
        XCTAssertEqual(reached, first, "the extension that lists it is reached")
        let refused = try await ask(web, elsewhere)
        XCTAssertEqual(refused, "Could not establish connection. Receiving end does not exist.", "one that lists another site isn't")
        // A page running its own scripts by then can overhear what is said:
        // the id that lists it, and no other, nor any pattern.
        let heard = try await read(web, "heard.join('|')")
        XCTAssertEqual(heard, "undefined|" + first, "its own asking, then only the id that lists it")

        // Another extension that lists it arrives: the same chrome reaches both.
        let later = try XCTUnwrap(ExtensionExternal.matcher(for: [second: ["*://listed.example/a*"]]))
        ExtensionExternal.give(later, to: web, web.configuration.userContentController)
        let both = [try await ask(web, first), try await ask(web, second)]
        XCTAssertEqual(both, [first, second])

        // The document after, while the tab hasn't been armed again: there
        // from the start, and the page's listeners hear nothing.
        try await load(web)
        let next = [try await ask(web, first), try await ask(web, second), try await ask(web, elsewhere)]
        XCTAssertEqual(next, [first, second, "Could not establish connection. Receiving end does not exist."])
        let quiet = try await read(web, "heard.join('|')")
        XCTAssertEqual(quiet, "", "said before any script of the page's could listen")
    }

    /// WebKit runs a document's scripts world by world, in an order it
    /// doesn't promise: whichever of the two is first, the page is told.
    func testEitherScriptFirst() async throws {
        let matcher = try XCTUnwrap(ExtensionExternal.matcher(for: [first: ["https://listed.example/*"]]))
        for pageFirst in [true, false] {
            let web = try await page()
            let scripts: [(String, WKContentWorld)] = [(ExtensionExternal.page, .page), (matcher, Web.world)]
            for (source, world) in pageFirst ? scripts : scripts.reversed() {
                _ = try? await web.evaluateJavaScript(source + "; 1", in: nil, contentWorld: world)
            }
            let reached = try await ask(web, first)
            XCTAssertEqual(reached, first, pageFirst ? "the page's script first" : "the matcher first")
        }
    }

    func testAPageNobodyListsGetsNoChrome() async throws {
        let web = try await page(at: "https://unlisted.example/")
        let matcher = try XCTUnwrap(ExtensionExternal.matcher(for: [first: ["https://listed.example/*"]]))
        ExtensionExternal.give(matcher, to: web, web.configuration.userContentController)
        let made = try await read(web, "typeof window.chrome")
        XCTAssertEqual(made, "undefined")
        let heard = try await read(web, "heard.join('|')")
        XCTAssertEqual(heard, "undefined", "and is told nothing: only its own script's asking")
    }

    func testAPagesOwnChromeIsLeftAlone() async throws {
        let web = try await page("window.chrome = { mine: true };")
        let matcher = try XCTUnwrap(ExtensionExternal.matcher(for: [first: ["https://listed.example/*"]]))
        ExtensionExternal.give(matcher, to: web, web.configuration.userContentController)
        let kept = try await read(web, "String(chrome.mine) + ' ' + typeof chrome.runtime")
        XCTAssertEqual(kept, "true undefined")
    }
}
