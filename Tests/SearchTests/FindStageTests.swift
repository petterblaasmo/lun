import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

@MainActor
final class FindStageTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        // Whatever the Mac running the tests has chosen (CI's has Reduce
        // Motion on).
        Motion.testReduceMotion = false
    }

    override func tearDown() {
        Motion.testReduceMotion = nil
        Motion.instant = false
        super.tearDown()
    }

    func testFindBarFollowsFocusedPaneAndStageLayout() async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        let left = Tab(bench: true)
        let right = Tab(bench: true)
        let stage = PaneStage(frame: CGRect(x: 0, y: 0, width: 1000, height: 500))
        var pair = TabSplit(left: left.id, right: right.id)
        stage.show([left, right], split: pair, focused: right.id)
        stage.showFind(browser)
        let window = makeWindow(stage)
        defer { window.close() }
        stage.layoutSubtreeIfNeeded()
        let bar = try XCTUnwrap(stage.subviews.compactMap { $0 as? NSHostingView<FindBar> }.first)
        XCTAssertTrue(bar.superview === stage)
        XCTAssertEqual(bar.frame.maxX, 1000, accuracy: 0.1)
        XCTAssertEqual(bar.frame.minY, 0)
        try await assertControlsHit(in: bar, stage: stage)

        pair.fraction = 0.35
        stage.show([left, right], split: pair, focused: left.id)
        stage.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.frame.maxX, (1000 - PaneStage.gutter) * 0.35, accuracy: 0.1)
        try await assertControlsHit(in: bar, stage: stage)

        stage.frame.size.width = 520
        stage.layoutSubtreeIfNeeded()
        try await assertControlsHit(in: bar, stage: stage, narrow: true)

        stage.frame.size = CGSize(width: 420, height: 250)
        stage.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.frame.maxX, 420, accuracy: 0.1)
        XCTAssertFalse(bar.isHidden)
        try await assertControlsHit(in: bar, stage: stage)
        stage.showFind(nil)
        try await waitUntil("the bar goes") { bar.superview == nil }
    }

    /// ⌘F's bar slides and fades in and out: closed, it is there until it
    /// has faded, and only to be looked at.
    func testTheBarIsTakenAwayOnceItIsOut() async throws {
        let (stage, browser, _, window) = makeStage()
        defer { window.close() }
        stage.showFind(browser)
        let bar = try findBar(in: stage)
        try await waitUntil("the bar is in its place") { (bar.shown?.opacity ?? 0) > 0.999 && abs(bar.shown?.offset ?? 1) < 0.01 }
        XCTAssertFalse(bar.leaving)
        try await assertControlsHit(in: bar, stage: stage)

        stage.showFind(nil)
        XCTAssertTrue(bar.superview === stage, "still fading")
        XCTAssertTrue(bar.leaving)
        XCTAssertTrue(bar.isAccessibilityHidden())
        let close = bar.convert(closePoint(in: bar), to: stage.superview)
        let hit = stage.hitTest(close)
        XCTAssertFalse(hit === bar || hit?.isDescendant(of: bar) == true, "a press goes to what is under it")
        // The stage laid out again on the way: still over the page's corner.
        stage.frame.size.width = 700
        stage.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.frame.maxX, 700, accuracy: 0.1)
        // Told so again, as SwiftUI does on any change to the window.
        stage.showFind(nil)
        try await waitUntil("the bar goes") { bar.superview == nil }
        // And the next one is a bar of its own.
        stage.showFind(browser)
        XCTAssertFalse(try findBar(in: stage) === bar)
    }

    /// ⌘F while the bar is on its way out: the same bar turns round, and the
    /// end of the way out it was on doesn't take it away.
    func testFindAgainOnTheWayOutTurnsTheSameBarRound() async throws {
        let (stage, browser, _, window) = makeStage()
        defer { window.close() }
        stage.showFind(browser)
        let bar = try findBar(in: stage)
        try await waitUntil("the bar is drawn") { (bar.shown?.opacity ?? 0) > 0.9 }
        for _ in 0..<3 {
            stage.showFind(nil)
            XCTAssertTrue(bar.leaving)
            // On its way as far as Core Animation knows, without a wait a
            // busy runner could make longer than the way out.
            CATransaction.flush()
            stage.showFind(browser)
            XCTAssertFalse(bar.leaving)
        }
        // Longer than any of the ways out had left.
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertTrue(bar.superview === stage, "nothing takes it away later")
        XCTAssertEqual(stage.subviews.filter { $0 is NSHostingView<FindBar> }.count, 1)
        XCTAssertFalse(bar.isAccessibilityHidden())
        XCTAssertEqual(bar.shown?.opacity ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(bar.shown?.offset ?? -1, 0, accuracy: 0.01)
        try await assertControlsHit(in: bar, stage: stage)
    }

    /// With Reduce animations on, or the Mac's Reduce Motion, it is there
    /// and gone at once, as every bar is.
    func testNothingSlidesWhereNothingShouldMove() throws {
        for still in [{ Motion.testReduceMotion = true }, { Motion.testReduceMotion = false; Motion.instant = true }] {
            still()
            let (stage, browser, _, window) = makeStage()
            defer { window.close() }
            stage.showFind(browser)
            let bar = try findBar(in: stage)
            XCTAssertEqual(bar.layer?.animationKeys() ?? [], [])
            stage.showFind(nil)
            XCTAssertNil(bar.superview)
        }
    }

    /// Closing empties the search; the bar goes with the words it had, and
    /// comes back without them.
    func testTheBarKeepsItsWordsAsItGoes() async throws {
        let (stage, browser, _, window) = makeStage()
        defer { browser.closeFind(); window.close() }
        browser.finding = true
        browser.needle = "orchid"
        stage.showFind(browser)
        let bar = try findBar(in: stage)
        try await waitUntil("the bar is drawn") { (bar.shown?.opacity ?? 0) > 0.9 }

        browser.closeFind()
        stage.showFind(nil)
        XCTAssertEqual(browser.needle, "")
        XCTAssertEqual(textField(in: bar)?.stringValue, "orchid")
        XCTAssertEqual(bar.rootView.seeking.needle, "orchid")
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(textField(in: bar)?.stringValue, "orchid")
        XCTAssertEqual(browser.needle, "", "nor are they written back into the next search")

        browser.finding = true
        stage.showFind(browser)
        let back = try findBar(in: stage)
        XCTAssertTrue(back.rootView.seeking === browser.seeking)
        try await waitUntil("the field is empty again") { self.textField(in: back)?.stringValue == "" }
        // Closed and opened before the stage heard of either.
        browser.needle = "fern"
        browser.closeFind()
        browser.finding = true
        stage.showFind(browser)
        XCTAssertTrue(try findBar(in: stage) === back)
        XCTAssertTrue(back.rootView.seeking === browser.seeking)
        XCTAssertEqual(browser.needle, "")
    }

    /// The accounts under a sign-in box go the same way. Theirs is a fade,
    /// which Reduce Motion keeps, with nothing travelling; Reduce animations
    /// doesn't.
    func testTheAccountsFadeWithoutTravellingUnderReduceMotion() async throws {
        let (stage, browser, tab, window) = makeStage()
        defer { window.close() }
        let asked = Browser.Suggesting(tab: tab.id, spot: CGRect(x: 40, y: 80, width: 280, height: 30), logins: [],
                                       host: "example.com", clear: false, appleOffer: "example.com")
        Motion.testReduceMotion = true
        stage.showAccounts((browser, asked))
        let list = try XCTUnwrap(stage.subviews.compactMap { $0 as? AccountHost }.first)
        XCTAssertEqual(list.layer?.animationKeys() ?? [], [], "there at once")
        try await waitUntil("the list is drawn") { list.shown != nil }
        stage.showAccounts(nil)
        XCTAssertTrue(list.leaving)
        XCTAssertNil(PaneStage.accountCard(), "the bench finds no list")
        let moving = try XCTUnwrap(list.layer?.animation(forKey: "slide.offset") as? CABasicAnimation)
        XCTAssertEqual(moving.toValue as? CGFloat, 0)
        XCTAssertEqual(moving.duration, 0.12)
        try await waitUntil("the list goes") { list.superview == nil }

        stage.showAccounts((browser, asked))
        let next = try XCTUnwrap(stage.subviews.compactMap { $0 as? AccountHost }.first)
        try await waitUntil("the list is drawn") { next.shown != nil }
        Motion.instant = true
        stage.showAccounts(nil)
        XCTAssertNil(next.superview)
    }

    func testCloseButtonClearsFindWithoutClickingPageAfterStatusChanges() async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        let tab = browser.benchOpen(URL(string: "about:blank")!)
        browser.activeID = tab.id
        let stage = PaneStage(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        stage.show([tab], split: nil, focused: tab.id)
        let window = makeWindow(stage)
        defer { browser.closeFind(); window.close() }
        let web = tab.web
        web.loadHTMLString("""
            <body style="margin:0;min-height:100vh" onclick="window.pageClicks++">
            orchid orchid orchid
            <script>window.pageClicks = 0; window.findFixtureReady = true;</script>
            </body>
            """, baseURL: URL(string: "https://find-stage.invalid/"))
        try await waitUntil("the fixture page loads") {
            (try? await web.evaluateJavaScript("window.findFixtureReady")) as? Bool == true
        }
        browser.openFind()
        stage.showFind(browser)
        stage.layoutSubtreeIfNeeded()
        let bar = try XCTUnwrap(stage.subviews.compactMap { $0 as? NSHostingView<FindBar> }.first)
        try await assertControlsHit(in: bar, stage: stage)

        for query in ["orchid", "missing", "", "orchid"] {
            browser.needle = query
            try await waitUntil("find finishes searching for \(query)") {
                !browser.findBusy && (query.isEmpty || browser.findResult != nil)
            }
            XCTAssertEqual(browser.findStatus, query.isEmpty ? nil : query == "missing" ? "No matches" : "1 of 3")
            try await assertControlsHit(in: bar, stage: stage)
        }
        let highlighted = try await web.evaluateJavaScript("CSS.highlights.get('search-find-match')?.size ?? 0")
        XCTAssertEqual(highlighted as? Int, 3)

        let point = bar.convert(closePoint(in: bar), to: nil)
        let target = try XCTUnwrap(stage.hitTest(stage.superview!.convert(point, from: nil)))
        XCTAssertTrue(target === bar || target.isDescendant(of: bar), "X must receive the press before the page")
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ))
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(20))
        }
        try await waitUntil("X closes Find and clears page highlights") {
            guard !browser.finding else { return false }
            return (try await web.evaluateJavaScript("CSS.highlights.get('search-find-match')?.size ?? 0")) as? Int == 0
        }
        XCTAssertEqual(browser.needle, "")
        XCTAssertNil(browser.findResult)
        XCTAssertNil(browser.findStatus)
        let clicks = try await web.evaluateJavaScript("window.pageClicks")
        XCTAssertEqual(clicks as? Int, 0)
    }

    /// One page on the stage, in a window off every screen.
    private func makeStage() -> (PaneStage, Browser, Search.Tab, NSWindow) {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        let tab = Tab(bench: true)
        let stage = PaneStage(frame: CGRect(x: 0, y: 0, width: 800, height: 500))
        stage.show([tab], split: nil, focused: tab.id)
        let window = makeWindow(stage)
        stage.layoutSubtreeIfNeeded()
        return (stage, browser, tab, window)
    }

    private func findBar(in stage: PaneStage) throws -> SlidingHost<FindBar> {
        try XCTUnwrap(stage.subviews.compactMap { $0 as? SlidingHost<FindBar> }.first)
    }

    private func makeWindow(_ stage: PaneStage) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000,
                                                 width: stage.frame.width, height: stage.frame.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = stage
        window.orderFrontRegardless()
        return window
    }

    private func textField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField { return field }
        return view.subviews.compactMap { textField(in: $0) }.first
    }

    private func closePoint(in bar: NSHostingView<FindBar>, narrow: Bool = false) -> NSPoint {
        // The 28pt X sits inside 12pt outer and 6pt inner trailing padding.
        NSPoint(x: bar.bounds.maxX - 12 - 6 - 14, y: 32)
    }

    private func assertControlsHit(in bar: NSHostingView<FindBar>, stage: PaneStage,
                                   narrow: Bool = false) async throws {
        // Let the existing 0.14s missed-result animation finish before checking the final layout.
        try await Task.sleep(for: .milliseconds(250))
        stage.layoutSubtreeIfNeeded()
        let field = try XCTUnwrap(textField(in: bar))
        let fieldPoint = field.convert(NSPoint(x: 2, y: field.bounds.midY), to: stage.superview)
        let fieldHit = stage.hitTest(fieldPoint)
        XCTAssertTrue(fieldHit === bar || fieldHit?.isDescendant(of: bar) == true, "Find field must keep its click")
        let beforeField = field.convert(NSPoint(x: -52, y: field.bounds.midY), to: stage)
        XCTAssertNil(bar.hitTest(beforeField), "empty space left of the pill must pass through after resizing")
        let close = closePoint(in: bar, narrow: narrow)
        let labels = ["Close Find on Page", "Search options"] + (narrow ? [] : ["Next match", "Previous match"])
        for (index, label) in labels.enumerated() {
            let point = bar.convert(NSPoint(x: close.x - CGFloat(index) * 32, y: close.y), to: stage.superview)
            let hit = stage.hitTest(point)
            XCTAssertTrue(hit === bar || hit?.isDescendant(of: bar) == true, "\(label) must keep its click")
        }
        for point in [NSPoint(x: 2, y: 32), NSPoint(x: bar.bounds.midX, y: 2),
                      NSPoint(x: bar.bounds.maxX - 13, y: 13), NSPoint(x: bar.bounds.maxX - 2, y: 32),
                      NSPoint(x: bar.bounds.midX, y: bar.bounds.maxY - 2)] {
            XCTAssertNil(bar.hitTest(bar.convert(point, to: stage)), "empty padding must pass through")
        }
    }

    private func waitUntil(_ message: String, _ predicate: () async throws -> Bool) async throws {
        for _ in 0..<200 {
            if try await predicate() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("Timed out waiting for \(message)")
        throw NSError(domain: "FindStageTests", code: 1)
    }
}
