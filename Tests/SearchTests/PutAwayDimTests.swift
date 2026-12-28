import XCTest
@testable import Search

/// #590: a grouped tab holding no page has its icon dimmed in the column,
/// and lit under the pointer as every other row's is: only its ground lit
/// up, its icon stayed dimmed. Its title is never dimmed
/// (SleepLooksAwakeDrawnTests).
final class PutAwayDimTests: XCTestCase {
    func testAGroupedSleepingRowIsDimmedAtRest() {
        XCTAssertTrue(PutAwayDim.on(grouped: true, asleep: true, live: false, hovering: false))
    }

    func testItBrightensUnderThePointer() {
        XCTAssertFalse(PutAwayDim.on(grouped: true, asleep: true, live: false, hovering: true))
    }

    func testOnlyAGroupedSleepingRowThatIsNotLive() {
        XCTAssertFalse(PutAwayDim.on(grouped: false, asleep: true, live: false, hovering: false))
        XCTAssertFalse(PutAwayDim.on(grouped: true, asleep: false, live: false, hovering: false))
        XCTAssertFalse(PutAwayDim.on(grouped: true, asleep: true, live: true, hovering: false))
    }
}
