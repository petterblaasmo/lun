import JavaScriptCore
import WebKit
import XCTest
@testable import Search

@available(macOS 15.4, *)
final class ExtensionWorkerPortTests: XCTestCase {
    func testRealShimEntryCoversContentScriptsAndExtensionPages() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ExtensionWorkerRecovery/shim-harness.js")
        let harness = try String(contentsOf: fixture, encoding: .utf8)
        for content in [true, false] {
            let js = try XCTUnwrap(JSContext())
            js.evaluateScript("const console = { log() {}, error() {} };\n" + harness)
            js.evaluateScript("const fixture = recoveryFixture(\(content)); Object.assign(globalThis, fixture.root); window = globalThis; top = globalThis;")
            // Execute the whole shim: slicing after the content-script return
            // would falsely claim that the content path is covered (#506).
            js.evaluateScript(ExtensionShims.script.replacingOccurrences(of: "__SEARCH_WORKER_GENERATION__", with: "0"))
            XCTAssertNil(js.exception?.toString())
            js.evaluateScript("const port = chrome.runtime.connect(); let count = 0; port.onDisconnect.addListener(() => count++); port.postMessage({ question: 'hello' });")
            drain(js)
            XCTAssertEqual(js.evaluateScript("fixture.subscriptions.length")?.toInt32(), 1)
            XCTAssertEqual(js.evaluateScript("count")?.toInt32(), 0)
            js.evaluateScript("fixture.subscriptions[0].resolve(1);")
            drain(js)
            XCTAssertEqual(js.evaluateScript("count")?.toInt32(), 1, "content: \(content)")
            js.evaluateScript("const native = fixture.nativePorts[0]; native.nativeDisconnect.fire(native);")
            XCTAssertEqual(js.evaluateScript("count")?.toInt32(), 1)
            XCTAssertEqual(js.evaluateScript("fixture.nativePorts.length")?.toInt32(), 1, "No automatic reconnect")
            XCTAssertEqual(js.evaluateScript("native.posts.length")?.toInt32(), 1, "No replay")
            XCTAssertNil(js.exception?.toString())
        }
    }

    func testContentScriptsGetChromeReasonAndPlatformEnums() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ExtensionWorkerRecovery/shim-harness.js")
        let harness = try String(contentsOf: fixture, encoding: .utf8)
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript("const console = { log() {}, error() {} };\n" + harness)
        js.evaluateScript("const fixture = recoveryFixture(true); Object.assign(globalThis, fixture.root); window = globalThis; top = globalThis;")
        js.evaluateScript(ExtensionShims.script.replacingOccurrences(of: "__SEARCH_WORKER_GENERATION__", with: "0"))
        XCTAssertNil(js.exception?.toString())
        // A content script's own code runs after the early return, so read the
        // constants then, not merely once the whole shim has finished.
        js.evaluateScript("globalThis.reasonAtStartup = chrome.runtime.OnInstalledReason.INSTALL;")
        XCTAssertEqual(js.evaluateScript("reasonAtStartup")?.toString(), "install")
        XCTAssertEqual(js.evaluateScript("chrome.runtime.OnInstalledReason.INSTALL")?.toString(), "install")
        XCTAssertEqual(js.evaluateScript("chrome.runtime.OnRestartRequiredReason.OS_UPDATE")?.toString(), "os_update")
        XCTAssertEqual(js.evaluateScript("chrome.runtime.PlatformArch.ARM64")?.toString(), "arm64")
        XCTAssertEqual(js.evaluateScript("chrome.runtime.PlatformOs.MAC")?.toString(), "mac")
        XCTAssertEqual(js.evaluateScript("chrome.runtime.RequestUpdateCheckStatus.NO_UPDATE")?.toString(), "no_update")
    }

    func testCookieChangesWithoutACookieAreNotGivenToListeners() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ExtensionWorkerRecovery/shim-harness.js")
        let harness = try String(contentsOf: fixture, encoding: .utf8)
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript("const console = { log() {}, error() {} };\n" + harness)
        js.evaluateScript("""
        const fixture = recoveryFixture(false);
        Object.assign(globalThis, fixture.root);
        window = globalThis; top = globalThis;
        const listeners = [];
        chrome.cookies = { onChanged: { addListener: (f) => listeners.push(f), removeListener: (f) => { const i = listeners.indexOf(f); if (i >= 0) listeners.splice(i, 1); },
                                   hasListener: (f) => listeners.includes(f), fire: (...args) => listeners.forEach((f) => f(...args)) } };
        """)
        js.evaluateScript(ExtensionShims.script.replacingOccurrences(of: "__SEARCH_WORKER_GENERATION__", with: "0"))
        XCTAssertNil(js.exception?.toString())
        js.evaluateScript("""
        globalThis.seen = [];
        const listener = (change) => seen.push(change.cookie.name);
        chrome.cookies.onChanged.addListener(listener);
        chrome.cookies.onChanged.addListener(listener);
        chrome.cookies.onChanged.fire(undefined);
        chrome.cookies.onChanged.fire({});
        chrome.cookies.onChanged.fire({ cookie: { name: "session" }, cause: "explicit" });
        """)
        XCTAssertNil(js.exception?.toString())
        XCTAssertEqual(js.evaluateScript("seen.length")?.toInt32(), 1)
        XCTAssertEqual(js.evaluateScript("seen[0]")?.toString(), "session")
        XCTAssertTrue(js.evaluateScript("chrome.cookies.onChanged.hasListener(listener)")?.toBool() == true)
        js.evaluateScript("chrome.cookies.onChanged.removeListener(listener)")
        XCTAssertFalse(js.evaluateScript("chrome.cookies.onChanged.hasListener(listener)")?.toBool() ?? true)
        js.evaluateScript("chrome.cookies.onChanged.fire({ cookie: { name: 'after' }, cause: 'explicit' });")
        XCTAssertEqual(js.evaluateScript("seen.length")?.toInt32(), 1)
    }

    @MainActor
    func testNativeGenerationCatchesLateSubscribersAndIsolatesExtensions() async {
        let recovery = ExtensionWorkerRecovery()
        XCTAssertEqual(recovery.generation(for: "first"), 0)
        recovery.restarted("first")
        let late = await recovery.observe("first", generation: 0, token: "old-page")
        XCTAssertEqual(late, 1)
        XCTAssertEqual(recovery.generation(for: "second"), 0)
        recovery.restarted("first")
        let twice = await recovery.observe("first", generation: 1, token: "old-page")
        XCTAssertEqual(twice, 2)
    }

    @MainActor
    func testObserverLimitIsPerExtensionAndCancellationReleasesCapacity() {
        let recovery = ExtensionWorkerRecovery()
        var retired = 0, rejected = 0, replacement = 0, other = 0
        for index in 0..<ExtensionWorkerRecovery.observerLimit {
            recovery.observe("first", generation: 0, token: "port-\(index)", lifetime: nil) { _ in retired += 1 }
        }
        recovery.observe("first", generation: 0, token: "overflow", lifetime: nil) {
            XCTAssertNil($0); rejected += 1
        }
        XCTAssertEqual(rejected, 1)
        XCTAssertEqual(retired, 0, "Overflow must not evict working ports")
        recovery.observe("second", generation: 0, token: "other", lifetime: nil) { _ in other += 1 }
        XCTAssertEqual(other, 0, "Another extension has its own capacity")
        recovery.observe("first", generation: 0, token: "port-0", lifetime: nil) { _ in replacement += 1 }
        XCTAssertEqual(retired, 1, "Replacing a token at capacity must remain possible")
        XCTAssertEqual(replacement, 0)
        recovery.cancel("first", token: "port-1")
        XCTAssertEqual(retired, 2)
        recovery.observe("first", generation: 0, token: "new", lifetime: nil) { _ in replacement += 1 }
        XCTAssertEqual(replacement, 0)
        recovery.restarted("first")
        XCTAssertEqual(retired, ExtensionWorkerRecovery.observerLimit)
        XCTAssertEqual(replacement, 2)
        XCTAssertEqual(rejected, 1, "A rejected observer is never queued")
        XCTAssertEqual(other, 0)
        recovery.unregister("second")
        XCTAssertEqual(other, 1)
    }

    @MainActor
    func testCancellationDoesNotAdvanceNativeGeneration() {
        let recovery = ExtensionWorkerRecovery()
        var value: Int?, replies = 0
        recovery.observe("first", generation: 0, token: "closing-page", lifetime: nil) { value = $0; replies += 1 }
        recovery.cancel("first", token: "closing-page")
        XCTAssertNil(value)
        XCTAssertEqual(replies, 1)
        XCTAssertEqual(recovery.generation(for: "first"), 0)
    }

    @MainActor
    func testWorkerOnlyWakeRetiresOldPortsButKeepsTheConnectionWakingIt() {
        let recovery = ExtensionWorkerRecovery(), oldWorker = UUID(), freshWorker = UUID()
        var old: [Int?] = [], waking: [Int?] = []
        recovery.observe("first", generation: 0, token: "old-port", lifetime: oldWorker) { old.append($0) }
        recovery.observe("first", generation: 0, token: "new-port", lifetime: nil) { waking.append($0) }
        recovery.createdWorker("first", lifetime: freshWorker)
        XCTAssertEqual(old, [0])
        XCTAssertTrue(waking.isEmpty)
        XCTAssertEqual(recovery.generation(for: "first"), 0)
        recovery.createdWorker("first", lifetime: freshWorker)
        XCTAssertEqual(old, [0], "A repeated creation report is not another restart")
        XCTAssertTrue(waking.isEmpty)
        recovery.createdWorker("first", lifetime: UUID())
        XCTAssertEqual(waking, [0], "The fresh port retires only on the following worker")
    }

    @MainActor
    func testWorkerTeardownDisconnectsItsPortsOnceBeforeAnyReplacement() {
        let recovery = ExtensionWorkerRecovery(), worker = UUID()
        var old: [Int?] = [], waking: [Int?] = [], other: [Int?] = []
        recovery.observe("first", generation: 0, token: "old-port", lifetime: worker) { old.append($0) }
        recovery.observe("first", generation: 0, token: "waking", lifetime: nil) { waking.append($0) }
        recovery.observe("second", generation: 0, token: "other", lifetime: worker) { other.append($0) }
        recovery.retired("first", lifetime: worker)
        XCTAssertEqual(old, [0], "The dead worker's port hears onDisconnect at teardown")
        XCTAssertTrue(waking.isEmpty, "A connection waiting for the next worker keeps its port")
        XCTAssertTrue(other.isEmpty, "Another extension's ports are untouched")
        recovery.createdWorker("first", lifetime: UUID())
        XCTAssertEqual(old, [0], "The replacement doesn't disconnect it a second time")
        XCTAssertTrue(waking.isEmpty)
        recovery.retired("first", lifetime: worker)
        XCTAssertEqual(old, [0], "A late teardown report changes nothing")
        recovery.cancel("first", token: "waking")
        recovery.cancel("second", token: "other")
    }

    @MainActor
    func testReleasingTheWorkerViewRetiresItsPorts() async throws {
        let recovery = ExtensionWorkerRecovery(), worker = UUID()
        var old: [Int?] = []
        recovery.observe("first", generation: 0, token: "old-port", lifetime: worker) { old.append($0) }
        let view = NSObject()
        weak var gone: NSObject?
        autoreleasepool {
            let other = NSObject()
            gone = other
            recovery.watchRetirement(of: other, id: "first", lifetime: worker)
            recovery.watchRetirement(of: view, id: "first", lifetime: UUID())
        }
        for _ in 0..<100 where old.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNil(gone)
        XCTAssertEqual(old, [0], "Releasing the worker's view disconnects its ports")
        withExtendedLifetime(view) {}
    }

    /// The page of one of several tabs is on another worker by now: the one
    /// before it going, however late WebKit lets its view go, says nothing
    /// to a port that works.
    @MainActor
    func testAWorkerReplacedWhileAPageListensLeavesTheNewPortAlone() {
        let recovery = ExtensionWorkerRecovery(), first = UUID(), second = UUID()
        var old: [Int?] = [], fresh: [Int?] = []
        recovery.observe("first", generation: 0, token: "old", lifetime: first) { old.append($0) }
        recovery.createdWorker("first", lifetime: second)
        XCTAssertEqual(old, [0])
        recovery.observe("first", generation: 0, token: "fresh", lifetime: second) { fresh.append($0) }
        recovery.retired("first", lifetime: first)
        XCTAssertTrue(fresh.isEmpty, "The old worker's view going is not the new worker's end")
        recovery.retired("first", lifetime: second)
        XCTAssertEqual(fresh, [0])
        XCTAssertEqual(old, [0])
    }

    /// A worker that fails as it starts: its page would connect again at
    /// once, and start it again, without end (#1785).
    @MainActor
    func testAWorkerThatNeverGotGoingIsHeardOfWithTheNextOne() async throws {
        let recovery = ExtensionWorkerRecovery(), worker = UUID()
        var told: [Int?] = []
        recovery.observe("first", generation: 0, token: "port", lifetime: worker) { told.append($0) }
        weak var gone: NSObject?
        autoreleasepool {
            let view = NSObject()
            gone = view
            recovery.watchRetirement(of: view, id: "first", lifetime: worker, settled: ExtensionWorkerRecovery.settled)
        }
        XCTAssertNil(gone)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(told.isEmpty)
        recovery.createdWorker("first", lifetime: UUID())
        XCTAssertEqual(told, [0])
    }

    /// A page nobody looks at waits for the next worker rather than waking
    /// one itself (the shim's side is in the test below).
    @MainActor
    func testAPortWhoseWorkerIsGoneHearsOfTheNextOne() {
        let recovery = ExtensionWorkerRecovery()
        var waiting: [Int?] = [], late: [Int?] = []
        recovery.observeNext("first", generation: 0, token: "hidden", running: false) { waiting.append($0) }
        recovery.retired("first", lifetime: UUID())
        XCTAssertTrue(waiting.isEmpty)
        recovery.createdWorker("first", lifetime: UUID())
        XCTAssertEqual(waiting, [0])
        recovery.observeNext("first", generation: 0, token: "late", running: true) { late.append($0) }
        XCTAssertEqual(late, [0], "The next worker is there already")
    }

    func testAHiddenPageHearsItsWorkerWentOnceSomebodyLooks() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ExtensionWorkerRecovery/shim-harness.js")
        let harness = try String(contentsOf: fixture, encoding: .utf8)
        // Looked at again, or a new worker: whichever comes first.
        for end in ["document.hidden = false; fixture.handlers.visibilitychange.forEach((f) => f());", "fixture.subscriptions[1].resolve(0);"] {
            let js = try XCTUnwrap(JSContext())
            js.evaluateScript("const console = { log() {}, error() {} };\n" + harness)
            js.evaluateScript("const fixture = recoveryFixture(true); Object.assign(globalThis, fixture.root); window = globalThis; top = globalThis; document.hidden = true;")
            js.evaluateScript(ExtensionShims.script.replacingOccurrences(of: "__SEARCH_WORKER_GENERATION__", with: "0"))
            js.evaluateScript("const port = chrome.runtime.connect(); let count = 0; port.onDisconnect.addListener(() => count++); fixture.subscriptions[0].resolve(0);")
            drain(js)
            XCTAssertNil(js.exception?.toString())
            XCTAssertEqual(js.evaluateScript("count")?.toInt32(), 0)
            XCTAssertEqual(js.evaluateScript("fixture.subscriptions[1].gone")?.toBool(), true)
            js.evaluateScript(end)
            drain(js)
            XCTAssertNil(js.exception?.toString())
            XCTAssertEqual(js.evaluateScript("count")?.toInt32(), 1, end)
        }
    }

    @MainActor
    func testReloadingSameContextRetiresPortsWithoutStalingCachedShims() {
        let recovery = ExtensionWorkerRecovery()
        var old: [Int?] = [], fresh: [Int?] = []
        recovery.observe("first", generation: 0, token: "old", lifetime: UUID()) { old.append($0) }
        recovery.restarted("first", replacingContext: false)
        XCTAssertEqual(old, [0])
        XCTAssertEqual(recovery.generation(for: "first"), 0)
        recovery.observe("first", generation: 0, token: "fresh", lifetime: nil) { fresh.append($0) }
        recovery.createdWorker("first", lifetime: UUID())
        XCTAssertTrue(fresh.isEmpty)
        recovery.cancel("first", token: "fresh")
    }

    @MainActor
    func testUnregisterCancelsPendingObserversWithoutClaimingRestart() {
        let recovery = ExtensionWorkerRecovery()
        recovery.restarted("first")
        var replies: [Int?] = [], other: [Int?] = []
        recovery.observe("first", generation: 1, token: "pending", lifetime: nil) { replies.append($0) }
        recovery.observe("second", generation: 0, token: "pending", lifetime: nil) { other.append($0) }
        recovery.unregister("first")
        XCTAssertEqual(replies.count, 1)
        XCTAssertNil(replies[0])
        recovery.createdWorker("first", lifetime: UUID())
        XCTAssertEqual(replies.count, 1)
        XCTAssertEqual(recovery.generation(for: "first"), 1, "Cleanup must preserve a previous context generation")
        XCTAssertTrue(other.isEmpty, "Another extension's subscriptions are retained")
        recovery.cancel("second", token: "pending")
        XCTAssertEqual(other.count, 1)
    }

    /// The shim in a worker, with `sockets`: every port it opens.
    private func workerWithSockets(_ before: () -> String = { "" }) throws -> JSContext {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ExtensionWorkerRecovery/shim-harness.js")
        let harness = try String(contentsOf: fixture, encoding: .utf8)
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript("const console = { log() {}, error() {} };\n" + harness)
        // JavaScriptCore alone has none of a worker's DOM: just enough of it
        // for the shim's WebSocket, with this context standing in as the worker.
        js.evaluateScript("""
        const fixture = recoveryFixture(false);
        Object.assign(globalThis, fixture.root);
        window = globalThis; top = globalThis;
        class ServiceWorkerGlobalScope { static [Symbol.hasInstance](x) { return x === globalThis; } }
        class Event { constructor(type) { this.type = type; } }
        class MessageEvent extends Event { constructor(type, init) { super(type); Object.assign(this, init); } }
        class EventTarget { dispatchEvent() { return true; } }
        class DOMException extends Error {}
        globalThis.WebSocket = function () {};
        globalThis.URL = class { constructor(href) { this.href = href; this.protocol = "wss:"; this.hash = ""; this.origin = "wss://socket.test"; } };
        const sockets = [];
        chrome.runtime.connectNative = (name) => { const port = fixture.makePort(); sockets.push(port); return port; };
        """)
        js.evaluateScript(before())
        js.evaluateScript(ExtensionShims.script.replacingOccurrences(of: "__SEARCH_WORKER_GENERATION__", with: "0"))
        XCTAssertNil(js.exception?.toString())
        return js
    }

    /// WebKit never tells a worker that one of the extension's own pages has
    /// gone: Proton Pass's took its popup for open ever after, and asked its
    /// server and saved its whole cache every 30 seconds (#1804).
    func testAnExtensionPagesPortSaysGoodbyeLastWhenItsPageGoes() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ExtensionWorkerRecovery/shim-harness.js")
        let harness = try String(contentsOf: fixture, encoding: .utf8)
        let shim = ExtensionShims.script.replacingOccurrences(of: "__SEARCH_WORKER_GENERATION__", with: "0")
        func context() throws -> JSContext {
            let js = try XCTUnwrap(JSContext())
            js.evaluateScript("const console = { log() {}, error() {} };\n" + harness)
            js.evaluateScript("const fixture = recoveryFixture(false); Object.assign(globalThis, fixture.root); window = globalThis; top = globalThis;")
            js.evaluateScript(shim)
            XCTAssertNil(js.exception?.toString())
            return js
        }
        // The popup's end.
        let popup = try context()
        popup.evaluateScript("""
            const fire = (name, event) => { for (const f of [...(fixture.handlers[name] || [])]) f(event); };
            const port = chrome.runtime.connect('fixture', { name: 'popup-1' }), native = fixture.nativePorts[0];
            const [name, key] = native.connectName.split('\\u2060search-port:');
            const said = (p) => JSON.stringify(p.posts.map((m) => m.__searchBye ? 'bye' : m.message.message));
            const keys = () => native.posts.every((m) => m.__searchKey === key && (m.__searchBye || Array.isArray(m.message.__searchPort)));
            addEventListener('unload', () => port.postMessage('last words'));
            port.postMessage('hello');
            const second = chrome.runtime.connect({ name: 'two' }); second.disconnect(); second.disconnect();
            const third = chrome.runtime.connect(null, { name: 'three' });
            fire('pagehide', { persisted: false }); const hidden = said(native);
            fire('unload', {});
            """)
        XCTAssertNil(popup.exception?.toString())
        XCTAssertEqual(popup.evaluateScript("port.name")?.toString(), "popup-1", "The extension sees its own name")
        XCTAssertEqual(popup.evaluateScript("name")?.toString(), "popup-1")
        XCTAssertEqual(popup.evaluateScript("hidden")?.toString(), #"["hello"]"#, "Its goodbye waits for what it says as it goes")
        XCTAssertEqual(popup.evaluateScript("said(native)")?.toString(), #"["hello","last words","bye"]"#)
        XCTAssertEqual(popup.evaluateScript("keys()")?.toBool(), true, "Numbered, and under its key")
        XCTAssertEqual(popup.evaluateScript("said(fixture.nativePorts[1])")?.toString(), #"["bye"]"#, "So does an explicit disconnect, once")
        XCTAssertEqual(popup.evaluateScript("said(fixture.nativePorts[2])")?.toString(), #"["bye"]"#, "Every port of the page's")
        XCTAssertEqual(popup.evaluateScript("fixture.nativePorts.map((p) => p.disconnects).join()")?.toString(), "1,0,1",
                       "WebKit's disconnect, which closes other pages' ports under the same number, only as the page goes")
        XCTAssertEqual(popup.evaluateScript("fixture.cancellations > 0")?.toBool(), true)
        XCTAssertNil(popup.exception?.toString())

        // The other end, which counts the popups open as Proton Pass does.
        let worker = try context()
        worker.evaluateScript("""
            const ports = new Map(), heard = [], gone = [];
            chrome.runtime.onConnect.addListener(() => {});
            chrome.runtime.onConnect.addListener((port) => {
              ports.set(port.name, port);
              port.onMessage.addListener((m, from) => heard.push(m, from === port));
              port.onDisconnect.addListener((from) => { ports.delete(from.name); gone.push(from.name, from === port); });
            });
            const events = () => { const l = new Set(); return { addListener: f => l.add(f), removeListener: f => l.delete(f), hasListener: f => l.has(f), fire: (...a) => [...l].forEach(f => f(...a)) }; };
            const own = (name, key) => ({ name: name + '\\u2060search-port:' + key, sender: { url: 'webkit-extension://fixture/popup.html' },
              onMessage: events(), onDisconnect: events(), posts: [], postMessage(m) { this.posts.push(m); }, disconnect() {} });
            const a = own('popup-1', 'keyA'), b = own('popup-2', 'keyB');
            const nativeB = b.onDisconnect;
            // A website's content script's, which can share the number too.
            const site = { ...own('site', ''), name: 'site', sender: { url: 'https://example.test/' } };
            fixture.runtime.onConnect.fire(site); ports.delete('site');
            fixture.runtime.onConnect.fire(a); fixture.runtime.onConnect.fire(b);
            const open = () => [...ports.keys()].join();
            const both = open();
            // WebKit can hand a message on twice, and to a port that shares the number.
            const hello = { __searchKey: 'keyA', message: { __searchPort: ['a', 1], message: 'hello' } };
            for (const p of [a, a, b, site]) p.onMessage.fire(hello);
            const bye = { __searchKey: 'keyA', __searchBye: true };
            b.onMessage.fire(bye); const crossed = open();
            a.onMessage.fire(bye); a.onMessage.fire(bye); const closed = open();
            nativeB.fire(b); nativeB.fire(b);
            """)
        XCTAssertNil(worker.exception?.toString())
        XCTAssertEqual(worker.evaluateScript("both")?.toString(), "popup-1,popup-2", "Under the names the pages gave")
        XCTAssertEqual(worker.evaluateScript("JSON.stringify(heard)")?.toString(), #"["hello",true]"#, "Once, on its own port alone")
        XCTAssertEqual(worker.evaluateScript("crossed")?.toString(), "popup-1,popup-2", "Another page's goodbye isn't this port's")
        XCTAssertEqual(worker.evaluateScript("closed")?.toString(), "popup-2")
        XCTAssertEqual(worker.evaluateScript("JSON.stringify(gone)")?.toString(), #"["popup-1",true,"popup-2",true]"#, "Each once, WebKit's own word too")
    }

    /// What a worker posts in a port's first moments can come back to its own
    /// listeners instead of reaching the browser. Taken for an answer, the
    /// opening was never said again, and the socket stayed connecting.
    func testWorkerSocketAsksUntilTheBrowserItselfAnswers() throws {
        let js = try workerWithSockets()
        js.evaluateScript("""
        globalThis.seen = [];
        const ws = new WebSocket("wss://socket.test/");
        ws.onopen = () => seen.push("open"); ws.onmessage = (e) => seen.push(e.data); ws.onerror = () => seen.push("error");
        const port = sockets.find((port) => port.posts.some((m) => m && m.open));
        const asked = () => port.posts.filter((m) => m.open).length;
        const tick = () => fixture.timers.splice(0).forEach((timer) => timer.callback());
        port.onMessage.fire(port.posts.find((m) => m.open)); tick();
        globalThis.afterItsOwn = asked();
        port.onMessage.fire({ ready: true });
        globalThis.afterReady = asked();
        port.onMessage.fire({ starting: true }); tick(); tick();
        globalThis.afterAnswer = asked();
        port.onMessage.fire({ ready: true });
        port.onMessage.fire({ opened: "" }); port.onMessage.fire({ text: "hello" });
        """)
        drain(js)
        XCTAssertNil(js.exception?.toString())
        XCTAssertEqual(js.evaluateScript("afterItsOwn")?.toInt32(), 2, "its own word back is no answer")
        XCTAssertEqual(js.evaluateScript("afterReady")?.toInt32(), 3, "the port has arrived: at once")
        XCTAssertEqual(js.evaluateScript("afterAnswer")?.toInt32(), 3, "answered, it stops")
        XCTAssertEqual(js.evaluateScript("asked()")?.toInt32(), 3)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(seen)")?.toString(), #"["open","hello"]"#)
    }

    func testWorkerSocketClosedWhileConnectingNeverOpens() throws {
        let js = try workerWithSockets()
        js.evaluateScript("""
        globalThis.seen = [];
        const watch = (ws, name) => { ws.onopen = () => seen.push(name + ":open"); ws.onclose = (e) => seen.push(name + ":close " + e.code); };
        const kept = new WebSocket("wss://socket.test/"), closed = new WebSocket("wss://socket.test/");
        watch(kept, "kept"); watch(closed, "closed");
        closed.close();
        """)
        drain(js)
        // The browser opens both: the close came before the hello, or was lost.
        js.evaluateScript("""
        const [keptPort, closedPort] = sockets.filter((port) => port.posts.some((m) => m && m.open));
        keptPort.onMessage.fire({ opened: "" }); closedPort.onMessage.fire({ opened: "" });
        globalThis.states = [kept.readyState, closed.readyState];
        globalThis.closes = JSON.stringify(closedPort.posts.filter((m) => "close" in m));
        closedPort.onMessage.fire({ closed: 1006, reason: "", clean: false });
        """)
        drain(js)
        XCTAssertNil(js.exception?.toString())
        XCTAssertEqual(js.evaluateScript("JSON.stringify(states)")?.toString(), "[1,2]")
        XCTAssertEqual(js.evaluateScript("closes")?.toString(), #"[{"close":1000,"reason":""},{"close":1000,"reason":""}]"#, "Said again once it opened")
        XCTAssertEqual(js.evaluateScript("JSON.stringify(seen)")?.toString(), #"["kept:open","closed:close 1006"]"#)
        XCTAssertEqual(js.evaluateScript("closed.readyState")?.toInt32(), 3)
    }

    /// The worker as WebKit starts it: `install` at every start. `first` is
    /// what Lun says when asked; nil, it never answers.
    private func workerTold(install first: Bool?) throws -> (heard: String?, told: Bool) {
        let js = try workerWithSockets { """
            const asked = chrome.runtime.sendNativeMessage;
            chrome.runtime.sendNativeMessage = (application, message) =>
              message.api === "background.firstStart" ? \(first.map { "Promise.resolve({ value: \($0) })" } ?? "new Promise(() => {})") : asked(application, message);
            """ }
        js.evaluateScript("""
        globalThis.heard = [];
        const gone = () => heard.push("gone");
        addEventListener("install", (e) => { heard.push("listener"); e.waitUntil(Promise.resolve()); });
        addEventListener("install", gone); removeEventListener("install", gone);
        addEventListener("install", { handleEvent() { heard.push("object"); } });
        oninstall = () => { heard.push("own"); throw new Error("its own mistake"); };
        const waits = [], say = (type) => fixture.handlers[type].forEach((f) => f({ type, waitUntil: (p) => waits.push(p) }));
        say("install");
        """)
        drain(js)
        js.evaluateScript("fixture.timers.filter((t) => t.delay === 3000).forEach((t) => t.callback())")
        drain(js)
        js.evaluateScript("say('activate')")
        drain(js)
        return (js.evaluateScript("heard.join()")?.toString(), js.evaluateScript("fixture.calls.includes('background.wentThroughInstall')")?.toBool() == true)
    }

    /// WebKit says a service worker's `install` at every start of an
    /// extension's worker, Chrome once for each version: Proton Pass's popup
    /// went blank each time its worker had slept.
    func testAWorkerGoesThroughInstallOnce() throws {
        let first = try workerTold(install: true)
        XCTAssertEqual(first.heard, "own,listener,object")
        XCTAssertTrue(first.told, "Lun is told once it is activated")
        let again = try workerTold(install: false)
        XCTAssertEqual(again.heard, "")
        XCTAssertFalse(again.told)
        let silent = try workerTold(install: nil)
        XCTAssertEqual(silent.heard, "own,listener,object", "without an answer it hears it, as before")
    }

    /// A worker's port to an app that it only listens on (Bitwarden's waits
    /// for desktop_proxy to speak first) is asked about as the app first
    /// speaks, so the browser knows it as the worker's: stopped when the
    /// worker starts again, and kept alive meanwhile (#511).
    func testWorkerPortThatOnlyListensIsAskedAboutWhenItsAppSpeaks() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ExtensionWorkerRecovery/shim-harness.js")
        let harness = try String(contentsOf: fixture, encoding: .utf8)
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript("const console = { log() {}, error() {} };\n" + harness)
        // WebKit's ports and events keep their methods on shared
        // prototypes, which is where the shim finds them; the harness's own
        // are plain objects. Listeners are called with the port after the
        // message, as WebKit calls them.
        js.evaluateScript("""
        const fixture = recoveryFixture(false);
        Object.assign(globalThis, fixture.root);
        window = globalThis; top = globalThis;
        class ServiceWorkerGlobalScope { static [Symbol.hasInstance](x) { return x === globalThis; } }
        class PortEvent {
          constructor() { this.listeners = []; }
          addListener(f) { this.listeners.push(f); }
          removeListener(f) { this.listeners = this.listeners.filter((g) => g !== f); }
          hasListener(f) { return this.listeners.includes(f); }
        }
        class Port {
          constructor(name, sender) { this.name = name; this.sender = sender; this.onMessage = new PortEvent(); this.onDisconnect = new PortEvent(); this.posts = []; }
          postMessage(m) { this.posts.push(m); }
          disconnect() {}
          arrive(m) { for (const f of this.onMessage.listeners.slice()) f(m, this); }
        }
        chrome.runtime.connectNative = (name) => new Port(name, null);
        """)
        js.evaluateScript(ExtensionShims.script.replacingOccurrences(of: "__SEARCH_WORKER_GENERATION__", with: "0"))
        XCTAssertNil(js.exception?.toString())
        js.evaluateScript("""
        globalThis.heard = [];
        const app = chrome.runtime.connectNative("com.8bit.bitwarden");
        app.onMessage.addListener((m) => heard.push(m));
        globalThis.quiet = chrome.runtime.connectNative("com.example.quiet");
        quiet.onMessage.addListener(() => {});
        globalThis.page = new Port("from-a-page", { id: "fixture" });
        page.onMessage.addListener((m) => heard.push(m));
        globalThis.before = app.posts.length;
        app.arrive({ command: "connected" });
        page.arrive({ hello: true });
        """)
        drain(js)
        XCTAssertEqual(js.evaluateScript("before")?.toInt32(), 0, "Nothing is said before the app speaks")
        XCTAssertEqual(js.evaluateScript("JSON.stringify(app.posts)")?.toString(), #"[{"__searchNative":"here?"}]"#)
        XCTAssertEqual(js.evaluateScript("quiet.posts.length")?.toInt32(), 0, "A port nothing arrived on is left as it was")
        XCTAssertEqual(js.evaluateScript("page.posts.length")?.toInt32(), 0, "A page's port to the worker is no app's")
        // The browser's answer and its keep-alive never reach the extension;
        // the keep-alive is answered on the port.
        js.evaluateScript("""
        app.arrive({ __searchNative: "here" });
        app.arrive({ __searchNative: "alive" });
        app.arrive({ command: "biometricUnlock" });
        """)
        drain(js)
        XCTAssertNil(js.exception?.toString())
        XCTAssertEqual(js.evaluateScript("JSON.stringify(heard)")?.toString(),
                       #"[{"command":"connected"},{"hello":true},{"command":"biometricUnlock"}]"#)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(app.posts)")?.toString(),
                       #"[{"__searchNative":"here?"},{"__searchNative":"beat"}]"#)
        // What the extension posts once the port is known goes straight on.
        js.evaluateScript(#"app.postMessage({ command: "unlock" });"#)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(app.posts[2])")?.toString(), #"{"command":"unlock"}"#)
    }

    /// WebKit before macOS 26.6 walks a port's listeners in place as it
    /// calls them: one that removes itself while a second is there leaves
    /// an empty slot that WebKit then calls, and the worker's process
    /// crashes. The shim's own listener made every port to an app such a
    /// pair, and 1Password's worker, letting go of a listener on its app's
    /// first word, crashed at each start (#1641). WebKit is given one
    /// listener per port event, whatever the extension and the shim add.
    func testWorkerPortGivesWebKitOneListenerPerEvent() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ExtensionWorkerRecovery/shim-harness.js")
        let harness = try String(contentsOf: fixture, encoding: .utf8)
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript("const console = { log() {}, error() {} };\n" + harness)
        // Events that remove in place and walk to the length they began
        // with, as WebKit 7624.2 does; an empty slot throws where WebKit
        // crashes.
        js.evaluateScript("""
        const fixture = recoveryFixture(false);
        Object.assign(globalThis, fixture.root);
        window = globalThis; top = globalThis;
        class ServiceWorkerGlobalScope { static [Symbol.hasInstance](x) { return x === globalThis; } }
        class PortEvent {
          constructor() { this.listeners = []; }
          addListener(f) { this.listeners.push(f); }
          removeListener(f) { const at = this.listeners.indexOf(f); if (at >= 0) this.listeners.splice(at, 1); }
          hasListener(f) { return this.listeners.includes(f); }
          fire(...args) {
            const end = this.listeners.length;
            for (let i = 0; i < end; i++) {
              const f = this.listeners[i];
              if (typeof f !== "function") throw new Error("WebKit called an empty slot");
              f(...args);
            }
          }
        }
        class Port {
          constructor(name, sender) { this.name = name; this.sender = sender; this.onMessage = new PortEvent(); this.onDisconnect = new PortEvent(); this.posts = []; }
          postMessage(m) { this.posts.push(m); }
          disconnect() {}
          arrive(m) { this.onMessage.fire(m, this); }
        }
        chrome.runtime.connectNative = (name) => new Port(name, null);
        """)
        js.evaluateScript(ExtensionShims.script.replacingOccurrences(of: "__SEARCH_WORKER_GENERATION__", with: "0"))
        XCTAssertNil(js.exception?.toString())
        js.evaluateScript("""
        globalThis.heard = [];
        const app = chrome.runtime.connectNative("com.1password.1password");
        const once = (m, port) => { heard.push("once " + (port === app)); app.onMessage.removeListener(once); };
        const main = (m) => heard.push("main " + JSON.stringify(m));
        app.onMessage.addListener(once);
        app.onMessage.addListener(main);
        app.onMessage.addListener(main);
        app.onDisconnect.addListener(() => heard.push("gone"));
        app.postMessage({ hello: true });
        globalThis.given = [app.onMessage.listeners.length, app.onDisconnect.listeners.length];
        app.arrive({ first: true });
        app.arrive({ __searchNative: "here" });
        app.arrive({ second: true });
        globalThis.has = [app.onMessage.hasListener(once), app.onMessage.hasListener(main)];
        """)
        drain(js)
        XCTAssertNil(js.exception?.toString())
        XCTAssertEqual(js.evaluateScript("JSON.stringify(given)")?.toString(), "[1,1]")
        XCTAssertEqual(js.evaluateScript("JSON.stringify(heard)")?.toString(),
                       #"["once true","main {\"first\":true}","main {\"second\":true}"]"#)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(has)")?.toString(), "[false,true]")
        XCTAssertEqual(js.evaluateScript("JSON.stringify(app.posts)")?.toString(),
                       #"[{"__searchNative":"here?"},{"hello":true}]"#, "Held until the browser answered, then sent")
        js.evaluateScript("app.onDisconnect.fire(app);")
        XCTAssertNil(js.exception?.toString())
        XCTAssertEqual(js.evaluateScript("heard[heard.length - 1]")?.toString(), "gone")
    }

    @MainActor
    func testLiveFixtureParsesWithoutWebKitErrors() async throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ExtensionWorkerRecovery/extension")
        let fixture = try await WKWebExtension(resourceBaseURL: folder)
        XCTAssertTrue(fixture.errors.isEmpty, "The live fixture must not create WebKit manifest errors")
    }

    private func drain(_ js: JSContext) {
        for _ in 0..<40 { js.evaluateScript("void 0") }
        XCTAssertNil(js.exception?.toString())
    }
}
