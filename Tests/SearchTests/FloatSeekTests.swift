import JavaScriptCore
import XCTest
@testable import Search

/// The page's side of the floating video's line (#1801), on a video made up
/// here: where it is sent as the line is held and let go, and how long it
/// says it is. The line itself is in FloatGestureTests.
@MainActor final class FloatSeekTests: XCTestCase {
    /// A video that takes its time: sent somewhere, it is seeking until
    /// `arrive()`. `log` is everything asked of it.
    private func page() throws -> JSContext {
        let page = try XCTUnwrap(JSContext())
        page.exceptionHandler = { _, error in XCTFail(error?.toString() ?? "JavaScript error") }
        page.evaluateScript("""
        var window = this, log = [], heard = [];
        var video = {
          at: 15, duration: 60, paused: false, seeking: false,
          get currentTime() { return this.at; },
          set currentTime(to) { this.at = to; this.seeking = true; log.push(to); },
          pause: function () { this.paused = true; log.push('pause'); },
          play: function () { this.paused = false; log.push('play'); return { catch: function () {} }; },
          addEventListener: function (_, f) { heard.push(f); },
          removeEventListener: function (_, f) { heard = heard.filter(function (g) { return g !== f; }); },
          closest: function () { return null; }
        };
        var document = { querySelector: function () { return video; } };
        function arrive() { video.seeking = false; heard.slice().forEach(function (f) { f(); }); }
        """)
        return page
    }

    private func log(_ page: JSContext) -> String { page.evaluateScript("log.join(' ')").toString() }

    func testAClickIsOneMoveAndNothingElse() throws {
        let page = try page()
        page.evaluateScript(Isolate.seek(to: 42, held: false))
        XCTAssertEqual(log(page), "42")
    }

    func testHeldItStandsStillAndGoesToOnePlaceAtATime() throws {
        let page = try page()
        for to in [20.0, 25, 30, 35] { page.evaluateScript(Isolate.seek(to: to, held: true)) }
        XCTAssertEqual(log(page), "pause 20", "there first")
        page.evaluateScript("arrive()")
        XCTAssertEqual(log(page), "pause 20 35", "and then the latest")
        page.evaluateScript("arrive()")
        XCTAssertEqual(log(page), "pause 20 35")
        page.evaluateScript(Isolate.seek(to: 36, held: true))
        page.evaluateScript(Isolate.seek(to: 37, held: true))
        page.evaluateScript(Isolate.seek(to: 38, held: false))
        page.evaluateScript("arrive()")
        XCTAssertEqual(log(page), "pause 20 35 36 38 play", "let go, there at once and playing on")
        XCTAssertEqual(page.evaluateScript("heard.length").toInt32(), 0)
    }

    /// Pressed and pulled at once, it is still on its way to where it was
    /// pressed: stopped there, WebKit left it on its way for good.
    func testItIsNotStoppedOnItsWaySomewhere() throws {
        let page = try page()
        page.evaluateScript(Isolate.seek(to: 20, held: false))
        page.evaluateScript(Isolate.seek(to: 30, held: true))
        XCTAssertEqual(log(page), "20")
        page.evaluateScript("arrive()")
        XCTAssertEqual(log(page), "20 pause 30")
        // Let go before it ever got there, it was never stopped.
        let quick = try self.page()
        quick.evaluateScript(Isolate.seek(to: 20, held: false))
        quick.evaluateScript(Isolate.seek(to: 30, held: true))
        quick.evaluateScript(Isolate.seek(to: 40, held: false))
        quick.evaluateScript("arrive()")
        XCTAssertEqual(log(quick), "20 40")
    }

    func testAPausedVideoStaysPaused() throws {
        let page = try page()
        page.evaluateScript("video.paused = true")
        page.evaluateScript(Isolate.seek(to: 20, held: true))
        page.evaluateScript(Isolate.seek(to: 30, held: false))
        XCTAssertEqual(log(page), "20 30")
    }

    func testNeverToTheVeryEnd() throws {
        let page = try page()
        page.evaluateScript(Isolate.seek(to: 60, held: false))
        page.evaluateScript(Isolate.seek(to: -3, held: false))
        XCTAssertEqual(log(page), "59.5 0")
    }

    func testHowLongItIsAndNoughtForOneWithNoEnd() throws {
        let page = try page()
        func now() throws -> [Double] {
            try XCTUnwrap(page.evaluateScript(Isolate.where_)?.toArray() as? [NSNumber]).map(\.doubleValue)
        }
        XCTAssertEqual(try now(), [0.25, 1, 60])
        // WebKit's live stream, and a player's made-up length for one.
        for length in ["Infinity", "1073741824"] {
            page.evaluateScript("video.duration = \(length)")
            XCTAssertEqual(try now(), [0, 1, 0], length)
            page.evaluateScript("video.paused = true")
            XCTAssertEqual(try now(), [0, 0, 0], length)
            page.evaluateScript("video.paused = false")
        }
        // YouTube's: how long it has been on so far, and a mark on its clock.
        page.evaluateScript("""
        video.duration = 7200;
        video.closest = function () { return { querySelector: function (s) { return s === '.ytp-time-display.ytp-live' ? {} : null; } }; };
        """)
        XCTAssertEqual(try now(), [0, 1, 0])
    }

    func testAPlaceAsAPlayerWritesIt() {
        XCTAssertEqual([0, 9.9, 65, 3599, 3729, -4, .infinity].map(Float.clock), ["0:00", "0:09", "1:05", "59:59", "1:02:09", "0:00", "0:00"])
    }
}
