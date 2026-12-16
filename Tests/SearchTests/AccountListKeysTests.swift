import AppKit
import XCTest
@testable import Search

/// The accounts under a sign-in box from the keyboard: ↓ and ↑ light a row,
/// Return takes it as a click would. Until a row is lit, Return and ↑ stay the
/// page's.
@MainActor
final class AccountListKeysTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var suite = ""
    private var store: UserDefaults!

    override func setUp() {
        _ = NSApplication.shared
        suite = "bld-account-keys-store-\(getpid())"
        store = UserDefaults(suiteName: suite)
    }

    override func tearDown() { store.removePersistentDomain(forName: suite) }

    private func browser() -> Browser {
        let browser = Browser(record: WindowRecord())
        browser.applePasswordsOffer = ApplePasswordsOffer(store: store)
        let link = StandInLink()
        browser.applePasswords = ApplePasswords(makeLink: { link })
        browser.applePasswords.standIn = link
        return browser
    }

    private func list(on tab: UUID, offer: Bool = false) -> Browser.Suggesting {
        var list = Browser.Suggesting(
            tab: tab, spot: CGRect(x: 40, y: 120, width: 280, height: 30),
            logins: [Kept(host: "mail.example.com", user: "ann"), Kept(host: "example.com", user: "bob")],
            host: "mail.example.com", clear: false, appleOffer: offer ? "example.com" : nil)
        list.shown = Date().addingTimeInterval(-1)
        return list
    }

    func testTheRowsInTheOrderTheyAreDrawn() {
        var list = list(on: UUID(), offer: true)
        list.apple = [AppleLogin(user: "cat", sites: ["mail.example.com"]), AppleLogin(user: "dan", sites: ["example.com"])]
        list.appleHost = "mail.example.com"
        XCTAssertEqual(list.choices, [
            .login(Kept(host: "mail.example.com", user: "ann")),
            .apple(AppleLogin(user: "cat", sites: ["mail.example.com"])),
            .login(Kept(host: "example.com", user: "bob")),
            .apple(AppleLogin(user: "dan", sites: ["example.com"])),
            .offer,
        ])
        XCTAssertEqual(list.othersFrom, 2, "the rest of the site's under a line")
    }

    func testArrowsMoveTheLight() {
        let browser = browser()
        defer { browser.closeAll() }
        let tab = UUID()
        browser.activeID = tab
        browser.testSuggest(list(on: tab, offer: true))
        XCTAssertFalse(browser.moveChoice(by: -1), "↑ with nothing lit is the page's")
        XCTAssertFalse(browser.takeLitChoice(), "Return with nothing lit is the page's")
        XCTAssertTrue(browser.moveChoice(by: 1))
        XCTAssertEqual(browser.suggesting?.lit, 0)
        XCTAssertTrue(browser.moveChoice(by: 1))
        XCTAssertTrue(browser.moveChoice(by: 1))
        XCTAssertTrue(browser.moveChoice(by: 1))
        XCTAssertEqual(browser.suggesting?.lit, 2, "↓ on the last stays there")
        XCTAssertTrue(browser.moveChoice(by: -1))
        XCTAssertTrue(browser.moveChoice(by: -1))
        XCTAssertEqual(browser.suggesting?.lit, 0)
        XCTAssertTrue(browser.moveChoice(by: -1), "↑ from the first is the list's: back to the box")
        XCTAssertNil(browser.suggesting?.lit)
    }

    func testOnlyTheTabInFront() {
        let browser = browser()
        defer { browser.closeAll() }
        browser.activeID = UUID()
        browser.testSuggest(list(on: UUID()))
        XCTAssertFalse(browser.moveChoice(by: 1))
        XCTAssertNil(browser.suggesting?.lit)
    }

    func testReturnTakesTheRowLit() async throws {
        let browser = browser()
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        browser.prefs.applePasswords = false
        let tab = UUID()
        browser.activeID = tab
        var up = list(on: tab, offer: true)
        // Just up: a click would be refused, a row come to with the arrows isn't.
        up.shown = Date()
        browser.testSuggest(up)
        for _ in 0..<3 { _ = browser.moveChoice(by: 1) }
        XCTAssertEqual(browser.suggesting?.choices[browser.suggesting?.lit ?? 0], .offer)
        XCTAssertTrue(browser.takeLitChoice())
        XCTAssertNil(browser.suggesting)
        XCTAssertTrue(browser.prefs.applePasswords, "as a click on the offer")
        XCTAssertEqual(browser.applePairing?.tab, tab)
        browser.endApplePairing(paired: false)
    }

    func testTheLightStaysOnItsRowAsRowsJoin() {
        let browser = browser()
        defer { browser.closeAll() }
        let tab = UUID()
        browser.activeID = tab
        browser.testSuggest(list(on: tab))
        _ = browser.moveChoice(by: 1)
        _ = browser.moveChoice(by: 1)
        XCTAssertEqual(browser.suggesting?.lit, 1)
        // Apple Passwords answers: one of this host's own, above bob's.
        var joined = try! XCTUnwrap(browser.suggesting)
        joined.apple = [AppleLogin(user: "cat", sites: ["mail.example.com"])]
        joined.appleHost = "mail.example.com"
        browser.testSuggest(joined)
        XCTAssertEqual(browser.suggesting?.lit, 2)
        XCTAssertEqual(browser.suggesting?.choices[2], .login(Kept(host: "example.com", user: "bob")))
    }

    // MARK: - narrowed by what is typed in the name box

    func testTypingLeavesTheAccountsWhoseNameStartsWithIt() {
        var list = list(on: UUID())
        list.apple = [AppleLogin(user: "Cat@example.com", sites: ["mail.example.com"]), AppleLogin(user: "élodie", sites: ["example.com"])]
        list.appleHost = "mail.example.com"
        list.passkeys = [Passkeys.Offered(id: Data([1]), name: "Bo", provider: nil)]
        XCTAssertEqual(list.choices.count, 5, "nothing typed: every account")
        list.typed = "b"
        XCTAssertEqual(list.choices, [.passkey(list.passkeys[0]), .login(Kept(host: "example.com", user: "bob"))])
        XCTAssertNil(list.othersFrom, "no account of this host's own left over the line")
        list.typed = "cat@"
        XCTAssertEqual(list.choices, [.apple(list.apple[0])], "whatever the case")
        list.typed = "ELO"
        XCTAssertEqual(list.choices, [.apple(list.apple[1])], "or the accents")
        list.typed = "at"
        XCTAssertEqual(list.choices, [], "the start of the name, not anywhere in it")
        list.typed = "  "
        XCTAssertEqual(list.choices.count, 5, "spaces alone narrow nothing")
    }

    func testTheRowsThatOnlyAskGoWithTheLastAccount() {
        var list = list(on: UUID(), offer: true)
        list.typed = "b"
        XCTAssertEqual(list.choices, [.login(Kept(host: "example.com", user: "bob")), .offer])
        list.typed = "zed"
        XCTAssertEqual(list.choices, [], "none left: the list goes")
        // Nothing but the row to connect: there was no account to narrow.
        var asks = Browser.Suggesting(tab: UUID(), spot: .zero, logins: [], host: "example.com", clear: false, appleConnect: true)
        asks.typed = "zed"
        XCTAssertEqual(asks.choices, [.connect])
    }

    func testNoAccountLeftHidesTheListUntilALetterGoes() {
        let browser = browser()
        defer { browser.closeAll() }
        let tab = UUID()
        browser.activeID = tab
        var up = list(on: tab)
        up.typed = "zed"
        browser.testSuggest(up)
        XCTAssertNotNil(browser.suggesting, "kept, for a letter taken away to bring back")
        XCTAssertNil(browser.suggestionShown, "but not drawn")
        XCTAssertFalse(browser.moveChoice(by: 1), "↓ is the page's with nothing drawn")
        XCTAssertFalse(browser.takeLitChoice(), "and so is Return")
        up.typed = ""
        browser.testSuggest(up)
        XCTAssertNotNil(browser.suggestionShown)
    }

    func testTheLightStaysOnItsRowAsTheListNarrows() throws {
        let browser = browser()
        defer { browser.closeAll() }
        let tab = UUID()
        browser.activeID = tab
        browser.testSuggest(list(on: tab))
        _ = browser.moveChoice(by: 1)
        _ = browser.moveChoice(by: 1)
        XCTAssertEqual(browser.suggesting?.lit, 1, "bob")
        var narrowed = try XCTUnwrap(browser.suggesting)
        narrowed.narrow(to: "bo")
        browser.testSuggest(narrowed)
        XCTAssertEqual(browser.suggesting?.lit, 0, "still bob, now the first row")
        narrowed = try XCTUnwrap(browser.suggesting)
        narrowed.narrow(to: "a")
        browser.testSuggest(narrowed)
        XCTAssertNil(browser.suggesting?.lit, "the lit row went: Return is the page's")
    }

    /// Another account under the pointer than a moment ago: a click already
    /// on its way isn't a choice.
    func testOtherRowsStartTheHalfSecondAgain() {
        var list = list(on: UUID())
        let up = list.shown
        list.narrow(to: " ")
        XCTAssertEqual(list.shown, up, "the same rows")
        list.narrow(to: "b")
        XCTAssertGreaterThan(list.shown, up)
    }
}
