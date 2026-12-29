import XCTest
@testable import Search

/// A page's copy a moment after the click (LateCopy, #1784). The whole path,
/// a click handed to a worker and the text on a clipboard, is
/// Tests/late_copy.py.
final class LateCopyTests: XCTestCase {
    func testOnlyAnOlderWebKitNeedsIt() {
        XCTAssertTrue(LateCopy.lacking("20621.3.11"), "macOS 15")
        XCTAssertTrue(LateCopy.lacking("19618.3.11.11.5"), "macOS 14")
        XCTAssertTrue(LateCopy.lacking("21624.2.5.11.8"), "macOS 26.5")
        XCTAssertFalse(LateCopy.lacking("21624.4.5.11.5"), "macOS 26.6")
        XCTAssertFalse(LateCopy.lacking("22625.1.29"), "macOS 27")
        XCTAssertFalse(LateCopy.lacking(nil))
        XCTAssertFalse(LateCopy.lacking("beta"))
    }

    func testOnlyTheFrontTabRightAfterInputAndNeverAnAgent() {
        XCTAssertNil(LateCopy.refusal(agent: false, front: true, input: true, size: 40))
        XCTAssertEqual(LateCopy.refusal(agent: true, front: true, input: true, size: 40), "agent")
        XCTAssertEqual(LateCopy.refusal(agent: false, front: false, input: true, size: 40), "not in front")
        XCTAssertEqual(LateCopy.refusal(agent: false, front: true, input: false, size: 40), "no gesture")
        XCTAssertEqual(LateCopy.refusal(agent: false, front: true, input: true, size: LateCopy.limit + 1), "too long")
    }

    /// A click counts for the frame's own site, not for another's.
    func testAClickCountsForItsOwnSiteForFiveSeconds() {
        var input = PopupGesture()
        input.record(origin: "https://chat.test:443", kind: "input", mainFrame: true, now: 10)
        XCTAssertTrue(input.recent(in: "https://chat.test:443", now: 14.9))
        XCTAssertFalse(input.recent(in: "https://chat.test:443", now: 15.1))
        XCTAssertFalse(input.recent(in: "https://ad.test:443", now: 11))
        XCTAssertFalse(input.recent(in: nil, now: 11))
    }
}
