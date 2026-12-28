import AppKit
import WebKit
import XCTest
@testable import Search

/// The last window closed (sleepShut): its tabs sleep one after another, and
/// the window back stops the rest (#1411).
@MainActor
final class SleepShutTests: XCTestCase {
    private var browser: Browser!
    private var pages: [Tab] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        browser = Browser(record: WindowRecord())
        browser.prefs.sleepsTabs = true
        browser.prefs.keepsSitesAwake = false
        pages = []
        for n in 0..<5 {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            let tab = Tab(configuration: configuration)
            tab.setAddressOptimistically(URL(string: "https://site\(n).example/")!)
            browser.prepare(tab)
            browser.insert(tab, at: browser.tabs.count)
            tab.web.loadHTMLString("<title>\(n)</title><p>page \(n)", baseURL: tab.address)
            // The last one made was left longest.
            tab.touch(at: Date(timeIntervalSinceNow: -Double(n + 1)))
            pages.append(tab)
        }
        try await until("the pages to load") { self.pages.allSatisfy { !$0.loading && $0.built?.isLoading == false } }
    }

    override func tearDown() async throws {
        browser.shut = false
        browser.closeAll()
        browser = nil
        pages = []
    }

    private func until(_ what: String, seconds: Double = 15, _ met: () -> Bool) async throws {
        let end = Date(timeIntervalSinceNow: seconds)
        while !met() {
            guard Date() < end else { return XCTFail("gave up waiting for \(what)") }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    private var asleep: [Int] { pages.indices.filter { pages[$0].asleep } }

    private func shut() {
        browser.shut = true
        browser.sleepShut(again: false)
    }

    /// Also what says they go one at a time: all at once, the others were
    /// already on their way and fell asleep behind the window.
    func testTheWindowBackStopsTheRest() async throws {
        shut()
        try await until("the first to sleep") { !asleep.isEmpty }
        browser.shut = false
        XCTAssertEqual(asleep, [4], "the one left longest goes first, alone")
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(asleep, [4], "none falls asleep behind a window on screen")
        XCTAssertTrue(browser.sleepLine.isEmpty)
        XCTAssertFalse(browser.sleepLineMoves)

        shut()
        try await until("the rest, closed again") { asleep.count == pages.count }
    }

    func testASecondCallAddsOnlyWhatIsNotInLine() async throws {
        pages[2].noisy = true
        shut()
        XCTAssertEqual(browser.sleepLine.map(\.tab.id), [pages[3], pages[1], pages[0]].map(\.id))
        // What it played has stopped since, as hushShut has it.
        pages[2].noisy = false
        browser.sleepShut(again: false)
        XCTAssertEqual(browser.sleepLine.filter { $0.tab !== pages[4] }.map(\.tab.id),
                       [pages[3], pages[1], pages[0], pages[2]].map(\.id))
        try await until("every page to sleep") { asleep.count == pages.count }
    }

    func testATabBusyByItsTurnStaysAwake() async throws {
        shut()
        pages[0].noisy = true
        try await until("the others to sleep") { asleep == [1, 2, 3, 4] }
        try await until("the line to end") { !browser.sleepLineMoves }
        XCTAssertNotNil(pages[0].built)
        XCTAssertEqual(asleep, [1, 2, 3, 4])
    }

    /// One whose sessionStorage can't be kept (KeptSession) stays awake, and
    /// the line goes on to the next.
    func testAPageWhoseStorageCannotBeKeptLetsTheRestSleep() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("WebKit hands sessionStorage over from macOS 26") }
        defer { KeptSession.fetchInTest = nil }
        // The first asked is the one left longest, twice.
        var asked = 0
        KeptSession.fetchInTest = { answer in
            asked += 1
            if asked <= 2 { answer(nil, CocoaError(.coderInvalidValue)) } else { answer(Data(), nil) }
        }
        let began = Date()
        shut()
        try await until("the others to sleep") { asleep == [0, 1, 2, 3] }
        try await until("the line to end") { !browser.sleepLineMoves }
        XCTAssertLessThan(Date().timeIntervalSince(began), 8)
        XCTAssertEqual(asked, 6)
        XCTAssertNotNil(pages[4].built)
        XCTAssertTrue(pages[4].holdsUnkept)
    }

    func testAPageThatNeverAnswersHoldsUpTheRestForAMomentOnly() async throws {
        let stuck = pages[4]
        _ = try await stuck.web.evaluateJavaScript("setTimeout(() => { for (;;); }, 0); 1")
        try await Task.sleep(for: .milliseconds(200))
        let began = Date()
        shut()
        try await until("the others to sleep") { asleep == [0, 1, 2, 3] }
        XCTAssertLessThan(Date().timeIntervalSince(began), 8)
        XCTAssertNotNil(stuck.built)
    }
}
