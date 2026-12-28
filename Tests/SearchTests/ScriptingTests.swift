import AppKit
import XCTest
@testable import Search

/// AppleScript's `current tab`, which a script may also set: one of the
/// window's own tabs comes to the front, and nothing else is taken. And a
/// tab's `URL`, set: that tab goes to a web address, and anything else is
/// refused with the tab as it was. Set by key, as AppleScript's set command
/// does: no Apple event is sent. Tests/script_sets_url.py goes the whole way,
/// from the event to the answer a script gets, on real pages.
@MainActor
final class ScriptingTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    private var made: [(Browser, NSWindow)] = []

    override func tearDown() async throws {
        for (browser, _) in made {
            if Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
            browser.window = nil
            // Nothing of these windows for the next test's to start with:
            // a session left behind comes back as its first tabs.
            Session.write(now: true, space: browser.spaceID, Session.Shape(tabs: [], active: 0))
        }
        made = []
    }

    /// A window with three pages, none loaded, the last one in front.
    private func makeWindow() throws -> (Browser, NSWindow, [Tab]) {
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        let window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        browser.window = window
        Browsers.register(browser)
        made.append((browser, window))
        var tabs: [Tab] = []
        for name in ["one", "two", "three"] {
            let tab = Tab()
            tab.restore(url: try XCTUnwrap(URL(string: "https://\(name).example/")), title: name)
            browser.prepare(tab)
            browser.insert(tab, at: browser.tabs.count)
            tabs.append(tab)
        }
        browser.select(tabs[2])
        return (browser, window, tabs)
    }

    func testSettingTheCurrentTabGoesToIt() throws {
        let (browser, window, tabs) = try makeWindow()
        XCTAssertEqual(browser.activeID, tabs[2].id)
        let listed = window.scriptTabs
        XCTAssertEqual(listed.count, browser.tabs.count)
        let wanted = try XCTUnwrap(browser.tabs.firstIndex { $0 === tabs[0] })

        // As Cocoa scripting sets it: by the key Search.sdef names.
        window.setValue(listed[wanted], forKey: "scriptCurrentTab")
        XCTAssertEqual(browser.activeID, tabs[0].id)
        XCTAssertTrue(Scripting.front(of: window)?.tab === tabs[0])
        XCTAssertEqual(Scripting.front(of: window)?.index, wanted)

        // The tab already in front: nothing to do, and no refusal.
        XCTAssertTrue(Scripting.go(to: window.scriptTabs[wanted], in: window))
        XCTAssertEqual(browser.activeID, tabs[0].id)
    }

    func testOnlyATabOfThatWindowIsTaken() throws {
        let (browser, window, _) = try makeWindow()
        let (other, otherWindow, _) = try makeWindow()
        let front = browser.activeID
        let otherFront = other.activeID
        let rows = (browser.tabs.map(\.id), other.tabs.map(\.id))

        XCTAssertFalse(Scripting.go(to: otherWindow.scriptTabs[0], in: window), "another window's tab")
        XCTAssertFalse(Scripting.go(to: nil, in: window), "missing value")
        XCTAssertEqual(browser.activeID, front)
        XCTAssertEqual(other.activeID, otherFront)
        XCTAssertEqual(browser.tabs.map(\.id), rows.0)
        XCTAssertEqual(other.tabs.map(\.id), rows.1)

        // A window that is no browser's has no tabs to go to.
        let plain = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: false)
        plain.isReleasedWhenClosed = false
        XCTAssertFalse(Scripting.go(to: window.scriptTabs[0], in: plain))
        XCTAssertEqual(browser.activeID, front)
    }

    func testAPrivateTabIsNeverGoneTo() throws {
        let (browser, window, tabs) = try makeWindow()
        let shy = Tab(shy: true)
        shy.restore(url: try XCTUnwrap(URL(string: "https://private.example/")), title: "private")
        browser.prepare(shy)
        browser.insert(shy, at: browser.tabs.count)
        browser.select(shy)
        XCTAssertEqual(browser.activeID, shy.id)
        // In front and private: no current tab, and not among the tabs.
        XCTAssertNil(window.scriptCurrentTab)
        XCTAssertEqual(window.scriptTabs.count, browser.tabs.count - 1)
        XCTAssertFalse(Scripting.shown(in: window).contains { $0 === shy })

        // A script's own stand-in for it is refused: it is not in the list.
        XCTAssertFalse(Scripting.go(to: ScriptTab(shy, index: 0, in: window), in: window))
        XCTAssertEqual(browser.activeID, shy.id)

        // Away from it, to a tab the script was shown, is allowed.
        let listed = window.scriptTabs
        let at = try XCTUnwrap(browser.tabs.filter { !$0.shy }.firstIndex { $0 === tabs[1] })
        XCTAssertTrue(Scripting.go(to: listed[at], in: window))
        XCTAssertEqual(browser.activeID, tabs[1].id)
    }

    // MARK: - a tab's URL, set

    /// A tab as a script gets it, by its place in the window's list.
    private func shown(_ tab: Tab, in window: NSWindow) throws -> ScriptTab {
        let at = try XCTUnwrap(Scripting.shown(in: window).firstIndex { $0 === tab })
        return window.scriptTabs[at]
    }

    func testSettingATabsURLSendsItThereAndLeavesTheRowAsItWas() throws {
        let (browser, window, tabs) = try makeWindow()
        tabs[1].name = "Kept"
        let rows = browser.tabs.map(\.id)
        let named = try shown(tabs[1], in: window)

        // Asleep and out of sight: it wakes there, and stays behind.
        XCTAssertTrue(tabs[1].asleep)
        named.setValue("https://focus.example/session?back=https%3A%2F%2Ftwo.example%2F", forKey: "url")
        XCTAssertEqual(tabs[1].address?.absoluteString, "https://focus.example/session?back=https%3A%2F%2Ftwo.example%2F")
        XCTAssertFalse(tabs[1].asleep)
        XCTAssertEqual(tabs[1].name, "Kept")
        XCTAssertEqual(browser.tabs.map(\.id), rows)
        XCTAssertEqual(browser.activeID, tabs[2].id, "nothing comes to the front")
        XCTAssertTrue(tabs[0].asleep, "nor does another tab wake")
        XCTAssertEqual(tabs[0].address?.host(), "one.example")

        // The one in front goes too.
        XCTAssertTrue(Scripting.send(try shown(tabs[2], in: window), to: " http://focus.example/ "))
        XCTAssertEqual(tabs[2].address?.absoluteString, "http://focus.example/")
        XCTAssertEqual(browser.activeID, tabs[2].id)
    }

    func testOnlyAWebAddressIsTaken() throws {
        for text in ["http://example.com", "https://example.com/a?b=c#d", "HTTPS://Example.com/", "https://example.com:8080/"] {
            XCTAssertNotNil(Scripting.address(text), text)
        }
        let (browser, window, tabs) = try makeWindow()
        let named = try shown(tabs[0], in: window)
        for text in ["javascript:alert(1)", "JavaScript:alert(1)", "file:///etc/hosts", "data:text/html,hi",
                     "about:blank", "lun://settings", "search://settings", "chrome-extension://abcdef/page.html",
                     "webkit-extension://abcdef/page.html", "blob:https://example.com/1", "view-source:https://example.com/",
                     "ftp://example.com/", "https://", "http:///path", "example.com", "", " "] {
            XCTAssertNil(Scripting.address(text), text)
            XCTAssertEqual(Scripting.refusal(named, to: text), "The URL of a tab can only be set to an http or https address.", text)
            named.setValue(text, forKey: "url")
            XCTAssertFalse(Scripting.send(named, to: text), text)
            XCTAssertEqual(tabs[0].address?.absoluteString, "https://one.example/", text)
            XCTAssertTrue(tabs[0].asleep, text)
            XCTAssertNil(tabs[0].page, text)
        }
        XCTAssertEqual(browser.activeID, tabs[2].id)
    }

    func testAPrivateTabIsNeverSentAnywhere() throws {
        let (browser, window, tabs) = try makeWindow()
        let shy = Tab(shy: true)
        shy.restore(url: try XCTUnwrap(URL(string: "https://private.example/")), title: "private")
        browser.prepare(shy)
        browser.insert(shy, at: browser.tabs.count - 1)
        XCTAssertFalse(window.scriptTabs.contains { $0.url.contains("private") }, "nor is it one a script can read")
        // A script's own stand-in for it is refused: it is not in the list.
        let named = ScriptTab(shy, index: 0, in: window)
        XCTAssertNotNil(Scripting.refusal(named, to: "https://focus.example/"))
        named.setValue("https://focus.example/", forKey: "url")
        XCTAssertEqual(shy.address?.host(), "private.example")
        // The number a script counts by passes it over: the tab after it is
        // the one that goes.
        let after = try XCTUnwrap(window.scriptTabs.last)
        after.setValue("https://focus.example/", forKey: "url")
        XCTAssertEqual(tabs[2].address?.host(), "focus.example")
        XCTAssertEqual(shy.address?.host(), "private.example")

        let secret = Browser(record: WindowRecord(), privately: true)
        let hidden = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: false)
        hidden.isReleasedWhenClosed = false
        secret.window = hidden
        Browsers.register(secret)
        made.append((secret, hidden))
        let inside = Tab(shy: true)
        inside.restore(url: try XCTUnwrap(URL(string: "https://private.example/")), title: "private")
        secret.prepare(inside)
        secret.insert(inside, at: secret.tabs.count)
        XCTAssertTrue(hidden.scriptTabs.isEmpty, "a private window lists none")
        XCTAssertFalse(Scripting.send(ScriptTab(inside, index: 0, in: hidden), to: "https://focus.example/"))
        XCTAssertEqual(inside.address?.host(), "private.example")
    }

    func testAnAgentsTabIsNeverSentAnywhere() throws {
        let (browser, window, _) = try makeWindow()
        let page = try XCTUnwrap(URL(string: "https://agent.example/"))
        for tab in [browser.benchOpen(page), browser.benchOpen(page, agent: true)] {
            let named = try shown(tab, in: window)
            XCTAssertEqual(Scripting.refusal(named, to: "https://focus.example/"), "A coding agent's tab can't be sent anywhere by a script.")
            named.setValue("https://focus.example/", forKey: "url")
            XCTAssertEqual(tab.address, page)
        }
    }

    func testATabGoneFromItsWindowIsNeverSentAnywhere() throws {
        let (browser, window, tabs) = try makeWindow()
        let (_, otherWindow, others) = try makeWindow()
        // Another window's tab, said to be in this one.
        let wrong = ScriptTab(others[0], index: 0, in: window)
        XCTAssertNotNil(Scripting.refusal(wrong, to: "https://focus.example/"))
        wrong.setValue("https://focus.example/", forKey: "url")
        XCTAssertEqual(others[0].address?.host(), "one.example")
        XCTAssertNil(Scripting.refusal(try shown(others[0], in: otherWindow), to: "https://focus.example/"))

        // Closed since the script got hold of it.
        let named = try shown(tabs[0], in: window)
        browser.close(tabs[0])
        XCTAssertFalse(Scripting.send(named, to: "https://focus.example/"))
        XCTAssertEqual(tabs[0].address?.host(), "one.example")
    }

    func testAnEmptyTabWithWordsTypedInItKeepsThem() throws {
        let (browser, window, _) = try makeWindow()
        let blank = Tab()
        browser.prepare(blank)
        browser.insert(blank, at: browser.tabs.count)
        let named = try shown(blank, in: window)
        // Behind another tab, and then in front, where the field has them.
        blank.draft = "half a thought"
        XCTAssertFalse(Scripting.send(named, to: "https://focus.example/"))
        XCTAssertEqual(blank.draft, "half a thought")
        browser.select(blank)
        XCTAssertEqual(browser.typed, "half a thought")
        XCTAssertFalse(Scripting.send(named, to: "https://focus.example/"))
        XCTAssertEqual(browser.typed, "half a thought")
        XCTAssertTrue(blank.isBlank)

        browser.typed = ""
        XCTAssertTrue(Scripting.send(named, to: "https://focus.example/"))
        XCTAssertEqual(blank.address?.host(), "focus.example")
        XCTAssertFalse(browser.editing, "the field doesn't stay up over the page")
        XCTAssertEqual(browser.activeID, blank.id)

        // Words in the field over a page are for the field: the page goes.
        browser.typed = "half a thought"
        XCTAssertNil(Scripting.refusal(named, to: "https://focus.example/two"))
        browser.typed = ""
    }

    private static let page = LocalPageServer.Page(type: "text/html", body: "<!doctype html><title>Page</title>")

    func testASleepingTabWakesThereWithItsHistoryBehindIt() async throws {
        let server = try LocalPageServer(["/one": Self.page, "/two": Self.page, "/focus": Self.page])
        defer { server.stop() }
        let (browser, window, _) = try makeWindow()
        let tab = SleepFixture.tab(in: browser)
        try await SleepFixture.open(server.url("/one"), in: tab)
        try await SleepFixture.open(server.url("/two"), in: tab)
        _ = try await tab.web.evaluateJavaScript("sessionStorage.setItem('step', 'draft')")
        let outcome = await SleepFixture.sleep(tab, in: browser)
        XCTAssertEqual(outcome, "asleep")

        var before = tab.documentGeneration
        XCTAssertTrue(Scripting.send(try shown(tab, in: window), to: server.url("/focus").absoluteString))
        XCTAssertTrue(tab.loading, "on its way from the start")
        try await SleepFixture.arrived(tab, at: server.url("/focus"), after: before)
        XCTAssertEqual(tab.web.backForwardList.backList.map(\.url), [server.url("/one"), server.url("/two")])
        XCTAssertEqual(server.requests.filter { $0 == "/two" }.count, 1, "the page it slept on isn't loaded on the way")
        XCTAssertTrue(tab.canGoBack)

        before = tab.documentGeneration
        tab.back()
        try await SleepFixture.arrived(tab, at: server.url("/two"), after: before)
        let step = try await SleepFixture.value("sessionStorage.getItem('step')", in: tab, until: "draft")
        XCTAssertEqual(step, "draft", "what the page had kept is there for it")
    }

    /// Where a script sent a sleeping tab didn't answer: Back brings the
    /// page it slept on, which the tab's new view never had under it.
    func testBackFromAnAddressThatNeverCameWakesThePageItSleptOn() async throws {
        let server = try LocalPageServer(["/one": Self.page])
        defer { server.stop() }
        let gone = try LocalPageServer([:])
        let nowhere = gone.url("/focus")
        gone.stop()
        let (browser, window, _) = try makeWindow()
        let tab = SleepFixture.tab(in: browser)
        try await SleepFixture.open(server.url("/one"), in: tab)
        let outcome = await SleepFixture.sleep(tab, in: browser)
        XCTAssertEqual(outcome, "asleep")
        XCTAssertTrue(Scripting.send(try shown(tab, in: window), to: nowhere.absoluteString))
        for _ in 0..<500 where tab.failure == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(tab.failure)
        XCTAssertTrue(tab.canGoBack)

        let before = tab.documentGeneration
        tab.back()
        XCTAssertNil(tab.failure)
        try await SleepFixture.arrived(tab, at: server.url("/one"), after: before)
    }

    /// A focus app looks again every second or so. A page on its way there
    /// isn't started over.
    func testAskedAgainOnItsWayIsNotStartedOver() async throws {
        var slow = Self.page
        slow.breaksOff = 1
        slow.holds = 3
        let server = try LocalPageServer(["/one": Self.page, "/slow": slow])
        defer { server.stop() }
        let (browser, window, _) = try makeWindow()
        let tab = SleepFixture.tab(in: browser)
        try await SleepFixture.open(server.url("/one"), in: tab)
        let named = try shown(tab, in: window)
        XCTAssertTrue(Scripting.send(named, to: server.url("/slow").absoluteString))
        for _ in 0..<100 where !server.requests.contains("/slow") { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(tab.loading)
        for _ in 0..<3 {
            XCTAssertTrue(Scripting.send(named, to: server.url("/slow").absoluteString))
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(server.requests.filter { $0 == "/slow" }.count, 1)
    }

    /// Asleep, a tab says where it will wake, not the page it last had on
    /// screen: another window may have taken the tab elsewhere since.
    func testASleepingTabSaysWhereItWillWake() async throws {
        let server = try LocalPageServer(["/one": Self.page])
        defer { server.stop() }
        let (browser, window, _) = try makeWindow()
        let tab = SleepFixture.tab(in: browser)
        try await SleepFixture.open(server.url("/one"), in: tab)
        let outcome = await SleepFixture.sleep(tab, in: browser)
        XCTAssertEqual(outcome, "asleep")
        XCTAssertEqual(try shown(tab, in: window).url, server.url("/one").absoluteString)
        tab.restore(url: server.url("/two"), title: "Two")
        XCTAssertEqual(try shown(tab, in: window).url, server.url("/two").absoluteString)
        XCTAssertEqual(try shown(tab, in: window).name, "Two")
    }

    /// The dictionary says what the code does: `current tab` and a tab's
    /// `URL` can be set, there is a `set` to set them with, and everything
    /// else is to read.
    func testTheDictionaryLetsCurrentTabAndATabsURLBeSet() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sdef = try XMLDocument(contentsOf: root.appendingPathComponent("Search.sdef"))
        let properties = try sdef.nodes(forXPath: "//property").compactMap { $0 as? XMLElement }
        let writable = properties.filter { $0.attribute(forName: "access")?.stringValue != "r" }
        XCTAssertEqual(writable.map { $0.attribute(forName: "name")?.stringValue }, ["current tab", "URL"])
        XCTAssertTrue(writable.allSatisfy { $0.attribute(forName: "access")?.stringValue == "rw" })
        let keys = try sdef.nodes(forXPath: "//property[@name='current tab' or @name='URL']/cocoa/@key").compactMap(\.stringValue)
        XCTAssertEqual(keys, ["scriptCurrentTab", "url"])
        // Under the same code as Safari's, which a compiled script asks by.
        XCTAssertEqual(try sdef.nodes(forXPath: "//property[@name='URL']/@code").first?.stringValue, "pURL")
        let commands = try sdef.nodes(forXPath: "//command/cocoa/@class").compactMap(\.stringValue)
        XCTAssertEqual(Set(commands), ["NSCountCommand", "NSSetCommand"])
        let elements = try sdef.nodes(forXPath: "//element/@access").compactMap(\.stringValue)
        XCTAssertTrue(elements.allSatisfy { $0 == "r" })
    }
}
