import AppKit
import CryptoKit
import WebKit
import XCTest
@testable import Search

/// A strong password made up for a new-password box and kept in Apple
/// Passwords once the page has taken it (#1661). Against a stand-in for
/// Apple's helper: no real account, pairing or password.
@MainActor
final class StrongPasswordTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func made(_ rules: String? = nil, min: Int? = nil, max: Int? = nil) -> [String] {
        StrongPassword.candidates(for: NewPasswordBox(id: "b", rules: rules, minLength: min, maxLength: max))
    }

    // MARK: - making one

    func testWithoutRulesItIsTwentyWithEveryKind() throws {
        var seen = Set<String>()
        for _ in 0..<200 {
            let all = made()
            XCTAssertEqual(all.count, 3)
            XCTAssertNotNil(all[0].wholeMatch(of: #/[A-Za-z2-9]{6}-[A-Za-z2-9]{6}-[A-Za-z2-9]{6}/#), all[0])
            XCTAssertNotNil(all[1].wholeMatch(of: #/[A-Za-z2-9]{20}/#), all[1])
            for one in all {
                XCTAssertEqual(one.count, 20)
                XCTAssertFalse(StrongPassword.upper.isDisjoint(with: one))
                XCTAssertFalse(StrongPassword.lower.isDisjoint(with: one))
                XCTAssertFalse(StrongPassword.digit.isDisjoint(with: one))
                XCTAssertTrue(Set("lIO01").isDisjoint(with: one), "none that reads as another")
                XCTAssertTrue(seen.insert(one).inserted, "never the same twice")
            }
            XCTAssertFalse(Set("!@#$%*").isDisjoint(with: all[2]))
        }
    }

    func testLengthsAreKept() {
        XCTAssertTrue(made(max: 12).allSatisfy { $0.count == 12 })
        XCTAssertEqual(made(max: 12).count, 2, "no room for the hyphens' shape")
        XCTAssertTrue(made(min: 32).allSatisfy { $0.count == 32 })
        XCTAssertTrue(made("minlength: 10; maxlength: 16", min: 12, max: 14).allSatisfy { $0.count == 14 })
        XCTAssertTrue(made(max: 0).allSatisfy { $0.count == 20 }, "0 says nothing")
    }

    func testNoneWhereNothingStrongFits() {
        XCTAssertEqual(made(max: 6), [])
        XCTAssertEqual(made(min: 20, max: 12), [])
        XCTAssertEqual(made(min: 500), [])
        XCTAssertEqual(made("required: digit; maxlength: 8"), [], "eight digits are no strong password")
        XCTAssertEqual(made("required: [a]; max-consecutive: 1"), [])
    }

    func testThePagesRules() {
        for _ in 0..<200 {
            let one = made("minlength: 16; maxlength: 18; required: lower; required: upper, digit; allowed: [-_;]; max-consecutive: 1")
            XCTAssertEqual(one.count, 1)
            XCTAssertEqual(one[0].count, 18)
            XCTAssertFalse(StrongPassword.lower.isDisjoint(with: one[0]))
            XCTAssertFalse(StrongPassword.upper.union(StrongPassword.digit).isDisjoint(with: one[0]))
            XCTAssertTrue(Set(one[0]).isSubset(of: StrongPassword.lower.union(StrongPassword.upper).union(StrongPassword.digit).union("-_;")))
            XCTAssertEqual(StrongPassword.longestRun(Array(one[0])), 1)
        }
    }

    func testRulesAsWritten() {
        let rules = StrongPassword.Rules("Required: UPPER; required: [-;]]; allowed: ascii-printable; nonsense; minlength: x; max-consecutive: 2; other: 3")
        XCTAssertEqual(rules.required, [StrongPassword.upper, Set("-;]")])
        XCTAssertEqual(rules.allowed, StrongPassword.printable)
        XCTAssertEqual(rules.minLength, 0)
        XCTAssertEqual(rules.maxConsecutive, 2)
        XCTAssertEqual(StrongPassword.Rules(""), StrongPassword.Rules())
    }

    func testTheMarkKnowsItsPasswordOnItsOwnOriginOnly() {
        let mark = MadePassword(origin: "https://example.com", password: "one")
        XCTAssertTrue(mark.matches(origin: "https://example.com", password: "one"))
        XCTAssertFalse(mark.matches(origin: "https://example.com", password: "two"))
        XCTAssertFalse(mark.matches(origin: "https://example.com:8443", password: "one"))
        XCTAssertFalse(mark.matches(origin: nil, password: "one"))
    }

    // MARK: - the helper

    private func paired(users: [String] = []) -> (ApplePasswords, StandInLink) {
        let link = StandInLink(), key = SymmetricKey(size: .bits128)
        link.key = key
        link.users = users
        let apple = ApplePasswords(makeLink: { link }, entitled: true)
        apple.testPair(with: link, key: key)
        return (apple, link)
    }

    func testANewAccountAsApplesExtensionSendsIt() async throws {
        let (apple, link) = paired()
        let place = await apple.place(for: "ada", origin: "https://example.com:8443", tab: UUID())
        XCTAssertEqual(place, .new)
        XCTAssertTrue(link.saves.isEmpty, "asking where it goes saves nothing")
        let result = try await apple.saveLogin(user: "ada", password: "pw", origin: "https://example.com:8443", tab: UUID())
        XCTAssertEqual(result, .saved)
        XCTAssertEqual(link.saves.map(\.query), ["CmdNewAccount4URL"])
        let body = try XCTUnwrap(link.saves.first?.body)
        XCTAssertEqual(body["ACT"] as? Int, 4)
        XCTAssertEqual(body["NURL"] as? String, "example.com:8443")
        XCTAssertEqual(body["NUSR"] as? String, "ada")
        XCTAssertEqual(body["NPWD"] as? String, "pw")
        for empty in ["URL", "USR", "PWD"] { XCTAssertEqual(body[empty] as? String, "") }
    }

    func testAChangeOnlyForTheAccountItHasOnThatSite() async throws {
        let (apple, link) = paired(users: ["ada"])
        let same = await apple.place(for: "ada", origin: "https://example.com", tab: UUID())
        XCTAssertEqual(same, .update)
        let result = try await apple.saveLogin(user: "ada", password: "pw", origin: "https://example.com", tab: UUID(), updating: true)
        XCTAssertEqual(result, .saved)
        XCTAssertEqual(link.saves.map(\.query), ["CmdChangePasswordForLoginName_URL"])
        // Not one for another site of theirs, and never over it unasked.
        let elsewhere = await apple.place(for: "ada", origin: "https://login.example.com", tab: UUID())
        XCTAssertNil(elsewhere)
        let over = try await apple.saveLogin(user: "ada", password: "pw", origin: "https://example.com", tab: UUID())
        XCTAssertEqual(over, .alreadyExists)
        XCTAssertEqual(link.saves.count, 1)
    }

    /// Passwords keeps some with no name. One in the list stopped every save
    /// for its site (#1945); one that can't be read still does.
    func testAnEntryWithNoNameStopsNoSave() async throws {
        for nameless in [["sites": ["example.com"]], ["USR": NSNull(), "sites": ["example.com"]], ["USR": "", "sites": ["example.com"]]] as [[String: Any]] {
            let (apple, link) = paired(users: ["ada"])
            link.others = [nameless]
            let new = await apple.place(for: "eve", origin: "https://example.com", tab: UUID())
            XCTAssertEqual(new, .new)
            let kept = try await apple.saveLogin(user: "eve", password: "pw", origin: "https://example.com", tab: UUID())
            XCTAssertEqual(kept, .saved)
            let changed = try await apple.saveLogin(user: "ada", password: "pw", origin: "https://example.com", tab: UUID(), updating: true)
            XCTAssertEqual(changed, .saved)
            XCTAssertEqual(link.saves.map(\.query), ["CmdNewAccount4URL", "CmdChangePasswordForLoginName_URL"])
        }
        let (apple, link) = paired()
        link.others = [["USR": 7, "sites": ["example.com"]]]
        let unread = await apple.place(for: "eve", origin: "https://example.com", tab: UUID())
        XCTAssertNil(unread)
        do {
            _ = try await apple.saveLogin(user: "eve", password: "pw", origin: "https://example.com", tab: UUID())
            XCTFail("a list it can't read says nothing of who is in it")
        } catch {}
        XCTAssertTrue(link.saves.isEmpty)
    }

    func testNothingGoesOutOverPlainHTTPOrWithoutAName() async {
        let (apple, link) = paired()
        for (user, origin) in [("ada", "http://example.com"), ("", "https://example.com")] {
            do {
                _ = try await apple.saveLogin(user: user, password: "pw", origin: origin, tab: UUID())
                XCTFail("refused")
            } catch {}
        }
        XCTAssertTrue(link.saves.isEmpty)
    }

    // MARK: - the window

    private let spot = CGRect(x: 40, y: 120, width: 280, height: 30)
    private let site = "https://example.com"
    private let store = Remembered()

    private final class Remembered: MadePasswordStore {
        var all: [HeldPassword.Kept] = []
        func load() -> [HeldPassword.Kept] { all }
        func save(_ all: [HeldPassword.Kept]) { self.all = all }
    }

    private func browser(entitled: Bool = true, on: Bool = true, pair: Bool = true, users: [String] = [],
                         waits: TimeInterval = 45) throws -> (Browser, Tab, StandInLink) {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord()), link = StandInLink(), key = SymmetricKey(size: .bits128)
        link.key = key
        link.users = users
        browser.applePasswords = ApplePasswords(makeLink: { link }, entitled: entitled)
        browser.prefs.applePasswords = on
        browser.passwordManagerOn = { _ in false }
        browser.madePasswords = MadePasswords(store: store, waits: waits, anyWindow: { [weak browser] in browser })
        if pair { browser.applePasswords.testPair(with: link, key: key) }
        browser.newTab()
        let tab = try XCTUnwrap(browser.tabs.last)
        tab.restore(url: try XCTUnwrap(URL(string: site + "/signup")), title: "Sign up")
        browser.activeID = tab.id
        return (browser, tab, link)
    }

    private func hang(_ tab: Tab, _ box: NewPasswordBox = NewPasswordBox(id: "g1")) {
        tab.onField?(tab, spot, false, false, false, false, .generate(box))
    }

    private func settle(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(done(), what)
    }

    func testTheRowIsOfferedWhenPaired() throws {
        let (browser, tab, link) = try browser()
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        hang(tab)
        XCTAssertEqual(browser.suggesting?.choices, [.generate])
        XCTAssertTrue(link.saves.isEmpty)
    }

    func testNoRowWithoutTheEntitlementThePairingTheSwitchOrRoom() throws {
        for (entitled, on, pair, box) in [(false, true, true, NewPasswordBox(id: "g1")), (true, false, true, NewPasswordBox(id: "g1")),
                                          (true, true, false, NewPasswordBox(id: "g1")), (true, true, true, NewPasswordBox(id: "g1", maxLength: 6))] {
            let (browser, tab, link) = try browser(entitled: entitled, on: on, pair: pair)
            hang(tab, box)
            XCTAssertNil(browser.suggesting)
            XCTAssertEqual(link.starts, 0)
            browser.closeAll()
            browser.prefs.applePasswords = false
        }
    }

    /// "Use Strong Password" picked, and `password` in the page's box.
    private func fill(_ browser: Browser, _ tab: Tab, _ password: String = "made", user: String = "") {
        tab.madePassword = MadePassword(origin: site, password: password)
        browser.madePasswords.hold(password, user: user, origin: site, host: "example.com", tab: tab, browser: browser,
                                   box: NewPasswordBox(id: "g1"))
        tab.madeFilled()
    }

    /// The page's sign-up sent and moved on from, as Tab.settleSignIn says it.
    private func taken(_ tab: Tab, user: String, password: String) {
        tab.sentOrigin = site
        tab.onCredentials?(tab, "example.com", user, password, false)
    }

    func testSavedOnlyOnceThePageTookItAndYouSaidSo() async throws {
        let (browser, tab, link) = try browser()
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        fill(browser, tab)
        tab.sentSignIn(user: "ada", password: "made")
        XCTAssertNotNil(browser.madePasswords.all.first?.sent)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(browser.offering, "sent, and not known to have been taken")
        taken(tab, user: "ada", password: "made")
        try await settle("asked about") { browser.offering != nil }
        XCTAssertEqual(browser.offering?.apple, Browser.AppleSave(origin: site, tab: tab.id))
        XCTAssertEqual(browser.offering?.changed, false)
        XCTAssertEqual(browser.offering?.unsure, false)
        XCTAssertTrue(link.saves.isEmpty, "not before you say so")
        XCTAssertEqual(store.all.map(\.password), ["made"], "kept for a crash until then")
        browser.keepOffer()
        try await settle("saved") { store.all.isEmpty }
        XCTAssertEqual(link.saves.first?.body["NPWD"] as? String, "made")
        XCTAssertNil(browser.offering)
        XCTAssertTrue(browser.madePasswords.all.isEmpty)
        // Signing in with it afterwards asks nothing more.
        taken(tab, user: "ada", password: "made")
        XCTAssertNil(browser.offering)
    }

    func testAChangeUpdatesTheAccountJustFilledIn() async throws {
        let (browser, tab, link) = try browser(users: ["ada"])
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        tab.appleFill = AppleFill(host: "example.com", user: "ada", password: "old")
        fill(browser, tab)
        taken(tab, user: "", password: "made")
        try await settle("asked about") { browser.offering != nil }
        XCTAssertEqual(browser.offering?.login.user, "ada")
        XCTAssertEqual(browser.offering?.changed, true)
        browser.keepOffer()
        try await settle("updated") { !link.saves.isEmpty }
        XCTAssertEqual(link.saves.map(\.query), ["CmdChangePasswordForLoginName_URL"])
    }

    func testRefusedByAppleItIsAskedAboutForLunsOwnKeychain() async throws {
        let (browser, tab, link) = try browser()
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        link.saveStatus = 5
        fill(browser, tab)
        taken(tab, user: "ada", password: "made")
        try await settle("asked about") { browser.offering != nil }
        browser.keepOffer()
        try await settle("asked again") { browser.offering != nil }
        XCTAssertNil(browser.offering?.apple)
        XCTAssertEqual(browser.offering?.login.password, "made")
        XCTAssertEqual(store.all.count, 1, "held until it is saved somewhere")
    }

    func testATypedPasswordOrOneWithoutANameStaysWithLun() async throws {
        let (browser, tab, link) = try browser()
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        fill(browser, tab)
        taken(tab, user: "ada", password: "typed")
        XCTAssertNotNil(browser.offering)
        XCTAssertNil(browser.offering?.made)
        taken(tab, user: "", password: "made")
        XCTAssertEqual(browser.offering?.login.password, "typed", "one question at a time")
        browser.dropOffer()
        try await settle("the made-up one's turn") { browser.offering?.login.password == "made" }
        XCTAssertNil(browser.offering?.apple)
        XCTAssertTrue(link.saves.isEmpty)
    }

    // MARK: - never lost

    /// A single-page form that keeps its box, or a site slower than a
    /// sign-in is waited for: nothing says it was taken.
    func testAFormThatKeepsItsBoxIsAskedAboutUnsure() async throws {
        let (browser, tab, link) = try browser(waits: 0.1)
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        fill(browser, tab)
        tab.sentSignIn(user: "ada", password: "made")
        try await settle("asked about") { browser.offering != nil }
        XCTAssertEqual(browser.offering?.unsure, true)
        XCTAssertEqual(browser.offering?.login.user, "ada")
        XCTAssertTrue(link.saves.isEmpty)
        // The slow answer comes after all: the question is sure of it.
        taken(tab, user: "ada", password: "made")
        try await settle("sure") { browser.offering?.unsure == false }
        browser.dropOffer()
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertNil(browser.offering, "answered once")
        XCTAssertTrue(store.all.isEmpty)
    }

    func testATabClosedRightAfterSending() async throws {
        let (browser, tab, link) = try browser()
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        browser.newTab()
        fill(browser, tab)
        tab.sentSignIn(user: "ada", password: "made")
        browser.close(tab)
        try await settle("asked about") { browser.offering != nil }
        XCTAssertEqual(browser.offering?.unsure, true)
        browser.keepOffer()
        try await settle("saved") { store.all.isEmpty }
        XCTAssertEqual(link.saves.first?.body["NPWD"] as? String, "made")
    }

    func testATabClosedWithoutAnySendSeen() async throws {
        let (browser, tab, _) = try browser()
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        browser.newTab()
        fill(browser, tab, user: "ada")
        browser.close(tab)
        try await settle("asked about") { browser.offering != nil }
        XCTAssertEqual(browser.offering?.unsure, true)
        XCTAssertEqual(browser.offering?.login.user, "ada")
    }

    func testARefusedTryAndAnotherWithTheSamePassword() async throws {
        let (browser, tab, _) = try browser(waits: 0.2)
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        fill(browser, tab)
        tab.sentSignIn(user: "ada", password: "made")
        try await settle("asked about") { browser.offering != nil }
        // The form is back: the same password is what goes in again.
        XCTAssertEqual(browser.madePasswords.again(for: NewPasswordBox(id: "g2"), in: tab, origin: site), "made")
        XCTAssertNil(browser.madePasswords.again(for: NewPasswordBox(id: "g2", maxLength: 12), in: tab, origin: site),
                     "not into a box with other rules")
        fill(browser, tab)
        tab.sentSignIn(user: "ada2", password: "made")
        XCTAssertNil(browser.offering, "the question about the first try comes down")
        taken(tab, user: "ada2", password: "made")
        try await settle("asked about") { browser.offering?.unsure == false }
        XCTAssertEqual(browser.offering?.login.user, "ada2")
        XCTAssertEqual(browser.madePasswords.all.count, 1)
    }

    func testARefusedOneGoesWhenAnotherIsTaken() async throws {
        let (browser, tab, _) = try browser()
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        fill(browser, tab, "first")
        tab.sentSignIn(user: "ada", password: "first")
        fill(browser, tab, "second")
        XCTAssertEqual(store.all.map(\.password), ["first", "second"], "either might be the one until then")
        taken(tab, user: "ada", password: "second")
        XCTAssertEqual(store.all.map(\.password), ["second"])
    }

    func testSaidNoToAndSentAgainItIsHeldAgain() async throws {
        let (browser, tab, _) = try browser(waits: 0.1)
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        fill(browser, tab)
        tab.sentSignIn(user: "ada", password: "made")
        try await settle("asked about") { browser.offering != nil }
        browser.dropOffer()
        XCTAssertTrue(store.all.isEmpty)
        tab.sentSignIn(user: "ada", password: "made")
        XCTAssertEqual(store.all.map(\.password), ["made"])
    }

    /// The name heard while Apple's helper is asked whose it is: the
    /// question comes all the same, with it.
    func testWhatIsLearntWhileAskingIsInTheQuestion() async throws {
        let (browser, tab, _) = try browser()
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        fill(browser, tab, user: "ada")
        browser.madePasswords.left(tab)
        browser.madePasswords.hold("made", user: "ada2", origin: site, host: "example.com", tab: tab, browser: browser, box: nil)
        try await settle("asked about") { browser.offering != nil }
        XCTAssertEqual(browser.offering?.login.user, "ada2")
    }

    func testAfterACrashItIsAskedAboutAtTheNextLaunch() async throws {
        let kept = HeldPassword.Kept(id: UUID(), origin: site, host: "example.com", user: "ada", password: "made", made: Date())
        let old = HeldPassword.Kept(id: UUID(), origin: site, host: "example.com", user: "eve", password: "older",
                                    made: Date().addingTimeInterval(-MadePasswords.keepsFor - 60))
        store.all = [old, kept]
        let (browser, _, link) = try browser()
        defer { browser.closeAll(); browser.prefs.applePasswords = false }
        browser.madePasswords.pickUp()
        try await settle("asked about") { browser.offering != nil }
        XCTAssertEqual(browser.offering?.login.password, "made")
        XCTAssertEqual(browser.offering?.unsure, true)
        XCTAssertEqual(store.all, [kept], "one past its days is gone")
        XCTAssertTrue(link.saves.isEmpty)
    }

    func testTheWaitingOnesStayOnThisMac() throws {
        let kept = HeldPassword.Kept(id: UUID(), origin: site, host: "example.com", user: "ada", password: "made", made: Date())
        let item = try XCTUnwrap(KeychainMadePasswords.item([kept], in: [:]))
        XCTAssertEqual(item[kSecAttrAccessible as String] as? String, kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        XCTAssertEqual(item[kSecAttrSynchronizable as String] as? Bool, false)
        XCTAssertEqual(KeychainMadePasswords().load(), [], "a test reads nobody's keychain")
    }

    // MARK: - the page

    private final class Loaded: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }
    private final class Heard: NSObject, WKScriptMessageHandler {
        var last: [String: Any]?
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let body = message.body as? [String: Any], body["generate"] != nil { last = body }
        }
    }

    private func page(_ html: String, at address: String = "https://example.com/") async throws -> (WKWebView, Heard) {
        let heard = Heard(), loaded = Loaded(), configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(heard, contentWorld: Web.world, name: FormRelay.name)
        configuration.userContentController.addUserScript(
            WKUserScript(source: FormRelay.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Web.world))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 700), configuration: configuration)
        web.navigationDelegate = loaded
        await withCheckedContinuation { done in
            loaded.done = done
            web.loadHTMLString("<!doctype html><body>" + html, baseURL: URL(string: address))
        }
        return (web, heard)
    }

    private func run(_ web: WKWebView, _ js: String) async throws -> Any? {
        try await web.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: Web.world)
    }

    /// The box offered under when the caret is in `id`, or nil.
    private func box(_ html: String, _ id: String = "new", at address: String = "https://example.com/") async throws -> (WKWebView, NewPasswordBox?) {
        let (web, heard) = try await page(html, at: address)
        _ = try await run(web, "document.getElementById('\(id)').focus(); return 1;")
        for _ in 0..<40 where !(heard.last?["generate"] is [String: Any]) { try await Task.sleep(nanoseconds: 10_000_000) }
        return (web, (heard.last?["generate"] as? [String: Any]).flatMap(FormRelay.newPassword))
    }

    private let signUp = """
        <form action="/join"><input id=mail type=email autocomplete=username>
        <input id=new type=password autocomplete=new-password minlength=10 maxlength=30 passwordrules="required: lower">
        <input id=again type=password autocomplete=new-password maxlength=24></form>
        """

    func testASignUpsBoxAndTheOneThatRepeatsIt() async throws {
        let (web, found) = try await box(signUp)
        let asked = try XCTUnwrap(found)
        XCTAssertEqual(asked, NewPasswordBox(id: asked.id, rules: "required: lower", minLength: 10, maxLength: 24))
        let wrong = try await run(web, "return window.__officeForms.generate('other', ['made']);") as? Int
        XCTAssertEqual(wrong, -1)
        let at = try await run(web, "return window.__officeForms.generate('\(asked.id)', ['made']);") as? Int
        XCTAssertEqual(at, 0)
        let values = try await run(web, "return ['mail','new','again'].map(function (i) { return document.getElementById(i).value; }).join('|');") as? String
        XCTAssertEqual(values, "|made|made")
        let beside = try await run(web, """
            document.getElementById('mail').value = 'ada@example.com';
            var forms = window.__officeForms, was = [forms.madeFor(), forms.madeStays()];
            document.getElementById('new').value = '';
            return was.concat([forms.madeStays()]).join('|');
            """) as? String
        XCTAssertEqual(beside, "ada@example.com|true|false")
        _ = try await run(web, "document.getElementById('new').value = 'made'; return 1;")
        let twice = try await run(web, "return window.__officeForms.generate('\(asked.id)', ['more']);") as? Int
        XCTAssertEqual(twice, -1)
    }

    func testAChangeLeavesTheCurrentPasswordAloneAndPicksWhatThePatternTakes() async throws {
        let (web, found) = try await box("""
            <form><input id=old type=password autocomplete=current-password value=before>
            <input id=new type=password autocomplete=new-password pattern="[a-z]+">
            <input id=again type=password name=confirm_password></form>
            """)
        let asked = try XCTUnwrap(found)
        let at = try await run(web, "return window.__officeForms.generate('\(asked.id)', ['A-1', 'abc']);") as? Int
        XCTAssertEqual(at, 1)
        let values = try await run(web, "return ['old','new','again'].map(function (i) { return document.getElementById(i).value; }).join('|');") as? String
        XCTAssertEqual(values, "before|abc|abc")
    }

    func testNotUnderAnythingElse() async throws {
        for (html, address) in [
            (signUp, "http://example.com/"),
            (signUp.replacingOccurrences(of: "/join", with: "http://example.com/join"), "https://example.com/"),
            ("<form><input id=new type=password autocomplete=current-password></form>", "https://example.com/"),
            ("<form><input id=new type=password autocomplete=new-password value=typed></form>", "https://example.com/"),
            ("<form><input id=new type=password autocomplete=new-password><input type=password name=pin></form>", "https://example.com/"),
        ] {
            let (_, found) = try await box(html, at: address)
            XCTAssertNil(found, html)
        }
    }
}
