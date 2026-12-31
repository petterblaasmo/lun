import AppKit
import WebKit
import XCTest
@testable import Search

/// The forms script runs in every frame of a page's own origin, and a page's
/// own work goes through its listeners. A frame's typing, Enter and clicks
/// must not make it lay the frame out, build event paths or watch every DOM
/// change while nothing secret is there (#515, Speedometer 3.1 runs its apps
/// in such a frame).
@MainActor
final class FormsFrameCostTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() {
        PageRoom.shared.window?.orderOut(nil)
        super.tearDown()
    }

    /// A page and a frame of the same origin, served from one scheme.
    private final class Pages: NSObject, WKURLSchemeHandler {
        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            let html = task.request.url?.path == "/frame"
                ? """
                  <!doctype html><title>frame</title>
                  <input id=todo><button id=add>Add</button><ul id=list></ul>
                  <div id=later></div>
                  """
                : "<!doctype html><title>top</title><iframe id=f src=\"/frame\" width=600 height=400></iframe>"
            let data = Data(html.utf8)
            task.didReceive(URLResponse(url: task.request.url!, mimeType: "text/html",
                                        expectedContentLength: data.count, textEncodingName: "utf-8"))
            task.didReceive(data)
            task.didFinish()
        }
        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    }

    /// Counted in Search's own world only, where the forms script runs: the
    /// page's own calls go through its own world's functions.
    private static let counter = """
        (function () {
          var c = globalThis.__cost = { rects: 0, paths: 0, watches: 0 };
          var rect = Element.prototype.getBoundingClientRect;
          Element.prototype.getBoundingClientRect = function () { c.rects++; return rect.apply(this, arguments); };
          var path = Event.prototype.composedPath;
          Event.prototype.composedPath = function () { c.paths++; return path.apply(this, arguments); };
          var observe = MutationObserver.prototype.observe;
          MutationObserver.prototype.observe = function (target) {
            if (target === document) c.watches++;
            return observe.apply(this, arguments);
          };
        })();
        """

    private func cost(_ web: WKWebView) async throws -> [String: Int] {
        let value = try await web.evaluateJavaScript(
            "JSON.stringify(document.getElementById('f').contentWindow.__cost || null)", contentWorld: Web.world)
        let text = try XCTUnwrap(value as? String)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Int])
    }

    func testAFramesOwnWorkCostsTheFormsScriptNothing() async throws {
        let (before, after) = try await costs(of: FormRelay.script)
        XCTAssertEqual(before["rects"], 0, "the frame was laid out for the forms script")
        XCTAssertEqual(before["paths"], 0, "an event path was built for each event")
        XCTAssertEqual(before["watches"], 0, "every change to the frame was watched with nothing secret in it")
        XCTAssertEqual(after["watches"], 1, "the swap watch starts with the first secret, once")
    }

    /// What `source` cost in the frame: after a to-do app's work, and after
    /// a password box was typed in.
    func costs(of source: String) async throws -> (before: [String: Int], after: [String: Int]) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(Pages(), forURLScheme: "lunforms")
        let controller = configuration.userContentController
        controller.addUserScript(WKUserScript(source: Self.counter, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false, in: Web.world))
        // First of all in a tab, where Lun sees closed shadow roots: without
        // it every plain box would have a root to look into (OwnWorlds).
        controller.addUserScript(WKUserScript(source: OwnWorlds.guarded, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false, in: Web.world))
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: false, in: Web.world))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        PageRoom.shared.made().contentView?.addSubview(web)
        defer { web.removeFromSuperview() }
        web.load(URLRequest(url: URL(string: "lunforms://cost/")!))
        for _ in 0..<100 where web.isLoading || web.url == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        try await Task.sleep(nanoseconds: 300_000_000)
        let ran = try await web.evaluateJavaScript(
            "typeof document.getElementById('f').contentWindow.__searchWatchSwaps", contentWorld: Web.world) as? String
        XCTAssertEqual(ran, "function", "the forms script ran in the frame")

        // A to-do app's work, as Speedometer's TodoMVC does it: typed, Enter,
        // a row added, then ticked and taken away.
        _ = try await web.evaluateJavaScript("""
            var d = document.getElementById('f').contentDocument;
            var input = d.getElementById('todo'), list = d.getElementById('list'), add = d.getElementById('add');
            for (var i = 0; i < 50; i++) {
              input.value = 'Something to do ' + i;
              input.dispatchEvent(new Event('input', { bubbles: true }));
              input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
              add.click();
              var row = d.createElement('li');
              row.innerHTML = '<input type=checkbox><label>' + input.value + '</label><button>x</button>';
              list.appendChild(row);
              row.querySelector('input').click();
            }
            while (list.firstChild) list.firstChild.remove();
            true
            """)
        try await Task.sleep(nanoseconds: 100_000_000)
        let before = try await cost(web)

        // A password box typed in: from then on a "show password" swap is watched.
        _ = try await web.evaluateJavaScript("""
            var d = document.getElementById('f').contentDocument;
            d.getElementById('later').innerHTML = '<input id=pw type=password>';
            var pw = d.getElementById('pw'); pw.value = 'typed';
            pw.dispatchEvent(new Event('input', { bubbles: true }));
            true
            """)
        try await Task.sleep(nanoseconds: 100_000_000)
        return (before, try await cost(web))
    }
}
