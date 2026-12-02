import JavaScriptCore
import XCTest
@testable import Search

/// WebKit's rules have no tabs: a declarativeNetRequest rule for some tabs
/// (`tabIds`) was carried out in every tab. Mobile Simulator's rules for
/// the tab it simulates in stopped every page's scripts and its cache (#496).
/// Such a rule is left out, as one WebKit would misread is.
@available(macOS 15.4, *)
final class ExtensionTabRulesTests: XCTestCase {
    private func worker() throws -> JSContext {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ExtensionWorkerRecovery/shim-harness.js")
        let harness = try String(contentsOf: fixture, encoding: .utf8)
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript("const console = { log() {}, error() {} };\n" + harness)
        js.evaluateScript("""
        const fixture = recoveryFixture(false); Object.assign(globalThis, fixture.root); window = globalThis; top = globalThis;
        // What reaches WebKit, as its rules for this extension.
        globalThis.given = { session: new Map(), dynamic: new Map() };
        const store = (kind) => ({
          get: () => Promise.resolve([...given[kind].values()]),
          update: (o = {}) => {
            for (const id of o.removeRuleIds || []) given[kind].delete(id);
            for (const r of o.addRules || []) given[kind].set(r.id, r);
            return Promise.resolve();
          },
        });
        const session = store("session"), dynamic = store("dynamic");
        chrome.declarativeNetRequest = { getSessionRules: session.get, updateSessionRules: session.update,
                                         getDynamicRules: dynamic.get, updateDynamicRules: dynamic.update };
        """)
        js.evaluateScript(ExtensionShims.script.replacingOccurrences(of: "__SEARCH_WORKER_GENERATION__", with: "0"))
        XCTAssertNil(js.exception?.toString())
        return js
    }

    private func drain(_ js: JSContext) {
        for _ in 0..<40 { js.evaluateScript("void 0") }
    }

    func testRuleForSomeTabsIsLeftOut() throws {
        let js = try worker()
        js.evaluateScript("""
        globalThis.done = null;
        const header = (name) => ({ type: "modifyHeaders", requestHeaders: [{ header: name, operation: "set", value: "yes" }] });
        chrome.declarativeNetRequest.updateSessionRules({ addRules: [
          { id: 1, priority: 1, condition: { urlFilter: "|https://", tabIds: [7] }, action: header("X-Tab-Only") },
          { id: 2, priority: 1, condition: { urlFilter: "|https://", resourceTypes: ["main_frame"], tabIds: [7] },
            action: { type: "modifyHeaders", responseHeaders: [{ header: "content-security-policy", operation: "set", value: "script-src 'none'" }] } },
          { id: 3, priority: 1, condition: { urlFilter: "|https://" }, action: header("X-Every-Tab") },
        ] }).then(() => done = "ok", (e) => done = String(e));
        """)
        drain(js)
        XCTAssertNil(js.exception?.toString())
        XCTAssertEqual(js.evaluateScript("done")?.toString(), "ok")
        let names = js.evaluateScript("""
        JSON.stringify([...given.session.values(), ...given.dynamic.values()]
          .flatMap((r) => (r.action.requestHeaders || r.action.responseHeaders || []).map((h) => h.header)).sort())
        """)?.toString()
        XCTAssertEqual(names, #"["X-Every-Tab"]"#)
        XCTAssertEqual(js.evaluateScript("[...given.session.values(), ...given.dynamic.values()].some((r) => r.condition.tabIds)")?.toBool(), false)
    }

    func testRuleSparingSomeTabsStillApplies() throws {
        let js = try worker()
        js.evaluateScript("""
        globalThis.done = null;
        chrome.declarativeNetRequest.updateSessionRules({ addRules: [
          { id: 4, priority: 1, condition: { urlFilter: "||ads.example^", excludedTabIds: [7] }, action: { type: "block" } },
        ] }).then(() => done = "ok", (e) => done = String(e));
        """)
        drain(js)
        XCTAssertEqual(js.evaluateScript("done")?.toString(), "ok")
        XCTAssertEqual(js.evaluateScript("given.session.size + given.dynamic.size")?.toInt32(), 1)
    }
}
