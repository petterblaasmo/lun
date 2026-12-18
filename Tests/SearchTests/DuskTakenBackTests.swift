import XCTest
@testable import Search

/// #1652: ⇧⌘D on a site dark by itself darkened it, and ⇧⌘D again did
/// nothing, nor did the Boost's Dark taken off. Taken back, the choice is
/// forgotten and the site is to be looked at again; a page darkened there
/// is let go rather than passed by.
final class DuskTakenBackTests: XCTestCase {
    func testTakenBackOnADarkSiteLetsGo() {
        XCTAssertTrue(Dusk.letsGoUnsure(dusked: true, shy: false, native: true))
        XCTAssertFalse(Dusk.letsGoUnsure(dusked: false, shy: false, native: true), "not darkened: looked at as before")
        XCTAssertFalse(Dusk.letsGoUnsure(dusked: true, shy: false, native: false), "measured light: stays darkened")
        XCTAssertFalse(Dusk.letsGoUnsure(dusked: true, shy: false, native: nil), "not measured yet: looked at")
        XCTAssertFalse(Dusk.letsGoUnsure(dusked: true, shy: true, native: true), "a private tab's ⇧⌘D is its own")
    }
}
