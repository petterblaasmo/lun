import AppKit
import JavaScriptCore
import WebKit
import XCTest
@testable import Search

/// ⌘ and a mouse wheel's notch zoom the page unless the page wants them
/// (WheelZoom.swift), and nothing of it stays listening in a page.
@MainActor
final class WheelZoomTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func notch(_ lines: Double = -1, _ keys: CGEventFlags = .maskCommand, over view: NSView? = nil,
                       inPoints: Bool = false, phase: Int64 = 0) throws -> NSEvent {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: inPoints ? .pixel : .line, wheelCount: 1, wheel1: 0, wheel2: 0, wheel3: 0))
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: inPoints ? 1 : 0)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: lines)
        cg.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(lines.rounded()))
        if inPoints { cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: lines) }
        cg.flags = keys
        if let view {
            // From no window, as a hidden run's events are: the place is
            // read as the window's own.
            let middle = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            cg.location = CGPoint(x: middle.x, y: (NSScreen.screens.first?.frame.height ?? 0) - middle.y)
        }
        return try XCTUnwrap(NSEvent(cgEvent: cg))
    }

    func testOnlyAWheelThatStepsWithCommandAlone() throws {
        XCTAssertTrue(WheelZoom.wants(try notch()))
        XCTAssertTrue(WheelZoom.wants(try notch(3)))
        for keys in [CGEventFlags(), .maskShift, .maskControl, .maskAlternate, [.maskCommand, .maskShift],
                     [.maskCommand, .maskControl], [.maskCommand, .maskAlternate]] {
            XCTAssertFalse(WheelZoom.wants(try notch(-1, keys)), "\(keys)")
        }
        XCTAssertFalse(WheelZoom.wants(try notch(-10, inPoints: true)), "a mouse that scrolls in points")
        XCTAssertFalse(WheelZoom.wants(try notch(-10, inPoints: true, phase: 2)), "a trackpad")
        XCTAssertFalse(WheelZoom.wants(try notch(0)))
    }

    func testByHandEachNotchCountsAndASpinIsHeld() {
        var hand = WheelZoom.Pace()
        XCTAssertTrue((0..<12).allSatisfy { hand.steps(at: 100 + Double($0) * 0.18) }, "turned a notch at a time")
        var quick = WheelZoom.Pace()
        XCTAssertTrue((0..<4).allSatisfy { quick.steps(at: 100 + Double($0) * 0.03) }, "four at once")
        // 150 notches in a second and a half.
        var spin = WheelZoom.Pace()
        let steps = (0..<150).filter { spin.steps(at: 100 + Double($0) * 0.01) }.count
        XCTAssertEqual(steps, 12, accuracy: 1)
        XCTAssertLessThan(pow(WheelZoom.step, CGFloat(steps)), 3 / 0.4, "not from the smallest size to the largest")
        XCTAssertTrue(spin.steps(at: 103), "and at rest again it is ready")
    }

    /// The listener itself, on a clock of the test's own.
    func testThePageListensOnlyWhileTheWheelIsTurnedWithCommand() throws {
        let context = try XCTUnwrap(JSContext())
        context.exceptionHandler = { _, error in XCTFail(error?.toString() ?? "a script threw") }
        context.evaluateScript("""
        var window = this, wheel = [], said = [], timers = [], now = 10000;
        window.addEventListener = function (name, listener, how) { if (how.passive !== false) throw 'passive'; wheel.push(listener); };
        window.removeEventListener = function (name, listener) { wheel = wheel.filter(function (l) { return l !== listener; }); };
        window.webkit = { messageHandlers: { officeScroll: { postMessage: function (m) { said.push(m.zoom); } } } };
        Date.now = function () { return now; };
        function setTimeout(run, ms) { timers.push({ run: run, at: now + ms }); return timers[timers.length - 1]; }
        function clearTimeout(timer) { timers = timers.filter(function (t) { return t !== timer; }); }
        function later(ms) {
          now += ms;
          var due = timers.filter(function (t) { return t.at <= now; });
          timers = timers.filter(function (t) { return t.at > now; });
          due.forEach(function (t) { t.run(); });
        }
        function notch(deltaY, meta, kept) {
          var event = { deltaY: deltaY, metaKey: meta, defaultPrevented: !!kept, preventDefault: function () { this.defaultPrevented = true; } };
          wheel.slice().forEach(function (listener) { listener(event); });
          return event.defaultPrevented;
        }
        """)
        func value(_ script: String) -> String { context.evaluateScript(script)?.toString() ?? "" }
        let listen = WheelZoom.listen
        XCTAssertEqual(value(listen), "true")
        XCTAssertEqual(value("wheel.length"), "1")
        XCTAssertEqual(value(listen + "; wheel.length"), "1", "told twice, it listens once")

        XCTAssertEqual(value("notch(-40, true) + ' ' + said"), "true 1", "closer, and the page doesn't scroll")
        XCTAssertEqual(value("notch(40, true) + ' ' + said"), "true 1,-1")
        XCTAssertEqual(value("notch(40, true, true) + ' ' + said"), "true 1,-1", "the page's own zoom")

        XCTAssertEqual(value("later(1400); notch(40, true); later(1400); wheel.length"), "1", "still turning")
        XCTAssertEqual(value("later(200); wheel.length + ' ' + timers.length"), "0 0", "at rest")
        XCTAssertEqual(value(listen + "; notch(40, false) + ' ' + wheel.length + ' ' + timers.length"), "false 0 0",
                       "without ⌘ the page scrolls, and is let go")
        XCTAssertEqual(value(listen + "; __officeZoom(false); wheel.length + ' ' + timers.length"), "0 0")
    }

    /// A real page, a real notch: the first one already counts.
    func testANotchZoomsAPageAndLeavesAMapItsOwn() async throws {
        _ = NSApplication.shared
        let tab = Tab(bench: true)
        defer { tab.close() }
        PageRoom.headless.house(tab)
        let page = tab.web

        func open(_ body: String) async throws {
            page.loadHTMLString("<!doctype html><title>\(body.count)</title><body style='margin:0;height:9000px'>\(body)", baseURL: nil)
            try await until("the page is there") { page.title == "\(body.count)" && !page.isLoading }
        }
        func number(_ script: String) async throws -> Double {
            (try await page.evaluateJavaScript(script) as? NSNumber)?.doubleValue ?? .nan
        }
        func listens() async throws -> Bool {
            try await page.evaluateJavaScript("!!(window.__officeZoom && window.__officeZoom.on)", contentWorld: Web.world) as? Bool ?? true
        }

        try await open("plain")
        let start = page.pageZoom
        page.scrollWheel(with: try notch(-1, over: page))
        try await until("a step out") { page.pageZoom < start }
        XCTAssertEqual(page.pageZoom, start / 1.1, accuracy: 0.001)
        var scrolled = try await number("scrollY")
        XCTAssertEqual(scrolled, 0, "zoomed, not scrolled")
        page.scrollWheel(with: try notch(1, over: page))
        try await until("and back in") { page.pageZoom > start - 0.001 }

        // Without ⌘ it scrolls again, and nothing is left listening.
        page.scrollWheel(with: try notch(-1, [], over: page))
        for _ in 0..<200 where scrolled == 0 {
            try await Task.sleep(for: .milliseconds(20))
            scrolled = try await number("scrollY")
        }
        XCTAssertGreaterThan(scrolled, 0)
        XCTAssertEqual(page.pageZoom, start, accuracy: 0.001)
        let left = try await listens()
        XCTAssertFalse(left)

        try await open("""
            <div style='height:9000px'></div><script>window.took = 0;
            document.querySelector('div').addEventListener('wheel', function (e) { if (e.metaKey) { e.preventDefault(); took++; } }, { passive: false });</script>
            """)
        page.scrollWheel(with: try notch(-1, over: page))
        var took = 0.0
        for _ in 0..<200 where took == 0 {
            try await Task.sleep(for: .milliseconds(20))
            took = try await number("took")
        }
        XCTAssertEqual(took, 1, "the map has its notch")
        XCTAssertEqual(page.pageZoom, start, accuracy: 0.001, "and Lun leaves it alone")
    }

    private func until(_ what: String, _ check: () -> Bool) async throws {
        for _ in 0..<500 {
            if check() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("never: \(what)")
    }
}
