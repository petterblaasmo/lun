import JavaScriptCore
import XCTest
@testable import Search

/// The shim's tab group, idle and download events (chrome.tabGroups.onCreated/
/// onRemoved/onUpdated, chrome.idle.onStateChanged, chrome.downloads.onCreated/
/// onChanged) come from the browser,
/// over a native port, and from no timer: nothing listening, nothing open and
/// nothing scheduled, and not a call asking after groups or idleness.
@available(macOS 15.4, *)
final class ExtensionWatchShimTests: XCTestCase {
    /// The whole shim, as a page of the extension runs it, with a browser
    /// that answers the group calls from `groupList` and records every
    /// native port, native call and interval.
    private func page() throws -> JSContext {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ExtensionWorkerRecovery/shim-harness.js")
        let harness = try String(contentsOf: fixture, encoding: .utf8)
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript("const console = { log() {}, error() {} };\n" + harness)
        js.evaluateScript(#"""
        const fixture = recoveryFixture(false);
        Object.assign(globalThis, fixture.root);
        window = globalThis; top = globalThis;
        globalThis.groupList = [{ id: 1, title: "Reading", collapsed: false, color: "grey" }];
        globalThis.downloadNumber = 40;
        globalThis.downloadAnswer = Promise.resolve();
        globalThis.runTimers = () => fixture.timers.splice(0).forEach((t) => t.delay ? fixture.timers.push(t) : t.callback());
        globalThis.ports = [];
        globalThis.intervals = [];
        // The page's 20 s ping that keeps its worker up (#1161) is not one
        // of the timers these tests look for.
        globalThis.setInterval = (f, ms) => { if (ms !== 20000) intervals.push({ f, ms }); return intervals.length + 1; };
        globalThis.clearInterval = () => {};
        chrome.runtime.connectNative = (name) => { const port = fixture.makePort(); port.name = name; ports.push(port); return port; };
        chrome.runtime.sendNativeMessage = (app, message) => {
          fixture.calls.push(message.api);
          if (message.api === "tabGroups.query") return Promise.resolve({ value: JSON.parse(JSON.stringify(groupList)) });
          if (message.api === "tabGroups.update") {
            const [id, props] = message.args;
            groupList = groupList.map((g) => g.id === id ? Object.assign({}, g, props) : g);
            return Promise.resolve({ value: groupList.find((g) => g.id === id) });
          }
          if (message.api === "downloads.download") return downloadAnswer.then(() => ({ value: ++downloadNumber }));
          return Promise.resolve({ value: false });
        };
        globalThis.portsNamed = (name) => ports.filter((p) => p.name === name);
        globalThis.callsTo = (prefix) => fixture.calls.filter((c) => c.startsWith(prefix)).length;
        """#)
        js.evaluateScript(ExtensionShims.script.replacingOccurrences(of: "__SEARCH_WORKER_GENERATION__", with: "0"))
        XCTAssertNil(js.exception?.toString())
        return js
    }

    private func drain(_ js: JSContext) {
        for _ in 0..<40 { js.evaluateScript("void 0") }
        XCTAssertNil(js.exception?.toString())
    }

    func testNothingRunsForGroupsWhileNobodyListens() throws {
        let js = try page()
        drain(js)
        XCTAssertEqual(js.evaluateScript("ports.length")?.toInt32(), 0)
        XCTAssertEqual(js.evaluateScript("intervals.length")?.toInt32(), 0)
        XCTAssertEqual(js.evaluateScript("callsTo('tabGroups.')")?.toInt32(), 0)
    }

    func testGroupChangesReachAListenerFromTheBrowserWithoutATimer() throws {
        let js = try page()
        js.evaluateScript(#"""
        globalThis.seen = [];
        chrome.tabGroups.onCreated.addListener((g) => seen.push("created:" + g.title));
        chrome.tabGroups.onUpdated.addListener((g) => seen.push("updated:" + g.title));
        chrome.tabGroups.onRemoved.addListener((g) => seen.push("removed:" + g.title));
        """#)
        drain(js)
        XCTAssertEqual(js.evaluateScript("intervals.length")?.toInt32(), 0, "no 3 s timer asking after groups")
        XCTAssertEqual(js.evaluateScript("portsNamed('search.groups').length")?.toInt32(), 1, "one port, however many events")
        XCTAssertEqual(js.evaluateScript("JSON.stringify(portsNamed('search.groups')[0].posts[0])")?.toString(),
                       #"{"listen":true,"worker":false}"#)
        XCTAssertEqual(js.evaluateScript("callsTo('tabGroups.query')")?.toInt32(), 1, "the groups as they were, once")

        // The browser says the port has arrived, then answers the hello: the
        // groups are looked at again in case something changed before then.
        js.evaluateScript("portsNamed('search.groups')[0].onMessage.fire({ ready: true });")
        XCTAssertEqual(js.evaluateScript("portsNamed('search.groups')[0].posts.length")?.toInt32(), 2, "the hello, again")
        js.evaluateScript("portsNamed('search.groups')[0].onMessage.fire({ listening: true });")
        js.evaluateScript("portsNamed('search.groups')[0].onMessage.fire({ listening: true });")
        drain(js)
        XCTAssertEqual(js.evaluateScript("callsTo('tabGroups.query')")?.toInt32(), 2, "an answer repeated is looked at once")
        XCTAssertEqual(js.evaluateScript("JSON.stringify(seen)")?.toString(), "[]", "nothing changed yet")

        // Search renames one group and makes another.
        js.evaluateScript(#"""
        groupList = [{ id: 1, title: "Later", collapsed: true, color: "grey" }, { id: 2, title: "Work", collapsed: false, color: "grey" }];
        portsNamed('search.groups')[0].onMessage.fire({ changed: true });
        """#)
        drain(js)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(seen)")?.toString(), #"["updated:Later","created:Work"]"#)

        // And removes one.
        js.evaluateScript("""
        seen.length = 0;
        groupList = [{ id: 2, title: "Work", collapsed: false, color: "grey" }];
        portsNamed('search.groups')[0].onMessage.fire({ changed: true });
        """)
        drain(js)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(seen)")?.toString(), #"["removed:Later"]"#)
        XCTAssertEqual(js.evaluateScript("intervals.length")?.toInt32(), 0)
    }

    /// What a worker posts in a port's first moments can come back to its own
    /// listeners instead of reaching the browser (seen in a live probe): the
    /// hello, sent back, is not the browser's answer, and it goes on being said
    /// until the browser's own word comes.
    func testAHelloSentBackIsNoAnswerAndTheHelloGoesOnUntilAnswered() throws {
        let js = try page()
        js.evaluateScript(#"""
        chrome.tabGroups.onUpdated.addListener(() => {});
        chrome.idle.onStateChanged.addListener(() => {});
        globalThis.sayAgain = () => fixture.timers.slice(-1)[0].callback();
        globalThis.groupsPort = portsNamed('search.groups')[0];
        globalThis.idlePort = portsNamed('search.idle')[0];
        groupsPort.onMessage.fire({ listen: true, worker: false });
        idlePort.onMessage.fire({ listen: true, worker: false, every: 60 });
        """#)
        drain(js)
        XCTAssertEqual(js.evaluateScript("callsTo('tabGroups.query')")?.toInt32(), 1, "no reason to look again")
        js.evaluateScript("const before = idlePort.posts.length; sayAgain(); globalThis.grew = idlePort.posts.length - before;")
        XCTAssertEqual(js.evaluateScript("grew")?.toInt32(), 1, "still saying hello")
        // The browser's word, and the saying stops.
        js.evaluateScript("idlePort.onMessage.fire({ listening: true });")
        drain(js)
        js.evaluateScript("const after = idlePort.posts.length; sayAgain(); globalThis.grew = idlePort.posts.length - after;")
        XCTAssertEqual(js.evaluateScript("grew")?.toInt32(), 0, "answered, it stops")
    }

    func testAnExtensionsOwnGroupChangeIsToldAtOnce() throws {
        let js = try page()
        js.evaluateScript(#"""
        globalThis.seen = [];
        chrome.tabGroups.onUpdated.addListener((g) => seen.push(g.title));
        chrome.tabGroups.update(1, { title: "Mine" });
        """#)
        drain(js)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(seen)")?.toString(), #"["Mine"]"#)
    }

    func testTheGroupsPortClosesWithTheLastListener() throws {
        let js = try page()
        js.evaluateScript(#"""
        globalThis.first = () => {}; globalThis.second = () => {};
        chrome.tabGroups.onUpdated.addListener(first);
        chrome.tabGroups.onCreated.addListener(second);
        """#)
        drain(js)
        js.evaluateScript("chrome.tabGroups.onUpdated.removeListener(first);")
        XCTAssertEqual(js.evaluateScript("portsNamed('search.groups')[0].disconnects")?.toInt32(), 0, "one still listens")
        js.evaluateScript("chrome.tabGroups.onCreated.removeListener(second);")
        XCTAssertEqual(js.evaluateScript("portsNamed('search.groups')[0].disconnects")?.toInt32(), 1)
        // What the browser says after that is not looked at.
        let asked = js.evaluateScript("callsTo('tabGroups.query')")?.toInt32()
        js.evaluateScript("portsNamed('search.groups')[0].onMessage.fire({ changed: true });")
        drain(js)
        XCTAssertEqual(js.evaluateScript("callsTo('tabGroups.query')")?.toInt32(), asked)
        // A listener again opens a port again.
        js.evaluateScript("chrome.tabGroups.onRemoved.addListener(() => {});")
        XCTAssertEqual(js.evaluateScript("portsNamed('search.groups').length")?.toInt32(), 2)
        XCTAssertEqual(js.evaluateScript("intervals.length")?.toInt32(), 0)
    }

    func testNothingRunsForIdlenessWhileNobodyListens() throws {
        let js = try page()
        drain(js)
        XCTAssertEqual(js.evaluateScript("portsNamed('search.idle').length")?.toInt32(), 0)
        XCTAssertEqual(js.evaluateScript("intervals.length")?.toInt32(), 0)
        XCTAssertEqual(js.evaluateScript("callsTo('idle.')")?.toInt32(), 0)
    }

    func testIdleStatesComeFromTheBrowserWithoutAnIntervalOrACall() throws {
        let js = try page()
        js.evaluateScript(#"""
        globalThis.states = [];
        globalThis.listener = (s) => states.push(s);
        chrome.idle.onStateChanged.addListener(listener);
        chrome.idle.setDetectionInterval(30);
        """#)
        drain(js)
        XCTAssertEqual(js.evaluateScript("intervals.length")?.toInt32(), 0, "no 15 s timer")
        XCTAssertEqual(js.evaluateScript("callsTo('idle.')")?.toInt32(), 0, "nobody asks the browser")
        XCTAssertEqual(js.evaluateScript("portsNamed('search.idle').length")?.toInt32(), 1)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(portsNamed('search.idle')[0].posts[0])")?.toString(),
                       #"{"listen":true,"worker":false,"every":60}"#)

        // A new detection interval goes to the browser on the port already open.
        XCTAssertEqual(js.evaluateScript("JSON.stringify(portsNamed('search.idle')[0].posts.slice(-1)[0])")?.toString(),
                       #"{"listen":true,"worker":false,"every":30}"#)
        js.evaluateScript("chrome.idle.setDetectionInterval(5);")
        XCTAssertEqual(js.evaluateScript("portsNamed('search.idle')[0].posts.slice(-1)[0].every")?.toInt32(), 15, "never under 15 s, as in Chrome")

        // The Mac goes quiet, locks, and is used again; one word repeated
        // is not told twice, and "active" as it began is not news.
        js.evaluateScript(#"""
        const port = portsNamed('search.idle')[0];
        port.onMessage.fire({ state: "active" });
        port.onMessage.fire({ state: "idle" });
        port.onMessage.fire({ state: "idle" });
        port.onMessage.fire({ state: "locked" });
        port.onMessage.fire({ state: "active" });
        """#)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(states)")?.toString(), #"["idle","locked","active"]"#)
    }

    func testTheIdlePortClosesWithTheLastListener() throws {
        let js = try page()
        js.evaluateScript(#"""
        globalThis.a = () => {}; globalThis.b = () => {};
        chrome.idle.onStateChanged.addListener(a);
        chrome.idle.onStateChanged.addListener(b);
        chrome.idle.onStateChanged.removeListener(a);
        """#)
        XCTAssertEqual(js.evaluateScript("portsNamed('search.idle')[0].disconnects")?.toInt32(), 0)
        js.evaluateScript("chrome.idle.onStateChanged.removeListener(b);")
        XCTAssertEqual(js.evaluateScript("portsNamed('search.idle')[0].disconnects")?.toInt32(), 1)
        XCTAssertEqual(js.evaluateScript("portsNamed('search.idle').length")?.toInt32(), 1, "one port for two listeners")
        XCTAssertEqual(js.evaluateScript("intervals.length")?.toInt32(), 0)
    }

    // MARK: the side panel

    func testTheSidePanelHasChromesLaterMembers() throws {
        let js = try page()
        XCTAssertEqual(js.evaluateScript("""
        [typeof chrome.sidePanel.getLayout, typeof chrome.sidePanel.onOpened.addListener,
         typeof chrome.sidePanel.onClosed.addListener, typeof chrome.sidePanel.onOpened.hasListener].join()
        """)?.toString(), "function,function,function,function")
        js.evaluateScript("chrome.sidePanel.getLayout();")
        drain(js)
        XCTAssertEqual(js.evaluateScript("callsTo('sidePanel.getLayout')")?.toInt32(), 1, "the browser says which side")
        XCTAssertEqual(js.evaluateScript("portsNamed('search.panel').length")?.toInt32(), 0, "nobody listens, no port")
    }

    func testThePanelOpeningAndClosingAreToldAsChromeTellsThem() throws {
        let js = try page()
        js.evaluateScript(#"""
        globalThis.seen = [];
        chrome.windows = {
          getAll: () => Promise.resolve([{ id: 7, left: 10, top: 21, width: 800, height: 600 },
                                         { id: 9, left: 400, top: 40, width: 800, height: 600 }]),
          getLastFocused: () => Promise.resolve({ id: 9 }),
        };
        chrome.tabs = { get: (id) => id === 42 ? Promise.resolve({ id: 42, windowId: 9 }) : Promise.reject(new Error("No tab")) };
        chrome.sidePanel.onOpened.addListener((info) => seen.push("opened " + JSON.stringify(info)));
        chrome.sidePanel.onClosed.addListener((info) => seen.push("closed " + JSON.stringify(info)));
        globalThis.panelPort = portsNamed('search.panel')[0];
        """#)
        XCTAssertEqual(js.evaluateScript("portsNamed('search.panel').length")?.toInt32(), 1, "one port for both events")
        XCTAssertEqual(js.evaluateScript("JSON.stringify(panelPort.posts[0])")?.toString(), #"{"listen":true,"worker":false}"#)
        js.evaluateScript("panelPort.onMessage.fire({ listening: true });")
        drain(js)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(seen)")?.toString(), "[]", "the browser's answer is not news")

        // The window's own panel: its number found from the frame the
        // browser gives, a point or two out. No tab named, none told.
        js.evaluateScript(#"""
        panelPort.onMessage.fire({ opened: { path: "panel.html", w: { left: 10, top: 20, width: 800, height: 600 } } });
        """#)
        drain(js)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(seen)")?.toString(), #"["opened {\"path\":\"panel.html\",\"windowId\":7}"]"#)

        // It gives way to a tab's own panel: closed first, then opened, and
        // the tab's window is the window.
        js.evaluateScript(#"""
        seen.length = 0;
        panelPort.onMessage.fire({ closed: { path: "panel.html", w: { left: 10, top: 20, width: 800, height: 600 } } });
        panelPort.onMessage.fire({ opened: { path: "panel.html?for=a", tabId: 42, w: { left: 10, top: 20, width: 800, height: 600 } } });
        """#)
        drain(js)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(seen)")?.toString(),
                       #"["closed {\"path\":\"panel.html\",\"windowId\":7}","opened {\"path\":\"panel.html?for=a\",\"windowId\":9,\"tabId\":42}"]"#)

        // A tab since closed, in a window no frame answers to: the window in front.
        js.evaluateScript(#"""
        seen.length = 0;
        panelPort.onMessage.fire({ closed: { path: "panel.html?for=a", tabId: 5, w: { left: 0, top: 0, width: 1, height: 1 } } });
        """#)
        drain(js)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(seen)")?.toString(),
                       #"["closed {\"path\":\"panel.html?for=a\",\"windowId\":9,\"tabId\":5}"]"#)
    }

    func testThePanelPortClosesWithTheLastListener() throws {
        let js = try page()
        js.evaluateScript(#"""
        globalThis.a = () => {}; globalThis.b = () => {};
        chrome.sidePanel.onOpened.addListener(a);
        chrome.sidePanel.onClosed.addListener(b);
        chrome.sidePanel.onOpened.removeListener(a);
        """#)
        XCTAssertEqual(js.evaluateScript("portsNamed('search.panel')[0].disconnects")?.toInt32(), 0, "one still listens")
        js.evaluateScript("chrome.sidePanel.onClosed.removeListener(b);")
        XCTAssertEqual(js.evaluateScript("portsNamed('search.panel')[0].disconnects")?.toInt32(), 1)
        XCTAssertEqual(js.evaluateScript("portsNamed('search.panel').length")?.toInt32(), 1)
    }

    // MARK: downloads

    /// Two at once, each with the number its download was given: SingleFile's
    /// way, which listens once it has the number. Neither is asked after.
    func testTwoDownloadsAtOnceEachHearTheirOwnEnd() throws {
        let js = try page()
        js.evaluateScript(#"""
        globalThis.seen = [];
        globalThis.save = (name) => chrome.downloads.download({ url: "https://a.example/" + name }).then((id) => {
          seen.push(name + " is " + id);
          chrome.downloads.onChanged.addListener((delta) => {
            if (delta.id === id && delta.state) seen.push(name + " " + delta.state.current + (delta.error ? " " + delta.error.current : ""));
          });
        });
        save("slow"); save("quick");
        """#)
        drain(js)
        js.evaluateScript("runTimers();")
        XCTAssertEqual(js.evaluateScript("JSON.stringify(seen)")?.toString(), #"["slow is 41","quick is 42"]"#)
        XCTAssertEqual(js.evaluateScript("portsNamed('search.downloads').length")?.toInt32(), 1, "one port for both")
        js.evaluateScript("globalThis.downloads = portsNamed('search.downloads')[0]; downloads.onMessage.fire({ ready: true });")
        XCTAssertEqual(js.evaluateScript("JSON.stringify(downloads.posts.slice(-1)[0])")?.toString(),
                       #"{"listen":true,"worker":false,"own":[41,42]}"#, "the browser is told what is waited for")
        js.evaluateScript(#"""
        seen.length = 0;
        downloads.onMessage.fire({ listening: true });
        downloads.onMessage.fire({ changed: { id: 41, filename: { previous: "", current: "/d/slow" } } });
        downloads.onMessage.fire({ changed: { id: 42, state: { previous: "in_progress", current: "complete" } } });
        downloads.onMessage.fire({ changed: { id: 41, state: { previous: "in_progress", current: "interrupted" }, error: { current: "NETWORK_FAILED" } } });
        """#)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(seen)")?.toString(), #"["quick complete","slow interrupted NETWORK_FAILED"]"#)
        XCTAssertEqual(js.evaluateScript("callsTo('downloads.search')")?.toInt32(), 0, "nobody asks whether it is done")
        XCTAssertEqual(js.evaluateScript("intervals.length")?.toInt32(), 0)
    }

    /// A small file is saved before the port to hear of it is open: the
    /// browser says its end again, and it is told once.
    func testAnEndThatCameBeforeAnyoneListenedIsToldOnce() throws {
        let js = try page()
        js.evaluateScript(#"""
        globalThis.seen = [];
        chrome.downloads.download({ url: "https://a.example/small" }).then((id) => {
          chrome.downloads.onChanged.addListener((delta) => seen.push(delta.id + " " + delta.state.current));
        });
        """#)
        drain(js)
        js.evaluateScript(#"""
        runTimers();
        const port = portsNamed("search.downloads")[0];
        const end = { changed: { id: 41, state: { previous: "in_progress", current: "complete" } }, again: true };
        port.onMessage.fire({ listening: true });
        port.onMessage.fire(end);
        port.onMessage.fire({ listening: true });
        port.onMessage.fire(end);
        // Said of a download this page never asked for: not its to catch up on.
        port.onMessage.fire({ changed: { id: 7, state: { previous: "in_progress", current: "complete" } }, again: true });
        """#)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(seen)")?.toString(), #"["41 complete"]"#)
    }

    /// The end of a download can reach a page that listens already before
    /// the number does. It waits for it, as the page couldn't know its own.
    func testAnEndIsToldAfterTheNumberItGoesBy() throws {
        let js = try page()
        js.evaluateScript(#"""
        globalThis.seen = [];
        chrome.downloads.onCreated.addListener((item) => seen.push("created " + item.id));
        chrome.downloads.onChanged.addListener((delta) => seen.push("changed " + delta.id));
        globalThis.downloads = portsNamed("search.downloads")[0];
        downloads.onMessage.fire({ listening: true });
        globalThis.answer = null;
        downloadAnswer = new Promise((r) => { answer = r; });
        chrome.downloads.download({ url: "data:text/plain,hi" }, (id) => seen.push("mine is " + id));
        """#)
        drain(js)
        js.evaluateScript(#"""
        downloads.onMessage.fire({ created: { id: 41 } });
        downloads.onMessage.fire({ changed: { id: 41, state: { previous: "in_progress", current: "complete" } } });
        """#)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(seen)")?.toString(), "[]")
        js.evaluateScript("answer();")
        drain(js)
        js.evaluateScript("runTimers();")
        XCTAssertEqual(js.evaluateScript("JSON.stringify(seen)")?.toString(), #"["mine is 41","created 41","changed 41"]"#)
        // Yours, that it didn't ask for, is told at once, as Chrome does.
        js.evaluateScript("seen.length = 0; downloads.onMessage.fire({ created: { id: 42 } });")
        XCTAssertEqual(js.evaluateScript("JSON.stringify(seen)")?.toString(), #"["created 42"]"#)
    }

    func testTheDownloadsPortIsOpenOnlyWhileSomeoneListens() throws {
        let js = try page()
        js.evaluateScript("chrome.downloads.download({ url: 'https://a.example/a' });")
        drain(js)
        js.evaluateScript("runTimers();")
        XCTAssertEqual(js.evaluateScript("portsNamed('search.downloads').length")?.toInt32(), 0)
        js.evaluateScript(#"""
        globalThis.a = () => {}; globalThis.b = () => {};
        chrome.downloads.onCreated.addListener(a);
        chrome.downloads.onChanged.addListener(b);
        chrome.downloads.onCreated.removeListener(a);
        """#)
        XCTAssertEqual(js.evaluateScript("portsNamed('search.downloads')[0].disconnects")?.toInt32(), 0, "one still listens")
        js.evaluateScript("chrome.downloads.onChanged.removeListener(b);")
        XCTAssertEqual(js.evaluateScript("portsNamed('search.downloads')[0].disconnects")?.toInt32(), 1)
        XCTAssertEqual(js.evaluateScript("portsNamed('search.downloads').length")?.toInt32(), 1)
    }
}
