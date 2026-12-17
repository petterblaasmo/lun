import JavaScriptCore
import XCTest
@testable import Search

/// chrome.offscreen is Lun's, also where WebKit has one of its own, as from
/// macOS 27.3: WebKit's document can't load the sandbox pages Lun serves, so
/// Zotero Connector's translators never ran in it (#1611).
@available(macOS 15.4, *)
final class ExtensionOffscreenShimTests: XCTestCase {
    /// A worker's page with the shim in it, and WebKit's own offscreen first
    /// when `webKits`: its methods on a prototype, the object read-only.
    private func page(webKits: Bool) throws -> JSContext {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ExtensionWorkerRecovery/shim-harness.js")
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript("const console = { log() {}, error() {} };\n" + (try String(contentsOf: fixture, encoding: .utf8)))
        js.evaluateScript(#"""
        const fixture = recoveryFixture(false);
        Object.assign(globalThis, fixture.root);
        window = globalThis; top = globalThis;
        chrome.runtime.getManifest = () => ({ background: { service_worker: 'worker.js' }, permissions: ["offscreen"] });
        globalThis.asked = [];
        chrome.runtime.sendNativeMessage = (app, message) => { asked.push(message.api); return Promise.resolve({ value: true }); };
        """#)
        if webKits {
            js.evaluateScript(#"""
            const native = (name) => () => { asked.push("webkit." + name); return Promise.resolve(); };
            const webkits = Object.create({ createDocument: native("createDocument"), closeDocument: native("closeDocument"), hasDocument: native("hasDocument") });
            Object.defineProperty(chrome, "offscreen", { value: webkits, configurable: false, writable: false, enumerable: true });
            """#)
        }
        js.evaluateScript(ExtensionShims.script.replacingOccurrences(of: "__SEARCH_WORKER_GENERATION__", with: "0"))
        XCTAssertNil(js.exception?.toString())
        return js
    }

    func testEveryCallIsLunsWithOrWithoutWebKitsOwn() throws {
        for webKits in [false, true] {
            let js = try page(webKits: webKits)
            js.evaluateScript(#"""
            asked.length = 0;
            chrome.offscreen.createDocument({ url: "offscreen.html", reasons: [chrome.offscreen.Reason.DOM_PARSER], justification: "test" });
            chrome.offscreen.hasDocument(); chrome.offscreen.closeDocument();
            """#)
            for _ in 0..<60 { js.evaluateScript("void 0") }
            XCTAssertNil(js.exception?.toString(), "WebKit's own: \(webKits)")
            XCTAssertEqual(js.evaluateScript("asked.filter((api) => /offscreen|webkit/.test(api)).join()")?.toString(),
                           "offscreen.createDocument,offscreen.hasDocument,offscreen.closeDocument", "WebKit's own: \(webKits)")
            XCTAssertEqual(js.evaluateScript("chrome.offscreen.Reason.DOM_PARSER")?.toString(), "DOM_PARSER")
        }
    }
}
