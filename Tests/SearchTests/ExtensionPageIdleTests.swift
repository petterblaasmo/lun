import JavaScriptCore
import XCTest
@testable import Search

/// The requestIdleCallback an extension's script in the page's own world
/// finds where WebKit has none (#1526).
@available(macOS 15.4, *)
final class ExtensionPageIdleTests: XCTestCase {
    private func page(_ own: String = "") throws -> JSContext {
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript("""
        var window = globalThis, timers = new Map(), next = 0;
        function setTimeout(f) { timers.set(++next, f); return next; }
        function clearTimeout(id) { timers.delete(id); }
        function run() { const due = [...timers.values()]; timers.clear(); due.forEach((f) => f()); }
        \(own)
        """)
        js.evaluateScript(ExtensionShims.pageIdle)
        XCTAssertNil(js.exception?.toString())
        return js
    }

    func testItRunsLaterWithADeadlineAndCanBeCancelled() throws {
        let js = try page()
        js.evaluateScript("""
        var ran = [];
        requestIdleCallback((d) => ran.push(d.didTimeout === false && d.timeRemaining() > 0 && d.timeRemaining() <= 50));
        cancelIdleCallback(requestIdleCallback(() => ran.push("cancelled")));
        cancelIdleCallback(99); // a timer, not an idle callback: left alone
        var before = ran.length;
        run();
        """)
        XCTAssertEqual(js.evaluateScript("JSON.stringify([before, ran])")?.toString(), "[0,[true]]")
    }

    func testAPagesOwnIsKept() throws {
        let js = try page("window.requestIdleCallback = () => 'own'; window.cancelIdleCallback = () => 'own';")
        XCTAssertEqual(js.evaluateScript("requestIdleCallback() + cancelIdleCallback()")?.toString(), "ownown")
    }

    func testItGoesWhereAnExtensionRunsAScriptInThePagesWorld() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("page-idle-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let manifest: [String: Any] = ["manifest_version": 3, "name": "Made Up", "version": "1.0", "content_scripts": [
            ["matches": ["https://example.com/*"], "js": ["page.js"], "world": "MAIN"],
        ]]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
        try "".write(to: folder.appendingPathComponent("page.js"), atomically: true, encoding: .utf8)
        try ExtensionShims.prepare(folder, fresh: true)
        let first = try String(contentsOf: folder.appendingPathComponent(ExtensionShims.passkeys), encoding: .utf8)
        XCTAssertTrue(first.contains(ExtensionShims.pageIdle))
        let prepared = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("manifest.json"))) as? [String: Any])
        let entry = try XCTUnwrap((prepared["content_scripts"] as? [[String: Any]])?.first)
        XCTAssertEqual(entry["js"] as? [String], [ExtensionShims.passkeys, "page.js"])
    }
}
