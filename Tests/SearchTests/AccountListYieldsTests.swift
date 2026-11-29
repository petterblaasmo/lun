import AppKit
import XCTest
@testable import Search

/// A password manager extension hangs its own menu from a sign-in box, drawn
/// in the page; Lun's list is drawn over the page and covers it. A list that
/// would hold nothing of the person's own, only a row that asks (Connect
/// Apple Passwords…, Use your Apple passwords?), stays down while such an
/// extension runs on the page. One with the person's own rows comes up as
/// ever.
@MainActor
final class AccountListYieldsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var suite = ""
    private var store: UserDefaults!

    override func setUp() {
        _ = NSApplication.shared
        suite = "lun-account-yields-store-\(getpid())"
        store = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        store.removePersistentDomain(forName: suite)
        ApplePasswordsOffer.benchAsks = false
        ApplePasswordsOffer.benchHelper = nil
    }

    // MARK: - the rule

    /// `invites` is false wherever Apple Passwords has nothing to ask: off
    /// and already offered, paired, a private tab, plain http, or a copy of
    /// Lun that Apple's helper doesn't run for.
    func testWhatComesUp() {
        typealias List = Browser.Suggesting
        // No password manager extension on the page: as ever.
        XCTAssertTrue(List.raised(own: true, invites: true, manager: false))
        XCTAssertTrue(List.raised(own: true, invites: false, manager: false))
        XCTAssertTrue(List.raised(own: false, invites: true, manager: false))
        XCTAssertFalse(List.raised(own: false, invites: false, manager: false))
        // One on the page: the person's own rows still come, an invitation alone doesn't.
        XCTAssertTrue(List.raised(own: true, invites: true, manager: true))
        XCTAssertTrue(List.raised(own: true, invites: false, manager: true))
        XCTAssertFalse(List.raised(own: false, invites: true, manager: true))
        XCTAssertFalse(List.raised(own: false, invites: false, manager: true))
    }

    // MARK: - under a box

    private let spot = CGRect(x: 40, y: 120, width: 280, height: 30)
    private let host = "yields.example.test"

    /// A window on a sign-in page, in a copy of Lun Apple's helper would run
    /// for, its helper a stand-in.
    private func browser(manager: Bool, appleOn: Bool) throws -> (Browser, Tab) {
        let browser = Browser(record: WindowRecord())
        browser.applePasswordsOffer = ApplePasswordsOffer(store: store)
        let link = StandInLink()
        browser.applePasswords = ApplePasswords(makeLink: { link }, entitled: true)
        browser.passwordManagerOn = { _ in manager }
        browser.prefs.applePasswords = appleOn
        browser.newTab()
        let tab = try XCTUnwrap(browser.tabs.last)
        tab.restore(url: try XCTUnwrap(URL(string: "https://\(host)/signup")), title: "Sign up")
        browser.activeID = tab.id
        return (browser, tab)
    }

    func testTheRowToConnectAloneStaysDownUnderAPasswordManager() throws {
        let (with, tab) = try browser(manager: true, appleOn: true)
        defer { with.closeAll(); with.prefs.applePasswords = false }
        tab.onField?(tab, spot, true, false, true, false, nil)
        XCTAssertNil(with.suggesting)

        let (without, other) = try browser(manager: false, appleOn: true)
        defer { without.closeAll() }
        other.onField?(other, spot, true, false, true, false, nil)
        XCTAssertEqual(without.suggesting?.choices, [.connect])
    }

    func testUnderABoxForACodeToo() throws {
        let (with, tab) = try browser(manager: true, appleOn: true)
        defer { with.closeAll(); with.prefs.applePasswords = false }
        tab.onField?(tab, spot, false, false, true, true, nil)
        XCTAssertNil(with.suggesting)

        let (without, other) = try browser(manager: false, appleOn: true)
        defer { without.closeAll() }
        other.onField?(other, spot, false, false, true, true, nil)
        XCTAssertEqual(without.suggesting?.choices, [.connect])
    }

    /// Not raised, so not counted as offered either: it may still be made
    /// on that site once the extension is off there.
    func testUseYourApplePasswordsAloneStaysDownAndIsNotCounted() throws {
        ApplePasswordsOffer.benchAsks = true
        ApplePasswordsOffer.benchHelper = true
        let (with, tab) = try browser(manager: true, appleOn: false)
        defer { with.closeAll() }
        tab.onField?(tab, spot, true, false, true, false, nil)
        XCTAssertNil(with.suggesting)
        XCTAssertEqual(with.applePasswordsOffer.offered, [])

        let (without, other) = try browser(manager: false, appleOn: false)
        defer { without.closeAll() }
        other.onField?(other, spot, true, false, true, false, nil)
        XCTAssertEqual(without.suggesting?.choices, [.offer])
    }

    func testAnAccountOfYourOwnStillComesUpUnderAPasswordManager() throws {
        guard Vault.save(host: host, user: "ada", password: "x") else {
            throw XCTSkip("the test keychain isn't there to keep an account in")
        }
        defer { _ = Vault.forget(host: host, user: "ada") }
        let (browser, tab) = try browser(manager: true, appleOn: true)
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        tab.onField?(tab, spot, true, false, true, false, nil)
        XCTAssertEqual(browser.suggesting?.logins.map(\.user), ["ada"])
        XCTAssertEqual(browser.suggesting?.appleConnect, true, "its rows as they were")
    }
}
