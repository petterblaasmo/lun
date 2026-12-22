import XCTest
@testable import Search

/// What the welcome's rows say while things are brought over (Haul): each
/// kind under way until every browser has been read for it, then what came.
final class HaulTests: XCTestCase {
    func testAKindIsTickedOnceEveryBrowserIsRead() {
        var haul = Haul(passwords: 1, bookmarks: 2, history: 2)
        XCTAssertEqual(haul.lines[.bookmarks]?.stage, .coming)
        haul.landed(.bookmarks, 80)
        XCTAssertEqual(haul.lines[.bookmarks]?.stage, .coming, "the second browser is still to be read")
        XCTAssertEqual(haul.lines[.bookmarks]?.count, 80, "what has come is counted already")
        haul.landed(.bookmarks, 6)
        XCTAssertEqual(haul.lines[.bookmarks]?.stage, .here)
        XCTAssertEqual(haul.lines[.bookmarks]?.count, 86)
        XCTAssertEqual(haul.lines[.passwords]?.stage, .coming, "one kind doesn't end another")
    }

    func testAKindNotAskedForHasNoLine() {
        var haul = Haul(passwords: 0, bookmarks: 1, history: 0)
        XCTAssertNil(haul.lines[.passwords])
        XCTAssertNil(haul.lines[.history])
        haul.landed(.bookmarks, 1)
        XCTAssertEqual(haul.said, "1 bookmark")
    }

    func testNothingInABrowserIsNotARefusal() {
        var haul = Haul(passwords: 1, bookmarks: 1, history: 1)
        haul.landed(.passwords, 0)
        haul.landed(.bookmarks, 0)
        haul.landed(.history, 2)
        XCTAssertEqual(haul.lines[.passwords]?.stage, .here)
        XCTAssertEqual(haul.said, "0 passwords · 0 bookmarks · 2 places")
    }

    func testARefusalIsSaidAndNeverTicked() {
        var haul = Haul(passwords: 1, bookmarks: 1, history: 0)
        haul.landed(.passwords, trouble: "No key.")
        haul.landed(.bookmarks, 3)
        XCTAssertEqual(haul.lines[.passwords]?.stage, .refused)
        XCTAssertEqual(haul.said, "3 bookmarks\nNo key.")
    }

    /// One browser gave its passwords and the other didn't: they came, and
    /// the other is still said.
    func testWhatOneBrowserGaveIsTickedThoughAnotherRefused() {
        var haul = Haul(passwords: 2, bookmarks: 0, history: 0)
        haul.landed(.passwords, trouble: "Arc's passwords: no key.")
        XCTAssertEqual(haul.lines[.passwords]?.stage, .coming)
        haul.landed(.passwords, 42)
        XCTAssertEqual(haul.lines[.passwords]?.stage, .here)
        XCTAssertEqual(haul.troubles, ["Arc's passwords: no key."])
    }
}
