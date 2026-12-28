import AppKit
import WebKit
import XCTest
@testable import Search

/// The Return that picks a word in an input method (Zhuyin, Pinyin, Kana)
/// tells a page it is composing, as Chrome's does: WebKit gives it `key`
/// "Enter" with `isComposing` false and only `keyCode` 229 to know it by.
/// Any other key answers as before. A page in a plain web view, off every
/// screen.
@MainActor
final class CompositionReturnTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var holding: [AnyObject] = []

    /// A tab's page has the script in every frame, in the page's own world.
    func testATabGivesEveryFrameTheScript() throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let controller = WKUserContentController()
        config.userContentController = controller
        let tab = Tab(bench: true, configuration: config)
        defer { tab.close() }
        _ = tab.web
        tab.arm(hiding: "")
        // By a word of it: the script may go in without its indentation.
        let script = try XCTUnwrap(controller.userScripts.first { $0.source.contains("'isComposing'") })
        XCTAssertFalse(script.isForMainFrameOnly)
        XCTAssertEqual(script.injectionTime, .atDocumentStart)
    }

    func testOnlyTheWordsReturnIsMarked() async throws {
        let web = try await page()
        // A comment box as Threads' is: Return with isComposing false sends.
        _ = try await call(web, """
            window.heard = []; window.sent = 0;
            var box = document.getElementById('box');
            box.addEventListener('keydown', function (e) {
              heard.push(e.key + (e.isComposing ? ' composing' : ''));
              if (e.key === 'Enter' && !e.isComposing) window.sent++;
            });
            window.press = function (key, code, composing) {
              var e = new KeyboardEvent('keydown', { key: key, keyCode: code, which: code, bubbles: true, cancelable: true, isComposing: !!composing });
              box.dispatchEvent(e);
              return e.defaultPrevented;
            };
            return true;
            """)

        // The word's Return: the input method used it (keyCode 229).
        let prevented = try await call(web, "return press('Enter', 229);") as? Bool
        XCTAssertEqual(prevented, false, "nothing is prevented")
        let first = try await call(web, "return sent + ' ' + heard.join();") as? String
        XCTAssertEqual(first, "0 Enter composing", "the page hears it, and knows it for the word's")

        // The one after it is the page's, however soon.
        _ = try await call(web, "press('Enter', 13); return true;")
        let sent = try await call(web, "return sent;") as? Int
        XCTAssertEqual(sent, 1, "a plain Return sends")

        // The first letter of a word has keyCode 229 too, and isn't
        // composing yet in Chrome either; one inside it says so itself.
        _ = try await call(web, "heard = []; press('n', 229); press('i', 229, true); press('a', 65); return true;")
        let letters = try await call(web, "return heard.join();") as? String
        XCTAssertEqual(letters, "n,i composing,a")
    }

    private func page() async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(
            WKUserScript(source: CompositionReturn.script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
        let loaded = Loaded()
        holding += [loaded, web]
        web.navigationDelegate = loaded
        web.loadHTMLString("<!doctype html><meta charset=utf-8><body><div id=box contenteditable></div></body>",
                           baseURL: URL(string: "https://comments.example/"))
        try await loaded.wait()
        return web
    }

    private func call(_ web: WKWebView, _ body: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript(body, arguments: [:], in: nil, in: .page) { (result: Result<Any, Error>) in
                continuation.resume(with: result.map { $0 is NSNull ? nil : $0 })
            }
        }
    }

    private final class Loaded: NSObject, WKNavigationDelegate {
        private var continuation: CheckedContinuation<Void, Error>?
        private var done = false

        func wait() async throws {
            if done { return }
            try await withCheckedThrowingContinuation { self.continuation = $0 }
        }

        private func finish(_ result: Result<Void, Error>) {
            done = true
            continuation?.resume(with: result)
            continuation = nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(.success(())) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
    }
}
