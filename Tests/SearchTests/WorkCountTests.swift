import AppKit
import Combine
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// What the things you do all day cost the window, counted and not timed:
/// how many views are made again, how often the window says it changed, how
/// much of a closed tab is left. A shared Mac on CI is slow one run and fast
/// the next, but it makes as many rows either way.
///
/// Slow space changes, whole columns drawn again for one tab and pages that
/// outlived their tab each came back several times, and the probes that see
/// it (Tests/perf_many_tabs.py, Tests/memory_close.py) are run by hand.
///
/// A count over its limit fails. If the work is meant, raise the limit here
/// in the same change, and say what it buys; if a change brings one down,
/// bring the limit down with it. "WORK" in the log has what was counted.
@MainActor
final class WorkCountTests: XCTestCase {
    /// The views that count themselves (Bench.count), "told" for the window
    /// saying it changed, and what each action may cost at most.
    private static let limits: [String: [String: Int]] = [
        // The two rows it changes, and the page of the one picked loading.
        "a tab picked": ["row": 14, "sidebar": 1, "content": 1, "told": 1],
        "the tab in front picked": ["row": 0, "sidebar": 0, "content": 0, "told": 0],
        "⌘ pressed and let go": ["row": 0, "sidebar": 0, "content": 0, "tabNumber": 0, "told": 0],
        "⌘ held": ["row": 0, "sidebar": 0, "content": 0, "tabNumber": 30, "told": 0],
        "a page loading": ["row": 10, "sidebar": 0, "content": 0, "told": 0],
        "a title changing": ["row": 2, "sidebar": 0, "content": 0, "told": 0],
        // The title changing, and nothing for the glow (Landings).
        "a row glowing": ["row": 2, "sidebar": 0, "content": 0, "told": 0],
        "scrolled back": ["row": 0, "sidebar": 0, "content": 0, "told": 0],
        "a space changed": ["row": 30, "sidebar": 1, "content": 1, "told": 18],
        "a tab picked, tabs across the top": ["stripSlot": 2, "tabbar": 1, "content": 1, "told": 1],
    ]

    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        restore?()
        restore = nil
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    // MARK: - a hundred tabs

    func testATabPicked() async throws {
        let (browser, _) = try await laidOut()
        browser.select(browser.tabs[4])
        try await check("a tab picked") { browser.select(browser.tabs[6]) }
        XCTAssertGreaterThan(Bench.bodies["row", default: 0], 0, "the two rows it changes are drawn")
        try await check("the tab in front picked") { browser.select(browser.tabs[6]) }
    }

    func testCommandHeld() async throws {
        let (browser, _) = try await laidOut()
        try await check("⌘ pressed and let go") {
            for _ in 0..<5 {
                browser.tabNumbers.hold(true)
                browser.tabNumbers.hold(false)
            }
        }
        try await check("⌘ held") { browser.tabNumbers.hold(true, after: 0) }
        XCTAssertGreaterThan(Bench.bodies["tabNumber", default: 0], 0, "the numbers are drawn")
        browser.tabNumbers.hold(false)
    }

    /// A page loads in a tab behind the one in front, in sight in the list:
    /// what its own row shows of it, and nothing round it.
    func testAPageLoading() async throws {
        let (browser, _) = try await laidOut()
        let tab = browser.open(try XCTUnwrap(URL(string: "about:blank")), foreground: false)
        try await until("a blank page first") { tab.web.url != nil && !tab.web.isLoading }
        try await check("a page loading") {
            tab.web.loadHTMLString("<title>Loaded</title><p>A page.</p>", baseURL: URL(string: "https://page.invalid/"))
            try await until("the page is there") { tab.title == "Loaded" && !tab.nav.loading }
        }
        XCTAssertGreaterThan(Bench.bodies["row", default: 0], 0, "its row says so")
        let asleep = browser.tabs[5]
        try await check("a title changing") { asleep.restore(url: try XCTUnwrap(asleep.address), title: "Another title") }
        XCTAssertGreaterThan(Bench.bodies["row", default: 0], 0, "its row says it")
    }

    /// A row that warms as a tab lands in it is drawn once to begin it, here
    /// by a title of its own, and not again while it glows or as it ends.
    func testARowGlowing() async throws {
        let (browser, _) = try await laidOut()
        let tab = browser.tabs[5]
        try await check("a row glowing") {
            browser.landed(tab)
            let beat = try XCTUnwrap(browser.landings.beat(on: tab.id))
            tab.restore(url: try XCTUnwrap(tab.address), title: "Another title")
            try await Task.sleep(for: .seconds(Motion.warmth + 0.3))
            XCTAssertFalse(browser.landings.begin(beat, on: tab.id), "its row has glowed")
        }
        XCTAssertGreaterThan(Bench.bodies["row", default: 0], 0)
    }

    func testScrolledBackOverRowsAlreadySeen() async throws {
        let (_, window) = try await laidOut()
        let scroll = try XCTUnwrap(column(in: window.contentView))
        // Within what the column keeps drawn (SideBar.drawingWindow): back
        // from further off, the rows are made again, and are meant to be.
        for y in stride(from: 0, through: 300, by: 20) { try await self.scroll(scroll, to: CGFloat(y)) }
        let shown = Bench.bodies["row", default: 0]
        XCTAssertGreaterThan(shown, 0, "the rows below come in as they are scrolled to")
        XCTAssertLessThan(shown, 100, "and not the whole list")
        try await check("scrolled back") {
            for y in stride(from: 300, through: 0, by: -20) { try await self.scroll(scroll, to: CGFloat(y)) }
        }
    }

    func testASpaceChanged() async throws {
        let (browser, _) = try await laidOut(spaces: true)
        let home = browser.spaceID
        let other = try XCTUnwrap(browser.spaces.first { $0.id != home }).id
        // Once each way first: what a space costs the first time it is seen
        // is another matter.
        go(browser, other)
        try await settle()
        go(browser, home)
        try await check("a space changed") { go(browser, other) }
        XCTAssertGreaterThan(Bench.bodies["row", default: 0], 0, "its rows are drawn")
        try await check("a space changed") { go(browser, home) }
    }

    /// To a space, and the line with its name taken down at once. It goes by
    /// itself 1.7 s later, which draws the window once more: in the middle of
    /// the counting, on a Mac slow enough.
    private func go(_ browser: Browser, _ space: UUID) {
        browser.switchSpace(to: space)
        browser.takeBack(about: "space")
    }

    func testATabPickedAcrossTheTop() async throws {
        let (browser, _) = try await laidOut(.top)
        browser.select(browser.tabs[4])
        try await check("a tab picked, tabs across the top") { browser.select(browser.tabs[6]) }
        XCTAssertGreaterThan(Bench.bodies["stripSlot", default: 0], 0, "the two tabs it changes are drawn")
    }

    // MARK: - what a closed tab leaves

    /// Twenty tabs with a page each, opened and closed: no tab, no page and
    /// no process of theirs left, and the app itself no bigger the second
    /// time than the first.
    func testTwentyClosedTabsLeaveNothing() async throws {
        let (browser, _) = try await laidOut(count: 2)
        var after: [Int] = []
        for round in 1...2 {
            let left = try await openAndClose(20, in: browser)
            try await until("round \(round): every tab let go of") { left.allSatisfy { $0.tab == nil } }
            try await until("round \(round): every page let go of") { left.allSatisfy { $0.web == nil } }
            // WebKit may keep one ready for the next page.
            try await until("round \(round): their processes ended") { left.filter { kill($0.process, 0) == 0 }.count <= 2 }
            after.append(Int(Trim.footprint()) / 1024)
        }
        let grown = after[1] - after[0]
        print("WORK twenty tabs closed: \(after) KB, grown \(grown) KB")
        XCTAssertLessThan(grown, 8 * 1024, "KB the app has grown by from one round to the next")
    }

    private struct Left {
        weak var tab: Search.Tab?
        weak var web: WKWebView?
        let process: pid_t
    }

    private func openAndClose(_ count: Int, in browser: Browser) async throws -> [Left] {
        let address = try XCTUnwrap(URL(string: "about:blank"))
        var ids: [Search.Tab.ID] = []
        for _ in 0..<count {
            let tab = browser.open(address, foreground: false)
            tab.web.loadHTMLString("<title>One of twenty</title><p>\(String(repeating: "word ", count: 2000))</p>", baseURL: nil)
            ids.append(tab.id)
        }
        try await until("twenty pages with a process each") {
            ids.allSatisfy { id in
                guard let web = browser.tabs.first(where: { $0.id == id })?.built else { return false }
                return !web.isLoading && Stuck.process(of: web) != nil
            }
        }
        var left: [Left] = []
        for id in ids {
            let tab = try XCTUnwrap(browser.tabs.first { $0.id == id })
            let web = try XCTUnwrap(tab.built)
            left.append(Left(tab: tab, web: web, process: try XCTUnwrap(Stuck.process(of: web))))
        }
        for id in ids { if let tab = browser.tabs.first(where: { $0.id == id }) { browser.close(tab) } }
        return left
    }

    // MARK: - counting

    /// What `act` costs, from a window at rest to one at rest again, held to
    /// its limits.
    private func check(_ what: String, line: UInt = #line, _ act: () async throws -> Void) async throws {
        try await settle()
        let browser = try XCTUnwrap(browsers.last)
        var told = 0
        let watch = browser.objectWillChange.sink { _ in told += 1 }
        defer { watch.cancel() }
        Bench.bodies = [:]
        try await act()
        try await settle()
        var counted = Bench.bodies
        counted["told"] = told
        print("WORK \(what): " + counted.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        for (name, most) in try XCTUnwrap(Self.limits[what]).sorted(by: { $0.key < $1.key }) {
            XCTAssertLessThanOrEqual(counted[name, default: 0], most, "\(what): \"\(name)\"", line: line)
        }
    }

    /// Until nothing has been drawn for a while, however slow the Mac.
    private func settle() async throws {
        var quiet = 0
        var last = -1
        for _ in 0..<100 where quiet < 6 {
            try await Task.sleep(for: .milliseconds(50))
            let now = Bench.bodies.values.reduce(0, +)
            quiet = now == last ? quiet + 1 : 0
            last = now
        }
    }

    private func until(_ what: String, _ met: () -> Bool) async throws {
        for _ in 0..<600 {
            if met() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("never: \(what)")
    }

    // MARK: - the window

    /// Lun's whole window, off every screen, over tabs without a page.
    private func laidOut(_ tabs: TabsLayout = .left, count: Int = 100, spaces: Bool = false) async throws -> (Browser, NSWindow) {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let was = (prefs.tabsLayout, prefs.usesTabGroups, prefs.splitView, prefs.usesSpaces, prefs.sideHides, prefs.showsTabShortcuts)
        let motion = Motion.testReduceMotion
        let policy = NSApp.activationPolicy()
        restore = {
            (prefs.tabsLayout, prefs.usesTabGroups, prefs.splitView, prefs.usesSpaces, prefs.sideHides, prefs.showsTabShortcuts) = was
            Motion.testReduceMotion = motion
            NSApp.setActivationPolicy(policy)
        }
        NSApp.setActivationPolicy(.prohibited)
        prefs.tabsLayout = tabs
        prefs.usesTabGroups = true
        prefs.splitView = true
        prefs.usesSpaces = spaces
        prefs.sideHides = false
        prefs.showsTabShortcuts = true
        // The same on every Mac: CI's have Reduce Motion on.
        Motion.testReduceMotion = true
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.welcoming = false
        browser.folded = false
        fill(browser, count, "home")
        if spaces {
            let home = browser.spaceID
            browser.addSpace(named: "Work")
            fill(browser, count, "work")
            browser.switchSpace(to: home)
        }
        browser.select(browser.tabs[0])
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1100, height: 700),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(browser: browser))
        browser.window = window
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        try await settle()
        return (browser, window)
    }

    /// On addresses with nothing to look up: a site that isn't there says so
    /// when the Mac's name server gives up on it, and the row of the tab in
    /// front was drawn six times in the middle of whatever was being counted.
    private func fill(_ browser: Browser, _ count: Int, _ name: String) {
        for number in 0..<count {
            if browser.tabs.last?.isBlank != true { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "about:blank#\(name)-\(number)")!, title: "\(name) \(number)")
        }
    }

    /// The column's list, the one scroll view taller inside than out.
    private func column(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let scroll = view as? NSScrollView, let document = scroll.documentView, document.frame.height > scroll.frame.height + 300 { return scroll }
        for child in view.subviews { if let found = column(in: child) { return found } }
        return nil
    }

    private func scroll(_ scroll: NSScrollView, to y: CGFloat) async throws {
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await Task.sleep(for: .milliseconds(20))
    }
}
