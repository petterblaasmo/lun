import AppKit
import XCTest
@testable import Search

/// Close Tab on a pin only puts it down, so on one already asleep at its
/// resting address it did nothing and seemed broken: greyed out there (#716).
@MainActor
final class PinCloseTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func browser() -> Browser {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        let goHome = browser.prefs.pinsGoHome, peek = browser.prefs.pinsPeek, split = browser.prefs.splitView
        browser.prefs.pinsGoHome = false
        browser.prefs.pinsPeek = false
        addTeardownBlock { @MainActor in
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.prefs.pinsGoHome = goHome
            browser.prefs.pinsPeek = peek
            browser.prefs.splitView = split
            browser.closeAll()
            Session.write(now: true, space: browser.spaceID, Session.Shape(tabs: [], active: -1))
        }
        return browser
    }

    func testCloseTabIsGreyedOnAPinAlreadyAsleep() {
        let browser = browser()
        browser.tabs.last?.restore(url: URL(string: "https://one.example/")!, title: "One")
        browser.newTab()
        browser.tabs.last?.restore(url: URL(string: "https://two.example/")!, title: "Two")
        let loose = browser.tabs[0], pin = browser.tabs[1]
        _ = loose.wake()
        _ = pin.wake()
        browser.pin(pin, listed: true)

        XCTAssertTrue(browser.canClose(loose))
        XCTAssertTrue(browser.canClose(pin), "an awake pin is put down")
        loose.rest()
        XCTAssertTrue(loose.asleep)
        XCTAssertTrue(browser.canClose(loose), "an asleep loose tab still closes")

        browser.close(pin)
        XCTAssertTrue(pin.asleep)
        XCTAssertNotEqual(browser.activeID, pin.id)
        XCTAssertFalse(browser.canClose(pin), "nothing left to put down")

        // With pins going back to their site, one that wandered off still
        // has somewhere to go, until it is back.
        browser.prefs.pinsGoHome = true
        pin.setAddressOptimistically(URL(string: "https://two.example/article")!)
        XCTAssertTrue(pin.asleep)
        XCTAssertTrue(browser.canClose(pin))
        browser.close(pin)
        XCTAssertFalse(browser.canClose(pin), "home again: greyed again")
    }

    func testAPinnedPairClosesWhileEitherSideIsAwake() {
        let browser = browser()
        browser.prefs.splitView = true
        browser.tabs.last?.restore(url: URL(string: "https://left.example/")!, title: "Left")
        browser.newTab()
        browser.tabs.last?.restore(url: URL(string: "https://right.example/")!, title: "Right")
        browser.newTab()
        browser.tabs.last?.restore(url: URL(string: "https://other.example/")!, title: "Other")
        let left = browser.tabs[0], right = browser.tabs[1], other = browser.tabs[2]
        _ = left.web
        _ = right.web
        browser.pair(left, with: right, onLeft: false)
        browser.pin(left)
        XCTAssertNotNil(browser.pinnedPair(of: left))
        browser.select(other)

        left.rest()
        XCTAssertTrue(left.asleep)
        XCTAssertFalse(right.asleep)
        XCTAssertTrue(browser.canClose(left), "its partner is still awake")
        XCTAssertTrue(browser.canClose(right))

        browser.close(left)
        XCTAssertTrue(left.asleep)
        XCTAssertTrue(right.asleep)
        XCTAssertFalse(browser.canClose(left))
        XCTAssertFalse(browser.canClose(right))
    }
}
