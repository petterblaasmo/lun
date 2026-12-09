import XCTest
@testable import Search

/// The downloads card brought in by resting the pointer on its button, as
/// Arc's downloads shelf is (#1238): in after a rest, never on a pass, away
/// a grace after the pointer leaves both the button and the card, and kept
/// once the pointer goes onto it. Timers are a clock of the test's own.
@MainActor
final class DownloadsHoverTests: XCTestCase {
    /// Work waiting on a delay, run when the test's clock passes it.
    private final class Clock {
        var now: TimeInterval = 0
        var waiting: [(at: TimeInterval, id: Int, work: @MainActor () -> Void)] = []
        private var next = 0

        var later: DownloadsHover.Later {
            { [unowned self] delay, work in
                next += 1
                let id = next
                waiting.append((now + delay, id, work))
                return { [unowned self] in waiting.removeAll { $0.id == id } }
            }
        }

        @MainActor func pass(_ time: TimeInterval) {
            now += time
            while let due = waiting.filter({ $0.at <= now }).min(by: { $0.at < $1.at }) {
                waiting.removeAll { $0.id == due.id }
                due.work()
            }
        }
    }

    private var clock = Clock()
    private var shown = false
    private var listed = true
    private var shows = 0
    private var hides = 0

    private func hover() -> DownloadsHover {
        DownloadsHover(canShow: { [unowned self] in listed },
                       isShown: { [unowned self] in shown },
                       show: { [unowned self] in shown = true; shows += 1 },
                       hide: { [unowned self] in shown = false; hides += 1 },
                       later: clock.later)
    }

    override func setUp() {
        super.setUp()
        clock = Clock()
        shown = false
        listed = true
        shows = 0
        hides = 0
    }

    func testRestingOnTheButtonBringsTheCardInAfterTheDelay() {
        let hover = hover()
        hover.buttonEntered()
        clock.pass(DownloadsHover.rest - 0.05)
        XCTAssertFalse(shown, "not before the pointer has rested")
        clock.pass(0.1)
        XCTAssertTrue(shown, "in once it has")
        XCTAssertTrue(hover.passing)
    }

    func testAQuickPassShowsNothing() {
        let hover = hover()
        hover.buttonEntered()
        clock.pass(0.15)
        hover.buttonExited()
        clock.pass(1)
        XCTAssertEqual(shows, 0, "crossing the button on the way elsewhere brings nothing")
    }

    func testNothingComesWithNothingToList() {
        listed = false
        let hover = hover()
        hover.buttonEntered()
        clock.pass(1)
        XCTAssertEqual(shows, 0)
        // Nor when the list empties while the pointer rests.
        listed = true
        hover.buttonExited()
        hover.buttonEntered()
        listed = false
        clock.pass(1)
        XCTAssertEqual(shows, 0)
    }

    func testLeavingPutsItAwayAfterTheGrace() {
        let hover = hover()
        hover.buttonEntered()
        clock.pass(DownloadsHover.rest)
        hover.buttonExited()
        clock.pass(DownloadsHover.grace - 0.05)
        XCTAssertTrue(shown, "still there while the pointer may be on its way to it")
        clock.pass(0.1)
        XCTAssertFalse(shown, "away once the grace is over")
        XCTAssertEqual(hides, 1)
        XCTAssertFalse(hover.passing)
    }

    func testComingBackWithinTheGraceKeepsItIn() {
        let hover = hover()
        hover.buttonEntered()
        clock.pass(DownloadsHover.rest)
        hover.buttonExited()
        clock.pass(0.1)
        hover.buttonEntered()
        clock.pass(1)
        XCTAssertTrue(shown)
        XCTAssertEqual(hides, 0)
        XCTAssertEqual(shows, 1, "the card already in isn't brought in again")
    }

    func testGoingOntoTheCardKeepsIt() {
        let hover = hover()
        hover.buttonEntered()
        clock.pass(DownloadsHover.rest)
        hover.buttonExited()
        clock.pass(0.1)
        hover.cardEntered()
        XCTAssertFalse(hover.passing, "kept from here on")
        clock.pass(1)
        hover.cardExited()
        clock.pass(1)
        XCTAssertTrue(shown, "kept: it stays as a clicked card does, after the pointer leaves it")
        XCTAssertEqual(hides, 0)
    }

    func testAClickKeepsTheCardThePointerBroughtIn() {
        let hover = hover()
        hover.buttonEntered()
        clock.pass(DownloadsHover.rest)
        XCTAssertTrue(hover.clicked(), "the click is taken: the card stays")
        hover.buttonExited()
        clock.pass(1)
        XCTAssertTrue(shown)
    }

    func testAClickOtherwiseDoesWhatItAlwaysHas() {
        let hover = hover()
        // Before the rest is over: the click opens it, and no second card comes.
        hover.buttonEntered()
        clock.pass(0.1)
        XCTAssertFalse(hover.clicked())
        shown = true
        clock.pass(1)
        XCTAssertEqual(shows, 0)
        hover.buttonExited()
        clock.pass(1)
        XCTAssertTrue(shown, "a clicked card isn't put away by the pointer leaving")
        // A card open already, by a click: a second click closes it as before.
        XCTAssertFalse(hover.clicked())
    }

    func testACardPutAwayElsewhereIsForgotten() {
        let hover = hover()
        hover.buttonEntered()
        clock.pass(DownloadsHover.rest)
        // Escape, a click elsewhere: the card goes, the pointer still on the button.
        shown = false
        hover.closed()
        // Opened again by a click or ⇧⌘J: not the pointer's to take away.
        shown = true
        hover.buttonExited()
        clock.pass(1)
        XCTAssertTrue(shown)
        XCTAssertEqual(hides, 0)
    }
}
