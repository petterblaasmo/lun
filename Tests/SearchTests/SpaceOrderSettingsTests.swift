import AppKit
import XCTest
@testable import Search

/// Settings › Spaces and profiles › Spaces: the arrows beside each space
/// move it one place, through the same move the column's drag makes, so the
/// order is the one kept on disk (and synced) and every window follows.
@MainActor
final class SpaceOrderSettingsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testTheArrowsMoveASpaceOnePlace() {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.prefs.usesSpaces = true
        while browser.spaces.count < 3 { browser.addSpace(named: "Space \(browser.spaces.count)") }
        let start = browser.spaces.map(\.id)
        let (a, b, c) = (start[0], start[1], start[2])

        browser.moveSpace(a, by: 1)
        XCTAssertEqual(Array(browser.spaces.map(\.id).prefix(3)), [b, a, c], "down one place")
        browser.moveSpace(c, by: -1)
        XCTAssertEqual(Array(browser.spaces.map(\.id).prefix(3)), [b, c, a], "up one place")

        // Nowhere to go at either end: nothing moves.
        let ends = browser.spaces.map(\.id)
        browser.moveSpace(ends[0], by: -1)
        browser.moveSpace(ends[ends.count - 1], by: 1)
        XCTAssertEqual(browser.spaces.map(\.id), ends, "the ends stay put")

        // Kept: what the next window, ⌃1–⌃9 and sync read.
        XCTAssertEqual(Spaces.read(profile: browser.profileID).map(\.id), browser.spaces.map(\.id))
        XCTAssertTrue(Store.settings.bool(forKey: "spaces.orderKept"))
    }

    func testTheSpacesRowIsFoundByReorderOrArrange() {
        for words in ["reorder", "order", "arrange"] {
            XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == "spaces" }, words)
        }
    }
}
