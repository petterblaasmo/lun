import Foundation
import WebKit
import XCTest
@testable import Search

/// What an extension's own script refused by a page's policy may be
/// (ExtensionPageScript): which path, for which page, and what runs.
@available(macOS 15.4, *)
final class ExtensionPageScriptTests: XCTestCase {
    private let page = URL(string: "https://www.youtube.com/watch?v=1")!
    private let manifest: [String: Any] = [
        "web_accessible_resources": [
            ["resources": ["page.js", "scripts/*.js"], "matches": ["https://www.youtube.com/*"]],
            ["resources": ["other.js"], "matches": ["https://example.com/*"]],
        ],
        "content_scripts": [["matches": ["https://www.youtube.com/*"], "exclude_matches": ["https://www.youtube.com/embed/*"], "js": ["c.js"]]],
    ]

    func testPathsAreDecodedAndPlain() {
        XCTAssertEqual(ExtensionPageScript.normalized("/page.js"), "page.js")
        XCTAssertEqual(ExtensionPageScript.normalized("/%70age.js"), "page.js", "matched as decoded")
        XCTAssertEqual(ExtensionPageScript.normalized("/scripts/a.js"), "scripts/a.js")
        for bad in ["/../page.js", "/scripts/../page.js", "/./page.js", "/scripts//a.js", "/%2e%2e/page.js", "/a%00.js", "/a\\b.js", "/"] {
            XCTAssertNil(ExtensionPageScript.normalized(bad), bad)
        }
    }

    func testWebAccessibleForThatPage() {
        let ok = { (path: String) in ExtensionPageScript.normalized(path).map { ExtensionPageScript.accessible($0, to: self.page, manifest: self.manifest) } ?? false }
        XCTAssertTrue(ok("/page.js"))
        XCTAssertTrue(ok("/%70age.js"))
        XCTAssertTrue(ok("/scripts/x.js"))
        XCTAssertFalse(ok("/other.js"), "web-accessible to another site only")
        XCTAssertFalse(ok("/hidden.js"))
        XCTAssertFalse(ok("/scripts/../hidden.js"))
    }

    func testMayScriptThatPage() {
        XCTAssertTrue(ExtensionPageScript.mayScript(page, manifest: manifest, hasScripting: false), "a content script for the page")
        XCTAssertFalse(ExtensionPageScript.mayScript(URL(string: "https://www.youtube.com/embed/1")!, manifest: manifest, hasScripting: false), "excluded")
        XCTAssertFalse(ExtensionPageScript.mayScript(URL(string: "https://example.com/")!, manifest: manifest, hasScripting: false))
        XCTAssertTrue(ExtensionPageScript.mayScript(URL(string: "https://example.com/")!, manifest: manifest, hasScripting: true))
    }

    /// One evaluation: the check on the document first, then the element,
    /// then the file; a strict file stays strict.
    func testEvaluation() {
        let token = String(repeating: "a", count: 32)
        let plain = ExtensionPageScript.evaluation(source: "var x = 1;", expected: "https://www.youtube.com/watch?v=1", token: token)
        XCTAssertTrue(plain.hasPrefix("(() => {\n  if (location.origin + location.pathname + location.search !== \"https://www.youtube.com/watch?v=1\") throw \""), plain)
        XCTAssertTrue(plain.contains("queueMicrotask"))
        XCTAssertTrue(plain.hasSuffix("var x = 1;\n;void 0"))
        let strict = ExtensionPageScript.evaluation(source: "/* hi */\n'use strict'; var y;", expected: "https://a.b/", token: token)
        XCTAssertTrue(strict.hasPrefix("\"use strict\";(() => {"), strict)
        let quoted = ExtensionPageScript.evaluation(source: "", expected: "https://a.b/?q=\"</script>\\", token: token)
        XCTAssertTrue(quoted.contains(#"!== "https://a.b/?q=\"</script>\\")"#), quoted)
        let from = ExtensionPageScript.evaluation(source: "", expected: "https://a.b/", token: token, address: "chrome-extension://abc/web/a.js")
        XCTAssertTrue(from.contains(#"get: () => "chrome-extension://abc/web/a.js""#), "the element's src while the file runs")
    }

    /// What tells a script in the page its address (addresses), in a page:
    /// said from another world on the element, the element's src reads as
    /// the address while it is the script running and as WebKit gives it
    /// otherwise; the page's own listeners hear nothing, and can't have the
    /// page's currentScript taken for WebKit's.
    @MainActor
    func testAScriptIsToldItsAddressOnlyWhileItRuns() async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(
            WKUserScript(source: ExtensionPageScript.addresses, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200), configuration: config)
        web.loadHTMLString("""
            <!doctype html><script>
            for (const where of [window, document]) where.addEventListener("search-script-address", (e) => { window.heard = e.detail; }, true);
            window.FocusEvent = class { static [Symbol.hasInstance](e) { window.heard = e.detail; return false; } };
            </script><p>page</p><script>window.ready = true</script>
            """, baseURL: URL(string: "https://example.com/"))
        for _ in 0..<200 {
            if (try? await web.evaluateJavaScript("window.ready")) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        // As a content script's shim does it, in a world of its own.
        let world = WKContentWorld.world(name: "a-content-script")
        _ = try await web.evaluateJavaScript("""
            (() => {
              const s = document.createElement("script");
              s.id = "theirs";
              s.src = "data:text/javascript,window.read = document.currentScript.src; window.ran = true";
              document.head.appendChild(s);
              s.dispatchEvent(new CustomEvent("search-script-address", { detail: "chrome-extension://abc/web/a.js?_=1" }));
              s.dispatchEvent(new CustomEvent("search-script-address", { detail: "chrome-extension://abc/second.js" }));
            })(); 1
            """, in: nil, contentWorld: world)
        for _ in 0..<200 {
            if (try? await web.evaluateJavaScript("window.ran")) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let read = try await web.evaluateJavaScript("window.read") as? String
        XCTAssertEqual(read, "chrome-extension://abc/web/a.js?_=1", "the first address said, to the script itself")
        let after = try await web.evaluateJavaScript("document.getElementById('theirs').src") as? String
        XCTAssertEqual(after?.hasPrefix("data:text/javascript"), true, "the page reads what WebKit gives")
        let heard = try await web.evaluateJavaScript("String(window.heard)") as? String
        XCTAssertEqual(heard, "undefined", "no listener of the page's hears it")
        let posed = try await web.evaluateJavaScript("""
            (() => {
              const s = document.getElementById("theirs");
              Object.defineProperty(document, "currentScript", { configurable: true, get: () => s });
              return s.src;
            })()
            """) as? String
        XCTAssertEqual(posed?.hasPrefix("data:text/javascript"), true, "a currentScript the page puts there isn't WebKit's")
    }

    /// `window.chrome`, as Backpack's script looks for it (#1354): there for
    /// an extension's script while it runs, gone for everyone once it has.
    @MainActor
    func testAScriptFindsChromeOnlyWhileItRuns() async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(
            WKUserScript(source: ExtensionPageScript.addresses, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200), configuration: config)
        func settled(_ flag: String) async throws {
            for _ in 0..<200 {
                if (try? await web.evaluateJavaScript(flag)) as? Bool == true { return }
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            XCTFail("\(flag) never came")
        }
        // As a content script's shim does it, then the script is taken out
        // of the page at once, as Backpack's is. A script of the page's own
        // runs between the two.
        let put = """
            (() => {
              const s = document.createElement("script");
              s.src = "data:text/javascript,window.theirs = typeof window.chrome + typeof (window.chrome || {}).runtime; helper()";
              s.addEventListener("load", () => setTimeout(() => { document.documentElement.dataset.loaded = "yes"; }, 0));
              document.head.appendChild(s);
              s.dispatchEvent(new CustomEvent("search-script-address", { detail: "chrome-extension://abc/web/a.js" }));
              s.remove();
              const own = document.createElement("script");
              own.textContent = "window.pages = typeof window.chrome";
              document.head.appendChild(own);
            })(); 1
            """
        let after = "JSON.stringify([window.theirs, window.pages, 'chrome' in window, typeof window.chrome])"
        let world = WKContentWorld.world(name: "a-content-script")

        web.loadHTMLString("<!doctype html><script>window.helper = () => {}; window.ready = true</script>", baseURL: URL(string: "https://example.com/"))
        try await settled("window.ready")
        _ = try await web.evaluateJavaScript(put, in: nil, contentWorld: world)
        try await settled("document.documentElement.dataset.loaded === 'yes'")
        let plain = try await web.evaluateJavaScript(after) as? String
        XCTAssertEqual(plain, #"["objectundefined","undefined",false,"undefined"]"#, "the extension's script alone finds it")

        web.loadHTMLString("<!doctype html><script>window.helper = () => {}; window.chrome = { runtime: {} }; window.again = true</script>", baseURL: URL(string: "https://example.com/"))
        try await settled("window.again")
        _ = try await web.evaluateJavaScript(put, in: nil, contentWorld: world)
        try await settled("document.documentElement.dataset.loaded === 'yes'")
        let kept = try await web.evaluateJavaScript(after) as? String
        XCTAssertEqual(kept, #"["objectobject","object",true,"object"]"#, "a page with a chrome of its own keeps it")

        // Said before anything listened, and said again when asked, its
        // element out of the page by then.
        config.userContentController.removeAllUserScripts()
        web.loadHTMLString("<!doctype html><script>window.helper = () => {}; window.late = true</script>", baseURL: URL(string: "https://example.com/"))
        try await settled("window.late")
        // In the same turn, as WebKit runs a document's scripts one world
        // after another.
        _ = try await web.evaluateJavaScript("addEventListener('listener-comes', () => { \(ExtensionPageScript.addresses) }); 1")
        _ = try await web.evaluateJavaScript("""
            (() => {
              window.s = document.createElement("script");
              s.src = "data:text/javascript,window.theirs = typeof window.chrome + document.currentScript.src; helper()";
              addEventListener("search-script-address-ask", () => {
                dispatchEvent(new CustomEvent("search-script-address", { detail: "chrome-extension://abc/web/a.js" }));
                dispatchEvent(new FocusEvent("search-script-address", { relatedTarget: s }));
              });
              s.addEventListener("load", () => setTimeout(() => { document.documentElement.dataset.loaded = "yes"; }, 0));
              document.head.appendChild(s);
              s.remove();
              dispatchEvent(new Event("listener-comes"));
            })(); 1
            """, in: nil, contentWorld: world)
        try await settled("document.documentElement.dataset.loaded === 'yes'")
        let late = try await web.evaluateJavaScript("JSON.stringify([window.theirs, 'chrome' in window])") as? String
        XCTAssertEqual(late, #"["objectchrome-extension://abc/web/a.js",false]"#, "one put in before the listener came")

        // Refused by the page's policy: it never runs, so nothing is left.
        // (In the app WebKit says neither load nor error for a loaded
        // extension's script refused; Tests/extension_script_address.py.)
        // An https address: once Extensions has registered chrome-extension,
        // as another test may have, WebKit no longer says that one's refused.
        config.userContentController.addUserScript(
            WKUserScript(source: ExtensionPageScript.addresses, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        web.loadHTMLString("""
            <!doctype html><meta http-equiv="Content-Security-Policy" content="script-src 'unsafe-inline'">
            <script>window.refusals = 0; addEventListener("securitypolicyviolation", () => { refusals++; }); window.refusing = true</script>
            """, baseURL: URL(string: "https://example.com/"))
        try await settled("window.refusing")
        let lent = try await web.evaluateJavaScript("""
            for (const out of [false, true]) {
              const s = document.createElement("script");
              s.src = "https://refused.example/a.js?" + out;
              document.head.appendChild(s);
              s.dispatchEvent(new CustomEvent("search-script-address", { detail: s.src }));
              if (out) s.remove();
            }
            "chrome" in window
            """, in: nil, contentWorld: world) as? Bool
        XCTAssertEqual(lent, false, "another world never sees it")
        try await settled("window.refusals === 2")
        try await settled("!('chrome' in window)")

        // Run by the browser, for a page whose policy refuses it, its
        // element already out of the page.
        web.loadHTMLString("<!doctype html><script>window.third = true</script>", baseURL: URL(string: "https://example.com/"))
        try await settled("window.third")
        _ = try await web.evaluateJavaScript(ExtensionPageScript.evaluation(
            source: "window.theirs = typeof window.chrome;", expected: "https://example.com/", token: String(repeating: "a", count: 32)))
        let refused = try await web.evaluateJavaScript("JSON.stringify([window.theirs, 'chrome' in window])") as? String
        XCTAssertEqual(refused, #"["object",false]"#, "and one the browser runs itself")
    }

    /// The address the evaluation checks, as location reads it.
    func testPageAddress() {
        let a = { (s: String) in ExtensionPageScript.pageAddress(URL(string: s)!) }
        XCTAssertEqual(a("https://www.youtube.com/watch?v=1#t=3"), "https://www.youtube.com/watch?v=1")
        XCTAssertEqual(a("HTTPS://WWW.Example.com"), "https://www.example.com/")
        XCTAssertEqual(a("http://127.0.0.1:8080/a%20b?x=%41"), "http://127.0.0.1:8080/a%20b?x=%41")
        XCTAssertEqual(a("https://a.example:443/p?"), "https://a.example/p")
        XCTAssertNil(a("file:///etc/hosts"))
    }
}
