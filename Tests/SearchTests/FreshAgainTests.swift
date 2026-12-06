import AppKit
import XCTest
@testable import Search

/// With Start with a fresh window, the window brought back after
/// the last one was closed is fresh, as a launch leaves it: pins and named
/// tabs stay, the others go, a New Tab is in front (#1060).
@MainActor
final class FreshAgainTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testLooseTabsGoPinsAndNamedStay() {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.tabs[0].restore(url: URL(string: "https://loose.example/")!, title: "Loose")
        browser.newTab()
        browser.active?.restore(url: URL(string: "https://named.example/")!, title: "Named")
        browser.active?.name = "Mine"
        browser.newTab()
        browser.active?.restore(url: URL(string: "https://pinned.example/")!, title: "Pinned")
        browser.active?.pin = "P"
        browser.newTab()
        browser.active?.restore(url: URL(string: "https://front.example/")!, title: "Front")

        browser.startFreshAgain()

        let addresses = Set(browser.tabs.compactMap { $0.address?.host })
        XCTAssertEqual(addresses, ["named.example", "pinned.example"])
        XCTAssertEqual(browser.active?.isBlank, true, "a New Tab in front")
        XCTAssertEqual(browser.tabs.filter(\.isBlank).count, 1)
    }

    /// The Dock icon, ⌘N and a link all bring the kept window back through
    /// Browsers.show: fresh there, not only after quitting.
    func testTheShutWindowComesBackFresh() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        let was = browser.prefs.startsFresh
        browser.prefs.startsFresh = true
        defer {
            browser.prefs.startsFresh = was
            browser.closeAll()
        }
        browser.tabs[0].restore(url: URL(string: "https://loose.example/")!, title: "Loose")
        browser.shut = true

        Browsers.show(browser)

        XCTAssertFalse(browser.shut)
        XCTAssertEqual(browser.tabs.compactMap { $0.address?.host }, [])
        XCTAssertEqual(browser.active?.isBlank, true)
    }

    /// Off, the window comes back as it was left.
    func testWithoutItTheShutWindowKeepsItsTabs() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        XCTAssertFalse(browser.prefs.startsFresh)
        browser.tabs[0].restore(url: URL(string: "https://loose.example/")!, title: "Loose")
        browser.shut = true

        Browsers.show(browser)

        XCTAssertEqual(browser.tabs.compactMap { $0.address?.host }, ["loose.example"])
    }
}
