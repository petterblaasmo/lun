import JavaScriptCore
import XCTest
@testable import Search

/// MetaMask's sandbox (LavaMoat) takes away every own, configurable global
/// its allowlist doesn't name, as its pages and worker start. The shim must
/// have taken what it needs before then (#598).
@available(macOS 15.4, *)
final class ExtensionLavaMoatTests: XCTestCase {
    // JavaScriptCore won't change its global's prototype, so a worker is
    // stood in for by what the shim asks: `root instanceof ServiceWorkerGlobalScope`.
    private func context(content: Bool, setup: String = "") throws -> JSContext {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ExtensionWorkerRecovery/shim-harness.js")
        let harness = try String(contentsOf: fixture, encoding: .utf8)
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript("const console = { log() {}, error() {} };\n" + harness)
        js.evaluateScript("const fixture = recoveryFixture(\(content)); Object.assign(globalThis, fixture.root); window = globalThis; top = globalThis;")
        js.evaluateScript(setup)
        XCTAssertNil(js.exception?.toString())
        js.evaluateScript(ExtensionShims.script.replacingOccurrences(of: "__SEARCH_WORKER_GENERATION__", with: "0"))
        XCTAssertNil(js.exception?.toString())
        return js
    }

    /// What LavaMoat leaves in a global's place: reading it throws.
    private func lockAway(_ names: [String], in js: JSContext) {
        let list = names.map { "\"\($0)\"" }.joined(separator: ", ")
        js.evaluateScript("""
        for (const name of [\(list)]) {
          Object.defineProperty(globalThis, name, { configurable: true,
            get() { throw new TypeError('LavaMoat - property "' + name + '" of globalThis is inaccessible'); } });
        }
        """)
    }

    func testPageConnectsAfterWeakRefIsLockedAway() throws {
        let js = try context(content: false)
        lockAway(["WeakRef", "crypto"], in: js)
        js.evaluateScript("globalThis.port = chrome.runtime.connect();")
        XCTAssertNil(js.exception?.toString())
        XCTAssertEqual(js.evaluateScript("fixture.nativePorts.length")?.toInt32(), 1)
    }

    func testWorkerStoresAfterCryptoKeyIsLockedAway() throws {
        let js = try context(content: false, setup: """
        globalThis.ServiceWorkerGlobalScope = class { static [Symbol.hasInstance](v) { return v === globalThis; } };
        globalThis.CryptoKey = class CryptoKey {};
        globalThis.DOMException = class DOMException extends Error {};
        globalThis.stored = [];
        globalThis.IDBObjectStore = class IDBObjectStore { put(value) { stored.push(value); } add(value) { stored.push(value); } };
        """)
        lockAway(["CryptoKey", "Blob"], in: js)
        js.evaluateScript("new IDBObjectStore().put({ vault: 'sealed' });")
        XCTAssertNil(js.exception?.toString())
        XCTAssertEqual(js.evaluateScript("stored.length")?.toInt32(), 1)
    }

    func testWorkerKeepsBrowserWhereLavaMoatDoesNotReach() throws {
        let js = try context(content: false, setup: """
        globalThis.ServiceWorkerGlobalScope = class { static [Symbol.hasInstance](v) { return v === globalThis; } };
        Object.defineProperty(globalThis, "browser", { configurable: true, enumerable: true, writable: true, value: chrome });
        """)
        js.evaluateScript("""
        for (const name of Object.getOwnPropertyNames(globalThis)) {
          if (name === "browser" && Object.getOwnPropertyDescriptor(globalThis, name).configurable) delete globalThis[name];
        }
        """)
        XCTAssertNil(js.exception?.toString())
        XCTAssertEqual(js.evaluateScript("typeof browser === 'object' && browser.runtime.id")?.toString(), "fixture")
    }
}
