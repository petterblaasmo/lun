import AppKit
import XCTest
@testable import Search

/// Choosing pages in History: ranges with ⇧, ticks, the arrows, and what
/// stays chosen while the list grows, shrinks or becomes another.
final class HistoryPickTests: XCTestCase {
    private let order = ["a", "b", "c", "d", "e", "f"]

    func testAShiftClickTakesTheRangeFromTheLastOneClicked() {
        var pick = HistoryPick()
        pick.land(on: "b")
        XCTAssertEqual(pick.chosen, [], "a click chooses nothing")
        pick.extend(to: "d", in: order)
        XCTAssertEqual(pick.chosen, ["b", "c", "d"])
        // Again, nearer: the range follows, from where it began.
        pick.extend(to: "c", in: order)
        XCTAssertEqual(pick.chosen, ["b", "c"])
        // And the other way.
        pick.extend(to: "a", in: order)
        XCTAssertEqual(pick.chosen, ["a", "b"])
    }

    func testAShiftClickWithNothingClickedBeforeTakesThatPageAlone() {
        var pick = HistoryPick()
        pick.extend(to: "c", in: order)
        XCTAssertEqual(pick.chosen, ["c"])
        pick.extend(to: "e", in: order)
        XCTAssertEqual(pick.chosen, ["c", "d", "e"], "and is where the next one starts")
    }

    func testATickIsOnePageAndARangeStandsBesideIt() {
        var pick = HistoryPick()
        pick.toggle("a")
        pick.toggle("d")
        XCTAssertEqual(pick.chosen, ["a", "d"])
        pick.extend(to: "f", in: order)
        XCTAssertEqual(pick.chosen, ["a", "d", "e", "f"], "the one ticked before stays")
        pick.extend(to: "e", in: order)
        XCTAssertEqual(pick.chosen, ["a", "d", "e"], "drawn back in, the range alone gives way")
        pick.toggle("a")
        XCTAssertEqual(pick.chosen, ["d", "e"])
    }

    func testTheArrowsMoveAndWithShiftChoose() {
        var pick = HistoryPick()
        XCTAssertTrue(pick.move(1, choosing: false, in: order))
        XCTAssertEqual(pick.cursor, "a", "into the list at its top")
        XCTAssertTrue(pick.move(1, choosing: false, in: order))
        XCTAssertEqual(pick.cursor, "b")
        XCTAssertEqual(pick.chosen, [])
        XCTAssertTrue(pick.move(1, choosing: true, in: order))
        XCTAssertTrue(pick.move(1, choosing: true, in: order))
        XCTAssertEqual(pick.chosen, ["b", "c", "d"])
        XCTAssertTrue(pick.move(-1, choosing: true, in: order))
        XCTAssertEqual(pick.chosen, ["b", "c"], "back up lets go of the last")
        // Without ⇧ it moves on, and what is chosen stays.
        XCTAssertTrue(pick.move(1, choosing: false, in: order))
        XCTAssertEqual(pick.cursor, "d")
        XCTAssertEqual(pick.chosen, ["b", "c"])
        XCTAssertTrue(pick.move(1, choosing: true, in: order))
        XCTAssertEqual(pick.chosen, ["b", "c", "d", "e"], "another range beside the first")
    }

    func testTheArrowsStopAtTheEndsAndLeaveByTheTop() {
        var pick = HistoryPick()
        pick.land(on: "e")
        XCTAssertTrue(pick.move(10, choosing: false, in: order))
        XCTAssertEqual(pick.cursor, "f")
        XCTAssertTrue(pick.move(1, choosing: true, in: order))
        XCTAssertEqual(pick.chosen, ["f"])
        XCTAssertTrue(pick.move(-order.count, choosing: false, in: order))
        XCTAssertEqual(pick.cursor, "a")
        XCTAssertTrue(pick.move(-1, choosing: true, in: order), "choosing, it stays in the list")
        XCTAssertFalse(pick.move(-1, choosing: false, in: order), "up from the first is the search field")
        XCTAssertFalse(pick.move(1, choosing: false, in: []))
    }

    func testMorePagesUnderItLeaveTheChoiceAlone() {
        var pick = HistoryPick()
        pick.toggle("e")
        pick.extend(to: "f", in: order)
        let longer = order + ["g", "h"]
        XCTAssertEqual(pick.chosen, ["e", "f"])
        pick.extend(to: "h", in: longer)
        XCTAssertEqual(pick.chosen, ["e", "f", "g", "h"], "and a range goes on into them")
    }

    func testAnotherSearchKeepsOnlyWhatItShows() {
        var pick = HistoryPick()
        pick.chooseAll(order)
        pick.keep(["b", "e", "x"])
        XCTAssertEqual(pick.chosen, ["b", "e"], "what isn't listed can't be removed unseen")
        XCTAssertNil(pick.cursor)
        // No range from a page of the last list.
        pick.extend(to: "x", in: ["b", "e", "x"])
        XCTAssertEqual(pick.chosen, ["b", "e", "x"])
        pick.letGo()
        XCTAssertEqual(pick.chosen, [])
    }

    func testAfterRemovingTheKeysAreOnWhatTookItsPlace() {
        var pick = HistoryPick()
        pick.land(on: "b")
        pick.extend(to: "d", in: order)
        pick.remove(["b", "c", "d"], from: order)
        XCTAssertEqual(pick.chosen, [])
        XCTAssertEqual(pick.cursor, "e")
        pick.land(on: "f")
        pick.remove(["f"], from: ["a", "e", "f"])
        XCTAssertEqual(pick.cursor, "e", "the last one gone, the one before it")
        pick.remove(["a", "e"], from: ["a", "e"])
        XCTAssertNil(pick.cursor)
        // One removed by its cross leaves what was chosen, and the keys.
        pick.toggle("c")
        pick.remove(["a"], from: order)
        XCTAssertEqual(pick.chosen, ["c"])
        XCTAssertEqual(pick.cursor, "c")
    }

    func testTheKeysHeldWithAClick() {
        XCTAssertEqual(HistoryClick([]), .here)
        XCTAssertEqual(HistoryClick(.command), .behind)
        XCTAssertEqual(HistoryClick([.command, .shift]), .front)
        XCTAssertEqual(HistoryClick(.shift), .range)
        XCTAssertEqual(HistoryClick([.capsLock, .numericPad]), .here, "Caps Lock is no key held")
        XCTAssertEqual(HistoryClick([.capsLock, .command]), .behind)
    }

    func testWhatTheKeysMean() {
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], _ typed: String = "") -> HistoryKey? {
            HistoryKey(code: code, characters: typed, flags: flags)
        }
        let arrow: NSEvent.ModifierFlags = [.numericPad, .function]
        XCTAssertEqual(key(125, arrow), .move(.row, down: true, choosing: false))
        XCTAssertEqual(key(126, arrow.union(.shift)), .move(.row, down: false, choosing: true))
        XCTAssertEqual(key(121, .function), .move(.page, down: true, choosing: false))
        XCTAssertEqual(key(115, .function), .move(.end, down: false, choosing: false))
        XCTAssertNil(key(125, arrow.union(.command)), "⌘↓ is not the list's")
        XCTAssertEqual(key(36), .open(.here))
        XCTAssertEqual(key(76, .numericPad), .open(.here), "the keypad's Enter")
        XCTAssertEqual(key(36, .command), .open(.behind))
        XCTAssertEqual(key(36, [.command, .shift]), .open(.front))
        XCTAssertNil(key(36, .shift))
        XCTAssertEqual(key(49), .tick)
        XCTAssertEqual(key(51), .remove)
        XCTAssertEqual(key(117, .function), .remove)
        XCTAssertNil(key(51, [.command, .shift]), "⇧⌘⌫ is Clear Browsing Data")
        XCTAssertEqual(key(53), .letGo)
        XCTAssertEqual(key(0, .command, "a"), .all)
        XCTAssertNil(key(0, [], "a"))
    }
}
