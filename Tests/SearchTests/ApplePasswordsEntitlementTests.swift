import AppKit
import XCTest
@testable import Search

/// Apple's helper runs for no browser without the entitlement
/// com.apple.developer.web-browser.public-key-credential. A copy of Lun
/// built without it (#130) offers none of Apple Passwords under a box:
/// no row to connect, no "Use your Apple passwords?", and no list that
/// would hold only one of them. The switch's own value is left as it was.
@MainActor
final class ApplePasswordsEntitlementTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var suite = ""
    private var store: UserDefaults!

    override func setUp() {
        _ = NSApplication.shared
        suite = "lun-apple-entitlement-store-\(getpid())"
        store = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        store.removePersistentDomain(forName: suite)
        ApplePasswordsOffer.benchAsks = false
        ApplePasswordsOffer.benchHelper = nil
    }

    private let spot = CGRect(x: 40, y: 120, width: 280, height: 30)

    /// A window on a sign-in page, its helper a stand-in that only counts
    /// its starts.
    private func browser(entitled: Bool, on: Bool) throws -> (Browser, Tab, StandInLink) {
        let browser = Browser(record: WindowRecord())
        browser.applePasswordsOffer = ApplePasswordsOffer(store: store)
        let link = StandInLink()
        browser.applePasswords = ApplePasswords(makeLink: { link }, entitled: entitled)
        browser.prefs.applePasswords = on
        browser.newTab()
        let tab = try XCTUnwrap(browser.tabs.last)
        tab.restore(url: try XCTUnwrap(URL(string: "https://entitlement.example.test/signup")), title: "Sign up")
        browser.activeID = tab.id
        return (browser, tab, link)
    }

    func testWithoutTheEntitlementNoRowToConnectAndNoListForIt() throws {
        let (browser, tab, link) = try browser(entitled: false, on: true)
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        tab.onField?(tab, spot, true, false, true, false, nil)
        XCTAssertNil(browser.suggesting, "nothing kept for the site, and nothing to connect: no list")
        XCTAssertTrue(browser.prefs.applePasswords, "the switch stays as it was set")
        XCTAssertEqual(link.starts, 0)
    }

    func testWithTheEntitlementTheRowToConnectIsThere() throws {
        let (browser, tab, link) = try browser(entitled: true, on: true)
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        tab.onField?(tab, spot, true, false, true, false, nil)
        XCTAssertEqual(browser.suggesting?.appleConnect, true)
        XCTAssertEqual(browser.suggesting?.choices, [.connect])
        XCTAssertEqual(link.starts, 0, "the helper isn't run until the row is clicked")
    }

    func testWithoutTheEntitlementACodeBoxOffersNothing() throws {
        let (browser, tab, _) = try browser(entitled: false, on: true)
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        tab.onField?(tab, spot, false, false, true, true, nil)
        XCTAssertNil(browser.suggesting)
    }

    func testWithTheEntitlementACodeBoxOffersToConnect() throws {
        let (browser, tab, _) = try browser(entitled: true, on: true)
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        tab.onField?(tab, spot, false, false, true, true, nil)
        XCTAssertEqual(browser.suggesting?.appleConnect, true)
    }

    /// Off, on a Mac with the helper, offered as to a person: the quiet row
    /// only in a copy that could pair.
    func testUseYourApplePasswordsIsOfferedOnlyWithTheEntitlement() throws {
        ApplePasswordsOffer.benchAsks = true
        ApplePasswordsOffer.benchHelper = true

        let (without, tab, _) = try browser(entitled: false, on: false)
        defer { without.closeAll() }
        tab.onField?(tab, spot, true, false, true, false, nil)
        XCTAssertNil(without.suggesting)
        XCTAssertEqual(without.applePasswordsOffer.offered, [], "not counted as offered: a copy that can pair may still ask")

        let (with, other, _) = try browser(entitled: true, on: false)
        defer { with.closeAll() }
        other.onField?(other, spot, true, false, true, false, nil)
        XCTAssertEqual(with.suggesting?.appleOffer, "example.test")
        XCTAssertEqual(with.suggesting?.choices, [.offer])
    }
}
