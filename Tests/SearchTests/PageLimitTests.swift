import AppKit
import WebKit
import XCTest
@testable import Search

/// The ceiling on what open pages hold together (PageLimit): past it the
/// pages used longest ago sleep, over every window, until the ones left are
/// under it, and what must stay awake stays, however far over it is. What
/// each process holds is made up here, a hundred megabytes a page; the pages
/// and their processes are real.
@MainActor
final class PageLimitTests: XCTestCase {
    private var browser: Browser!
    private var other: Browser!
    private var mine: Set<pid_t> = []
    private var windows: [NSWindow] = []
    private let notifying = SiteNotifications.key("https://notify.example")

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        Store.settings.removeObject(forKey: "sleep.limit")
        browser = Browser(record: WindowRecord())
        other = Browser(record: WindowRecord())
        // The passes here are the test's own, never the minute's.
        PageLimit.timer?.fireDate = .distantFuture
        Browsers.register(browser)
        Browsers.register(other)
        browser.prefs.sleepsTabs = true
        browser.prefs.siteNotifications = true
        browser.prefs.keepsSitesAwake = false
        browser.prefs.awakeSites = []
        mine = []
    }

    override func tearDown() {
        AgentControl.shared.showForTest(nil)
        for done in AgentDone.shared.dones(in: browser) { AgentDone.shared.close(done) }
        for page in browser.agentPages { browser.closeAgentPage(page) }
        browser.prefs.sleepsTabs = true
        browser.prefs.keepsSitesAwake = false
        browser.prefs.awakeSites = []
        for window in [browser!, other!] {
            window.downloading = []
            window.heldDialogs = [:]
            Browsers.discard(window)
        }
        browser = nil
        other = nil
        for window in windows { window.close() }
        windows = []
        Store.settings.removeObject(forKey: notifying)
        Store.settings.removeObject(forKey: "sleep.limit")
    }

    // MARK: - which process goes next

    private let now = Date()

    /// A page of a hundred bytes unless said, used `minutes` ago.
    private func open(_ pid: pid_t, _ minutes: Double, bytes: UInt64 = 100, kept: Bool = false, paused: Bool = false) -> PageLimit.Page {
        PageLimit.Page(pid: pid, bytes: bytes, used: now.addingTimeInterval(-minutes * 60), kept: kept, paused: paused)
    }

    /// Every process a pass would let go of, in the order it would.
    private func order(_ pages: [PageLimit.Page], over ceiling: UInt64) -> [pid_t] {
        var left = pages, gone: [pid_t] = []
        while let pid = PageLimit.next(left, over: ceiling, now: now) {
            left.removeAll { $0.pid == pid }
            gone.append(pid)
        }
        return gone
    }

    func testTheOneUsedLongestAgoGoesFirst() {
        let pages = [open(1, 20), open(2, 90), open(3, 40)]
        XCTAssertEqual(order(pages, over: 0), [2, 3, 1])
        XCTAssertEqual(PageLimit.next(pages, over: 250, tried: [2], now: now), 3, "one that wouldn't sleep is passed over")
        XCTAssertNil(PageLimit.next(pages, over: 250, tried: [1, 2, 3], now: now), "each is tried once a pass, so a pass ends")
    }

    func testItStopsAsSoonAsTheRestFit() {
        let pages = [open(1, 20), open(2, 90), open(3, 40), open(4, 60)]
        XCTAssertEqual(order(pages, over: 399), [2])
        XCTAssertEqual(order(pages, over: 250), [2, 4])
        XCTAssertEqual(order(pages, over: 400), [], "at the ceiling isn't past it")
        XCTAssertNil(PageLimit.next([], over: 0, now: now))
    }

    func testAProcessCountsOnceHoweverManyPagesShareIt() {
        let pages = [open(1, 20), open(1, 30), open(1, 40), open(2, 10)]
        XCTAssertEqual(order(pages, over: 200), [], "two processes of a hundred, not four pages of a hundred")
    }

    func testAPageUsedInTheLastFiveMinutesStays() {
        XCTAssertNil(PageLimit.next([open(1, 4.9)], over: 0, now: now))
        XCTAssertEqual(PageLimit.next([open(1, 5)], over: 0, now: now), 1)
    }

    func testAKeptPageStaysAndDoesNotStopTheRest() {
        let pages = [open(1, 90, bytes: 1000, kept: true), open(2, 20)]
        XCTAssertEqual(order(pages, over: 500), [2], "over by itself, with nothing left that may sleep")
    }

    /// Asleep, a paused player loses its place: only if the rest weren't
    /// enough, however long ago it was used.
    func testAPausedPlayerGoesLast() {
        let pages = [open(1, 90, paused: true), open(2, 20), open(3, 40), open(4, 110, paused: true)]
        XCTAssertEqual(order(pages, over: 200), [3, 2], "the others were enough")
        XCTAssertEqual(order(pages, over: 0), [3, 2, 4, 1])
        XCTAssertEqual(order([open(1, 90), open(1, 80, paused: true), open(2, 20)], over: 0), [2, 1],
                       "a paused player holds back the page it shares its process with")
    }

    /// Nothing comes back from a process until its last page has gone.
    func testASharedProcessGoesWholeOrNotAtAll() {
        XCTAssertEqual(order([open(1, 90), open(1, 60, kept: true), open(2, 20)], over: 0), [2],
                       "a page that stays keeps its process: putting the other to sleep would free nothing")
        XCTAssertEqual(order([open(1, 90), open(1, 2), open(2, 20)], over: 0), [2], "so does one used just now")
        XCTAssertEqual(order([open(1, 90), open(1, 10), open(2, 20)], over: 0), [2, 1],
                       "a process was last used when its last page was")
    }

    // MARK: - how high it is

    func testHalfTheMacsMemoryAndAQuarterWithEightGigabytesOrLess() {
        let gigabyte: UInt64 = 1 << 30
        XCTAssertEqual(PageLimit.share(of: 8 * gigabyte), 2 * gigabyte)
        XCTAssertEqual(PageLimit.share(of: 16 * gigabyte), 8 * gigabyte)
        XCTAssertEqual(PageLimit.share(of: 24 * gigabyte), 12 * gigabyte)
        XCTAssertEqual(PageLimit.share(of: 64 * gigabyte), 32 * gigabyte)
    }

    /// No choice in Settings, and none in a test world unless it names one:
    /// there it would hang on the memory of the Mac it runs on.
    func testATestWorldHasTheCeilingItNames() {
        XCTAssertNil(PageLimit.allowed)
        limit(500)
        XCTAssertEqual(PageLimit.allowed, 500 << 20)
        browser.prefs.sleepsTabs = false
        XCTAssertNil(PageLimit.allowed, "tabs set never to sleep don't here either")
        browser.prefs.sleepsTabs = true
        limit(0)
        setenv("SEARCH_MEASURE", "1", 1)
        defer { unsetenv("SEARCH_MEASURE") }
        XCTAssertEqual(PageLimit.allowed, PageLimit.share(), "measured, it has what people have")
    }

    // MARK: - a pass

    func testTheOldestSleepOverEveryWindowUntilTheRestFit() async throws {
        let front = try await page(in: browser, 0)
        let recent = try await page(in: browser, 10)
        let oldest = try await page(in: other, 90)
        let older = try await page(in: browser, 40)
        let otherFront = try await page(in: other, 0)
        browser.activeID = front.id
        other.activeID = otherFront.id
        limit(350)
        await look()
        XCTAssertTrue(oldest.asleep, "the one used longest ago, in the other window")
        XCTAssertTrue(older.asleep, "then the next, in this one")
        XCTAssertFalse(recent.asleep, "three pages of a hundred are under 350")
        XCTAssertFalse(front.asleep)
        XCTAssertFalse(otherFront.asleep)
    }

    func testUnderTheCeilingNothingSleeps() async throws {
        let front = try await page(in: browser, 0)
        let old = try await page(in: browser, 900)
        browser.activeID = front.id
        limit(200)
        await look()
        XCTAssertFalse(old.asleep, "the clock's business, not the ceiling's")
        limit(199)
        await look()
        XCTAssertTrue(old.asleep)
    }

    func testATabInASpaceYouArentInSleeps() async throws {
        let front = try await page(in: browser, 0)
        let away = try await page(in: browser, 90, parked: true)
        browser.activeID = front.id
        limit(100)
        await look()
        XCTAssertTrue(away.asleep, "parked in another space, its page holds as much as any")
        XCTAssertFalse(front.asleep)
    }

    func testAPinInTheSpaceOnScreenSleepsInItsPlace() async throws {
        let first = try await page(in: browser, 0)
        let pin = try await page(in: browser, 90)
        let last = try await page(in: browser, 0)
        let after = try await page(in: browser, 0)
        browser.activeID = after.id
        // As Pin does, which puts them at the head of the row: set by hand
        // behind another tab, the next save would have moved it there.
        for tab in [first, pin, last] { browser.pin(tab) }
        defer { for tab in [first, pin, last] { browser.unpin(tab) } }
        let letter = pin.pin
        let row = [first, pin, last, after].map(\.id)
        // Without the window's empty first tab, which goes as it is left.
        func shown() -> [Tab.ID] { browser.tabs.filter { !$0.isBlank }.map(\.id) }
        XCTAssertEqual(shown(), row)
        XCTAssertEqual(browser.awake(because: pin), "pinned", "the clock leaves it alone, as before")
        limit(300)
        await look()
        XCTAssertTrue(pin.asleep)
        XCTAssertFalse(first.asleep)
        XCTAssertFalse(last.asleep)
        XCTAssertNotNil(letter)
        XCTAssertEqual(pin.pin, letter)
        XCTAssertEqual(shown(), row)
    }

    /// Every kind of page nobody has looked at for an hour and a half, and a
    /// ceiling of one megabyte: only the ordinary one goes. (A call, an
    /// agent's page and a pop-up window's are below; developer tools need a
    /// package loaded, so DevToolsTests has them.)
    func testWhatStaysAwakeHoweverFarOverItIs() async throws {
        let ordinary = try await page(in: browser, 90)
        let shown = try await page(in: browser, 90)
        let shownThere = try await page(in: other, 90)
        let pin = try await page(in: browser, 90, "https://notify.example/inbox")
        let loud = try await page(in: browser, 90)
        let floated = try await page(in: browser, 90)
        let asked = try await page(in: browser, 90)
        let saving = try await page(in: browser, 90)
        let chosen = try await page(in: browser, 90, "https://chosen.example/")
        let recent = try await page(in: browser, 4)
        let heard = try await page(in: browser, 90)
        let typed = try await page(in: browser, 90)
        let recording = try await page(in: browser, 90)

        browser.activeID = shown.id
        shown.touch(at: Date().addingTimeInterval(-90 * 60))
        other.activeID = shownThere.id
        shownThere.touch(at: Date().addingTimeInterval(-90 * 60))
        pin.pin = "N"
        Store.settings.set(true, forKey: notifying)
        loud.noisy = true
        floated.floating = true
        browser.heldDialogs[asked.id] = [HeldQuestion(show: {}, drop: {})]
        // Never answered: what counts is that it is on its way.
        let download = await saving.web.startDownload(using: URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:9/file"))))
        browser.downloading.append(download)
        XCTAssertEqual(browser.busy(saving), "downloading")
        browser.prefs.keepsSitesAwake = true
        browser.prefs.awakeSites = ["chosen.example"]
        heard.lastHeard = Date().addingTimeInterval(-60)
        try await type(in: typed)
        // What WebKit says of a page recording the screen, said of this one:
        // a real recording asks the person first.
        let state = try XCTUnwrap(class_getInstanceMethod(WKWebView.self, NSSelectorFromString("_displayCaptureState")))
        let recorder = recording.web
        let says: @convention(block) (WKWebView) -> Int = { $0 === recorder ? 1 : 0 }
        let real = method_setImplementation(state, imp_implementationWithBlock(says))
        defer { method_setImplementation(state, real) }

        limit(1)
        await look()
        XCTAssertTrue(ordinary.asleep, "the pass ran")
        XCTAssertFalse(shown.asleep, "on screen")
        XCTAssertFalse(shownThere.asleep, "on screen in another window")
        XCTAssertFalse(pin.asleep, "a pin whose site may send notifications")
        XCTAssertFalse(loud.asleep, "playing sound")
        XCTAssertFalse(floated.asleep, "its video is out")
        XCTAssertFalse(asked.asleep, "a question waiting")
        XCTAssertFalse(saving.asleep, "downloading")
        XCTAssertFalse(chosen.asleep, "a site chosen to stay awake")
        XCTAssertFalse(recent.asleep, "looked at in the last five minutes")
        XCTAssertFalse(heard.asleep, "heard in the last five minutes, though not looked at")
        XCTAssertFalse(typed.asleep, "holding something typed")
        // Asked about from macOS 15.4 on.
        if #available(macOS 15.4, *) {
            XCTAssertEqual(browser.busy(recording), "recording the screen")
            XCTAssertFalse(recording.asleep, "recording the screen")
        }
    }

    /// On a call: WebKit's stand-in camera and microphone, never the Mac's.
    func testACallStays() async throws {
        let configuration = Web.configuration(shy: true)
        guard configuration.preferences.responds(to: NSSelectorFromString("_setMockCaptureDevicesEnabled:")) else {
            throw XCTSkip("WebKit mock capture devices are unavailable")
        }
        let front = try await page(in: browser, 0)
        let ordinary = try await page(in: browser, 90)
        let call = try await load(Tab(shy: true, configuration: configuration), in: browser, 90, "http://localhost")
        let web = call.web
        let permission = AlwaysCapture()
        web.uiDelegate = permission
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 640, height: 480),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.orderBack(nil)
        XCTAssertFalse(Bench.onScreen(window))
        windows.append(window)
        _ = try await web.evaluateJavaScript(
            "navigator.mediaDevices.getUserMedia({video: true, audio: true}).then(s => { window.stream = s; }); void 0;")
        for _ in 0..<100 where web.cameraCaptureState != .active { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(browser.busy(call), "on a call")
        browser.activeID = front.id
        limit(1)
        // With the camera starting, a slow Mac's page may not say in time that
        // nothing is typed in it, and stays; the app looks again in a minute.
        for _ in 0..<3 where !ordinary.asleep { await look() }
        XCTAssertTrue(ordinary.asleep)
        XCTAssertFalse(call.asleep)
        XCTAssertEqual(web.cameraCaptureState, .active)
        withExtendedLifetime(permission) {}
    }

    /// An agent's own page, and a tab of yours it works in, stay for as long
    /// as it is there; a page it left sleeps as any other.
    func testAPageAnAgentWorksInStays() async throws {
        let front = try await page(in: browser, 0)
        let ordinary = try await page(in: browser, 60)
        let yours = try await page(in: browser, 90, "http://localhost:3000/")
        browser.activeID = front.id
        let own = browser.openAgentPage(try XCTUnwrap(URL(string: "https://agent.example/")), store: .nonPersistent(), load: false)
        own.asYou = true
        _ = try await load(own, in: nil, 90, "https://agent.example/")
        AgentControl.shared.showForTest("Claude Code", in: browser, yours: [yours])
        XCTAssertTrue(AgentControl.shared.lined.contains(yours.id))

        limit(1)
        await look()
        XCTAssertTrue(ordinary.asleep)
        XCTAssertFalse(yours.asleep, "a dev server's tab the agent works in")
        XCTAssertFalse(own.asleep, "its own page")

        AgentControl.shared.showForTest(nil)
        AgentDone.shared.finished(client: "Claude Code", pages: [own], in: browser, summary: AgentSummary(LabSteps()))
        XCTAssertTrue(browser.leftByAgent(own))
        await look()
        XCTAssertTrue(yours.asleep, "the agent is gone")
        XCTAssertTrue(own.asleep, "left open under its Done, out of sight like any tab")
    }

    func testAPausedPlayerSleepsOnlyWhenTheRestWerentEnough() async throws {
        let front = try await page(in: browser, 0)
        let paused = try await page(in: browser, 90)
        let newer = try await page(in: browser, 10)
        browser.activeID = front.id
        paused.lastHeard = Date().addingTimeInterval(-80 * 60)
        limit(200)
        await look()
        XCTAssertTrue(newer.asleep, "used later than the player, and enough")
        XCTAssertFalse(paused.asleep, "still where it was in its track")
        limit(100)
        await look()
        XCTAssertTrue(paused.asleep, "nothing else was left to go")
    }

    /// A pop-up window's page is on screen for as long as it is open, and its
    /// tabs never slept on their own.
    func testAPopUpWindowsPageStays() async throws {
        let popup = try await page(in: other, 90)
        other.extensionPopup = "some-extension"
        limit(1)
        await look()
        XCTAssertFalse(popup.asleep)
    }

    func testAPageHoldingSomethingTypedIsPassedOver() async throws {
        let front = try await page(in: browser, 0)
        let typed = try await page(in: browser, 90)
        let next = try await page(in: browser, 40)
        let last = try await page(in: browser, 20)
        browser.activeID = front.id
        try await type(in: typed)
        limit(300)
        await look()
        XCTAssertFalse(typed.asleep, "what is typed isn't lost")
        XCTAssertTrue(next.asleep, "the pass goes on to the one after it")
        XCTAssertFalse(last.asleep, "and stops where it would have")
    }

    /// A page and the one a link in it opened share a process: something
    /// typed in either keeps both, or the other would sleep for nothing.
    func testPagesSharingAProcessGoTogether() async throws {
        let front = try await page(in: browser, 0)
        let opener = try await page(in: browser, 90)
        let opened = try await page(in: browser, 40, beside: opener)
        browser.activeID = front.id
        try await type(in: opened)
        limit(1)
        await look()
        XCTAssertFalse(opener.asleep, "asleep alone it would have freed nothing")
        XCTAssertFalse(opened.asleep)

        _ = try await opened.web.evaluateJavaScript("document.querySelector('textarea').value = ''; 1", contentWorld: .page)
        await look()
        XCTAssertTrue(opener.asleep)
        XCTAssertTrue(opened.asleep)
    }

    /// A page busy for longer than sleepIdle would wait still goes to sleep
    /// once it answers, so the pass waits for it: the next tab gone meanwhile
    /// would have been one too many.
    func testABusyPageIsWaitedFor() async throws {
        let front = try await page(in: browser, 0)
        let slow = try await page(in: browser, 90)
        let next = try await page(in: browser, 40)
        let last = try await page(in: browser, 30)
        browser.activeID = front.id
        limit(350)
        try await block(slow, for: 6)
        await look()
        XCTAssertTrue(slow.asleep, "asleep once it answered")
        XCTAssertFalse(next.asleep, "three pages of a hundred are under 350")
        XCTAssertFalse(last.asleep)
    }

    func testAPageThatNeverAnswersHoldsUpNoLaterPass() async throws {
        let front = try await page(in: browser, 0)
        let stuck = try await page(in: browser, 90)
        let next = try await page(in: browser, 40)
        browser.activeID = front.id
        limit(200)
        try await block(stuck, for: 600)
        await look()
        XCTAssertFalse(stuck.asleep)
        XCTAssertTrue(next.asleep, "given up on after a while, the pass goes on to the one after it")
        let again = await PageLimit.look(weigh: weigh)
        XCTAssertTrue(again, "and the next pass runs")
    }

    /// The clock can be putting the same tab to sleep already. The view is
    /// held here, as WebKit may hold it, so its process stays a moment.
    func testATabTheClockIsPuttingToSleepIsWaitedFor() async throws {
        let front = try await page(in: browser, 0)
        let old = try await page(in: browser, 90)
        let next = try await page(in: browser, 40)
        browser.activeID = front.id
        limit(250)
        let held = old.web
        browser.sleep(old)
        await look()
        XCTAssertTrue(old.asleep)
        XCTAssertFalse(next.asleep, "the first one's memory was on its way back")
        withExtendedLifetime(held) {}
    }

    /// The clock's whole line goes first: the pin it never touches would
    /// otherwise have gone too, for memory the line was about to give back.
    func testTheClocksLineIsWaitedFor() async throws {
        let front = try await page(in: browser, 0)
        let pin = try await page(in: browser, 120)
        let one = try await page(in: browser, 90)
        let two = try await page(in: browser, 80)
        pin.pin = "P"
        browser.activeID = front.id
        limit(250)
        browser.sleepIdle(pressure: .normal)
        XCTAssertTrue(browser.sleepLineMoves)
        await look()
        XCTAssertTrue(one.asleep)
        XCTAssertTrue(two.asleep)
        XCTAssertFalse(pin.asleep, "the two the clock let go of were enough")
    }

    func testTwoWindowsRunOneLook() async throws {
        let timer = try XCTUnwrap(PageLimit.timer, "started with the first window")
        PageLimit.watch()
        XCTAssertTrue(PageLimit.timer === timer, "one for the app, not one a window")

        let front = try await page(in: browser, 0)
        let old = try await page(in: browser, 90)
        browser.activeID = front.id
        limit(1)
        let passes = [1, 2].map { _ in Task { await PageLimit.look(weigh: weigh) } }
        var ran: [Bool] = []
        for pass in passes { ran.append(await pass.value) }
        XCTAssertEqual(ran.filter { $0 }.count, 1, "a pass still going isn't joined by another")
        XCTAssertTrue(old.asleep)
    }

    func testWithTabsNeverToSleepNothingIsAsked() async throws {
        let front = try await page(in: browser, 0)
        let old = try await page(in: browser, 90)
        browser.activeID = front.id
        limit(1)
        browser.prefs.sleepsTabs = false
        var asked = 0
        await PageLimit.look { _ in asked += 1; return 100 << 20 }
        XCTAssertEqual(asked, 0, "no process is even asked what it holds")
        XCTAssertFalse(old.asleep)
        browser.prefs.sleepsTabs = true
        await look()
        XCTAssertTrue(old.asleep)
    }

    // MARK: -

    private func limit(_ megabytes: Int) { Store.settings.set(megabytes, forKey: "sleep.limit") }

    private func look() async { await PageLimit.look(weigh: weigh) }

    /// A hundred megabytes for each page made here, nothing for one an
    /// earlier test left behind.
    private func weigh(_ pid: pid_t) -> UInt64 { mine.contains(pid) ? 100 << 20 : 0 }

    /// A loaded page in a window's row, last looked at `minutes` ago.
    private func page(in window: Browser, _ minutes: Double, _ url: String = "https://plain.example/", beside opener: Tab? = nil,
                      parked: Bool = false) async throws -> Tab {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = opener?.web.configuration.websiteDataStore ?? .nonPersistent()
        // One pool for both, or macOS 26's WebKit refuses with an exception.
        if let opener {
            configuration.processPool = opener.web.configuration.processPool
            configuration.setValue(opener.web, forKey: "relatedWebView")
        }
        return try await load(Tab(configuration: configuration), in: window, minutes, url, beside: opener, parked: parked)
    }

    /// The tab put in the window's row (`window` nil: where it is) and its
    /// page loaded.
    private func load(_ tab: Tab, in window: Browser?, _ minutes: Double, _ url: String, beside opener: Tab? = nil,
                      parked: Bool = false) async throws -> Tab {
        tab.setAddressOptimistically(URL(string: url)!)
        _ = tab.web
        if let window {
            window.prepare(tab)
            if parked { window.parked[UUID()] = Parked(tabs: [tab], active: nil) } else { window.insert(tab, at: window.tabs.count) }
        }
        tab.web.loadHTMLString("<title>Loaded</title><textarea></textarea>", baseURL: tab.address)
        for _ in 0..<50 where tab.loading || tab.web.isLoading || tab.web.title != "Loaded" {
            try await Task.sleep(for: .milliseconds(100))
        }
        try await Task.sleep(for: .milliseconds(200))
        tab.touch(at: Date().addingTimeInterval(-minutes * 60))
        let pid = try XCTUnwrap(Stuck.process(of: tab.web))
        XCTAssertEqual(mine.insert(pid).inserted, opener == nil, "a process of its own, or its opener's")
        return tab
    }

    /// The page's scripts kept busy for so many seconds, starting now.
    private func block(_ tab: Tab, for seconds: Int) async throws {
        _ = try await tab.web.evaluateJavaScript(
            "setTimeout(() => { const from = Date.now(); while (Date.now() - from < \(seconds * 1000)) {} }, 0); 1", contentWorld: .page)
        try await Task.sleep(for: .milliseconds(200))
    }

    private func type(in tab: Tab) async throws {
        _ = try await tab.web.evaluateJavaScript(
            "const box = document.querySelector('textarea'); box.focus(); document.execCommand('insertText', false, 'draft'); box.value",
            contentWorld: .page)
        for _ in 0..<20 {
            let held = await withCheckedContinuation { c in tab.unsaved { c.resume(returning: $0) } }
            if held { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("the page never said it held something typed")
    }
}

/// Answers a page's ask for the camera and microphone with yes.
@MainActor
private final class AlwaysCapture: NSObject, WKUIDelegate {
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.grant)
    }
}
