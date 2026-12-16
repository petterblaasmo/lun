import JavaScriptCore
import XCTest
@testable import Search

/// isRegexSupported answers for a pattern as Lun hands it to WebKit: split
/// into pieces where it has a choice (#1563). uBlock Origin Lite asks first
/// and adds only what is supported.
@available(macOS 15.4, *)
final class ExtensionRegexSupportedTests: XCTestCase {
    private func worker() throws -> JSContext {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ExtensionWorkerRecovery/shim-harness.js")
        let harness = try String(contentsOf: fixture, encoding: .utf8)
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript("const console = { log() {}, error() {} };\n" + harness)
        js.evaluateScript(#"""
        const fixture = recoveryFixture(false); Object.assign(globalThis, fixture.root); window = globalThis; top = globalThis;
        // WebKit's: no choice, no group that only groups, no word boundary.
        globalThis.asked = [];
        const rules = { get: () => Promise.resolve([]), update: () => Promise.resolve() };
        chrome.declarativeNetRequest = {
          getSessionRules: rules.get, updateSessionRules: rules.update, getDynamicRules: rules.get, updateDynamicRules: rules.update,
          isRegexSupported: (o) => { asked.push(o); return Promise.resolve(/\||\(\?:|\\b/.test(o.regex) ? { isSupported: false, reason: "syntaxError" } : { isSupported: true }); },
        };
        globalThis.answer = null;
        globalThis.ask = (regex, more) => chrome.declarativeNetRequest.isRegexSupported({ regex, isCaseSensitive: false, ...more }).then((r) => { answer = JSON.stringify(r); });
        """#)
        js.evaluateScript(ExtensionShims.script.replacingOccurrences(of: "__SEARCH_WORKER_GENERATION__", with: "0"))
        XCTAssertNil(js.exception?.toString())
        return js
    }

    private func answer(_ call: String, in js: JSContext) -> String? {
        js.evaluateScript("answer = null; asked.length = 0; \(call)")
        for _ in 0..<40 { js.evaluateScript("void 0") }
        XCTAssertNil(js.exception?.toString())
        return js.evaluateScript("answer")?.toString()
    }

    func testAChoiceIsSupportedWhenEveryPieceIs() throws {
        let js = try worker(), yes = #"{"isSupported":true}"#, no = #"{"isSupported":false,"reason":"syntaxError"}"#
        XCTAssertEqual(answer(#"ask("\\/ad-(one|two)\\.js$")"#, in: js), yes)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(asked.slice(1).map((o) => [o.regex, o.isCaseSensitive]))")?.toString(),
                       #"[["\\/ad-(one)\\.js$",false],["\\/ad-(two)\\.js$",false]]"#, "each piece asked as the rule carries it")
        XCTAssertEqual(answer(#"ask("\\/(?:pop|under)\\.js$")"#, in: js), yes)
        XCTAssertEqual(answer(#"ask("\\/(?:pop|under\\b)\\.js$")"#, in: js), no, "one piece refused refuses the rule")
        XCTAssertEqual(answer(#"ask("\\/x-(" + Array.from({ length: 40 }, (_, n) => "c" + n).join("|") + ")$")"#, in: js), no, "more than a rule is split into")
        XCTAssertEqual(answer(#"ask("\\/plain\\.js$")"#, in: js), yes)
        XCTAssertEqual(js.evaluateScript("asked.length")?.toInt32(), 1, "nothing to split, nothing more asked")
    }

    /// Groups inside a choice are renumbered by a split, so a rule that
    /// counts its groups is left whole: the answer is the whole pattern's.
    func testGroupsToBeCountedInsideAChoiceStayWhole() throws {
        let js = try worker()
        XCTAssertEqual(answer(#"ask("(a(b)|c)$", { requireCapturing: true })"#, in: js), #"{"isSupported":false,"reason":"syntaxError"}"#)
        XCTAssertEqual(answer(#"ask("(a(b)|c)$")"#, in: js), #"{"isSupported":true}"#)
    }
}
