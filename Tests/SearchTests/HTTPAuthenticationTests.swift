import AppKit
import WebKit
import XCTest
@testable import Search

/// The name and password of a site that asks before it shows anything: kept
/// with Remember for that very server, put back in the boxes, and never sent
/// until Sign In is pressed. Every name, password and server here is made up.
///
/// The keychain is touched under the label the run keeps for itself.
@MainActor
final class HTTPAuthenticationTests: XCTestCase {
    private var kept: (asked: [String], last: Question?) = ([], nil)
    private var spaces: Set<HTTPAuthSpace> = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        kept = (Dialogs.askedInTest, Dialogs.lastInTest)
        Dialogs.askedInTest = []
        Dialogs.lastInTest = nil
        Dialogs.leavesUpInTest = true
        Shared.prefs.savesPasswords = true
        Shared.prefs.fillsPasswords = true
        Shared.prefs.asksBeforeFilling = false
        Ask.testing = nil
        Vault.FillProof.forget()
    }

    override func tearDown() async throws {
        Dialogs.lastInTest?.dismiss()
        Dialogs.leavesUpInTest = false
        (Dialogs.askedInTest, Dialogs.lastInTest) = kept
        Ask.testing = nil
        Vault.FillProof.forget()
        for space in spaces { Vault.kept(for: space).forEach { Vault.forget($0) } }
        try await super.tearDown()
    }

    private func asking(_ host: String = "staging.example", port: Int = 443, scheme: String = "https",
                        realm: String? = "Fjord staging", method: String = NSURLAuthenticationMethodHTTPBasic) -> URLProtectionSpace {
        URLProtectionSpace(host: host, port: port, protocol: scheme, realm: realm, authenticationMethod: method)
    }

    private func space(_ asking: URLProtectionSpace? = nil) throws -> HTTPAuthSpace {
        let space = try XCTUnwrap(HTTPAuthSpace(asking ?? self.asking()))
        spaces.insert(space)
        return space
    }

    /// Saved, or the test goes no further on a Mac without a keychain.
    private func keep(_ user: String, _ password: String, for space: HTTPAuthSpace, used: Date = Date()) throws {
        guard Vault.save(user: user, password: password, for: space, used: used) else { throw XCTSkip("no keychain here") }
    }

    private func secrets(_ space: HTTPAuthSpace) -> [String?] { Vault.kept(for: space).map(Vault.secret(of:)) }

    private func until(_ what: String, file: StaticString = #filePath, line: UInt = #line,
                       _ done: () -> Bool) async throws {
        for _ in 0..<1500 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("never: \(what)", file: file, line: line)
        throw CancellationError()
    }

    /// A tab in front with cookies of its own, on its way to `url`.
    private func tab(in browser: Browser, at url: String = "https://staging.example/", shy: Bool = false) -> Search.Tab {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = shy ? .nonPersistent() : WKWebsiteDataStore(forIdentifier: UUID())
        let tab = Tab(shy: shy, configuration: configuration)
        browser.insert(tab, at: browser.tabs.count)
        browser.activeID = tab.id
        tab.web.navigationDelegate = browser
        tab.failed(at: URL(string: url))
        return tab
    }

    /// The question a server's challenge puts up over `tab`.
    private func question(_ browser: Browser, _ tab: Search.Tab, _ asking: URLProtectionSpace, failures: Int = 0,
                          told: ToldWebKit? = nil) throws -> Question {
        let told = told ?? ToldWebKit()
        Dialogs.lastInTest = nil
        browser.webView(tab.web, didReceive: asking.challenge(failures: failures), completionHandler: told.handler)
        XCTAssertTrue(told.answers.isEmpty, "nothing is sent before Sign In")
        return try XCTUnwrap(Dialogs.lastInTest)
    }

    // MARK: which server

    func testAServerIsMatchedToTheLetter() throws {
        let original = try space()
        XCTAssertEqual(original, try space(asking("STAGING.EXAMPLE")))
        XCTAssertEqual(original, try space(asking(port: 0)))
        XCTAssertEqual(try space(asking(realm: nil)), try space(asking(realm: "")))
        let others = [asking("www.staging.example"), asking(port: 8443), asking(scheme: "http"), asking(realm: "Other"),
                      asking(realm: nil), asking(method: NSURLAuthenticationMethodHTTPDigest)]
        for other in others { XCTAssertNotEqual(original, try space(other)) }
        XCTAssertEqual(try space(asking("::1", port: 8080, scheme: "http")).origin, "http://[::1]:8080")
        XCTAssertEqual(original.origin, "https://staging.example")
        XCTAssertNil(HTTPAuthSpace(asking(method: NSURLAuthenticationMethodServerTrust)))
        XCTAssertNil(HTTPAuthSpace(asking(scheme: "ftp")))
        XCTAssertNil(HTTPAuthSpace(proxy))
    }

    private var proxy: URLProtectionSpace {
        URLProtectionSpace(proxyHost: "staging.example", port: 8080, type: NSURLProtectionSpaceHTTPProxy,
                           realm: "Fjord staging", authenticationMethod: NSURLAuthenticationMethodHTTPBasic)
    }

    func testOnlyThePagesOwnServerIsFilledOrRemembered() {
        XCTAssertTrue(HTTPAuthentication.forPage("staging.example", asking: "staging.example"))
        XCTAssertTrue(HTTPAuthentication.forPage("Staging.Example", asking: "staging.example"))
        XCTAssertFalse(HTTPAuthentication.forPage("news.example", asking: "staging.example"), "a picture or frame from another server")
        XCTAssertFalse(HTTPAuthentication.forPage("example", asking: "staging.example"))
        XCTAssertFalse(HTTPAuthentication.forPage(nil, asking: "staging.example"), "a tab with no page yet")
        XCTAssertFalse(HTTPAuthentication.forPage("", asking: ""))
    }

    // MARK: in the keychain

    func testEachServerHasItsOwn() throws {
        let all = try [asking(), asking(port: 8443), asking(port: 80, scheme: "http"), asking(realm: "Other"), asking(realm: nil),
                       asking(method: NSURLAuthenticationMethodHTTPDigest)].map { try space($0) }
        for (index, one) in all.enumerated() { try keep("ada", "made-up-\(index)", for: one) }
        for (index, one) in all.enumerated() { XCTAssertEqual(secrets(one), ["made-up-\(index)"]) }
        XCTAssertTrue(Vault.kept(for: "staging.example").isEmpty, "never offered in a page's boxes")
        XCTAssertTrue(Vault.kept(matching: "staging.example").isEmpty)
    }

    func testAPagesPasswordForTheSameNameIsAnother() throws {
        let server = try space()
        try keep("ada", "made-up-server", for: server)
        XCTAssertTrue(Vault.save(host: "staging.example", user: "ada", password: "made-up-form"))
        defer { Vault.forget(host: "staging.example", user: "ada") }
        XCTAssertEqual(Vault.kept(for: "staging.example").map(Vault.secret(of:)), ["made-up-form"])
        XCTAssertEqual(secrets(server), ["made-up-server"])
        let row = try XCTUnwrap(Vault.kept(for: server).first)
        XCTAssertNil(Vault.login(row), "never handed to a page")

        // Settings lists both, and removes the one it was asked to.
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.relist()
        XCTAssertEqual(browser.saved.filter { $0.host == "staging.example" }.count, 2)
        XCTAssertEqual(Set(browser.saved.map(\.id)).count, browser.saved.count)
        browser.forget(row)
        XCTAssertEqual(browser.saved.filter { $0.host == "staging.example" }.map(\.http), [nil])
        XCTAssertEqual(Vault.kept(for: "staging.example").map(Vault.secret(of:)), ["made-up-form"])
        XCTAssertTrue(Vault.kept(for: server).isEmpty)
    }

    func testTheOneUsedLastComesFirst() throws {
        let server = try space()
        try keep("ada", "made-up-1", for: server, used: Date(timeIntervalSince1970: 100))
        try keep("grace", "made-up-2", for: server, used: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(Vault.kept(for: server).map(\.user), ["grace", "ada"])
        try keep("ada", "made-up-3", for: server, used: Date(timeIntervalSince1970: 300))
        XCTAssertEqual(Vault.kept(for: server).map(\.user), ["ada", "grace"])
        XCTAssertEqual(secrets(server), ["made-up-3", "made-up-2"])
    }

    func testRememberKeepsAndTakesBack() throws {
        let server = try space()
        let first = HTTPAuthentication.submit(user: "ada", password: "made-up-1", for: server, remember: true, filled: nil)
        guard first.done else { throw XCTSkip("no keychain here") }
        XCTAssertEqual(secrets(server), ["made-up-1"])
        let second = HTTPAuthentication.submit(user: "ada", password: "made-up-2", for: server, remember: true, filled: nil)
        XCTAssertEqual(secrets(server), ["made-up-2"])
        second.takeBack()
        XCTAssertEqual(secrets(server), ["made-up-1"], "refused: the one from before is back")
        first.takeBack()
        XCTAssertTrue(Vault.kept(for: server).isEmpty)
        XCTAssertTrue(HTTPAuthentication.submit(user: "ada", password: "", for: server, remember: true, filled: nil).done)
        XCTAssertTrue(Vault.kept(for: server).isEmpty, "an empty password is never kept")
    }

    func testUntickedForgetsWhatWasFilledInToo() throws {
        let server = try space()
        try keep("ada", "made-up", for: server)
        let filled = try XCTUnwrap(Vault.kept(for: server).first)
        XCTAssertTrue(HTTPAuthentication.submit(user: "grace", password: "made-up-2", for: server, remember: false, filled: filled).done)
        XCTAssertTrue(Vault.kept(for: server).isEmpty)
    }

    // MARK: what the question offers

    func testRememberIsTickedButNotInTheClear() throws {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let clear = "anything sent to this site can be read on the way"
        let private1 = try question(browser, tab(in: browser), asking())
        XCTAssertEqual(private1.check, "Remember this sign-in")
        XCTAssertTrue(private1.checked)
        XCTAssertEqual(private1.detail, "“Fjord staging”")
        let plain = try question(browser, tab(in: browser, at: "http://staging.example/"), asking(port: 80, scheme: "http"))
        XCTAssertNotNil(plain.check)
        XCTAssertFalse(plain.checked, "yours to say")
        XCTAssertEqual(plain.detail?.contains(clear), true)
        let mine = try question(browser, tab(in: browser, at: "http://127.0.0.1:8080/"), asking("127.0.0.1", port: 8080, scheme: "http"))
        XCTAssertTrue(mine.checked, "nothing leaves this Mac")
        XCTAssertEqual(mine.detail?.contains(clear), false)
    }

    /// Nothing filled in, nothing offered, and what is kept left alone.
    func testWhoNeverGetsIt() throws {
        let server = try space()
        try keep("ada", "made-up", for: server)
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        func assertPlain(_ tab: Search.Tab, _ asking: URLProtectionSpace, _ why: String, line: UInt = #line) throws {
            let question = try question(browser, tab, asking)
            XCTAssertNil(question.check, why, line: line)
            XCTAssertFalse(question.checked, why, line: line)
            XCTAssertTrue(question.texts.allSatisfy(\.isEmpty), why, line: line)
            question.texts = ["ada", "made-up-other"]
            question.answer(true)
            XCTAssertTrue(secrets(server) == ["made-up"], why, line: line)
        }
        try assertPlain(tab(in: browser, shy: true), asking(), "a private tab")
        let agent = tab(in: browser)
        agent.agent = true
        try assertPlain(agent, asking(), "an agent's tab")
        let working = tab(in: browser)
        working.agentWorking = true
        try assertPlain(working, asking(), "a tab an agent is working in")
        try assertPlain(tab(in: browser, at: "https://news.example/"), asking(), "something another site's page pulled in")
        try assertPlain(tab(in: browser), proxy, "a proxy")
        XCTAssertTrue(try question(browser, tab(in: browser), asking(port: 8443)).texts.allSatisfy(\.isEmpty), "another port")
        XCTAssertTrue(try question(browser, tab(in: browser), asking(realm: "Other")).texts.allSatisfy(\.isEmpty), "another realm")
    }

    func testNotOfferedWhereYouSaidNo() throws {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.prefs.savesPasswords = false
        XCTAssertNil(try question(browser, tab(in: browser), asking()).check)
        browser.prefs.savesPasswords = true
        let never = Vault.never
        defer { Vault.never = never }
        Vault.never("staging.example")
        XCTAssertNil(try question(browser, tab(in: browser), asking()).check)
    }

    func testFilledOnceTheMacHasSaidWhoYouAre() throws {
        let server = try space()
        try keep("ada", "made-up", for: server)
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.prefs.asksBeforeFilling = true
        Ask.testing = false
        let refused = try question(browser, tab(in: browser), asking())
        XCTAssertEqual(refused.texts[0], "ada")
        XCTAssertTrue(refused.texts[1].isEmpty, "a no fills nothing")
        XCTAssertTrue(refused.checked, "one kept is ticked, to be unticked")
        Ask.testing = true
        let filled = try question(browser, tab(in: browser), asking())
        XCTAssertTrue(filled.texts == ["ada", "made-up"])
    }

    /// Refused, asked again: the name is there, the password isn't, and the
    /// tick is as you left it.
    func testOneRefusedIsNotSentAgain() async throws {
        let server = try space()
        try keep("ada", "made-up-old", for: server)
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let tab = tab(in: browser)
        let told = ToldWebKit()
        let first = try question(browser, tab, asking(), told: told)
        XCTAssertTrue(first.texts == ["ada", "made-up-old"])
        first.texts = ["ada", "made-up-wrong"]
        first.answer(true)
        try await told.settled()
        XCTAssertEqual(told.answers, [.useCredential])
        XCTAssertEqual(told.credentials[0]?.persistence, .forSession)
        XCTAssertTrue(secrets(server) == ["made-up-wrong"])

        let again = try question(browser, tab, asking(), failures: 1)
        XCTAssertTrue(secrets(server) == ["made-up-old"], "what was refused isn't kept")
        XCTAssertEqual(again.texts[0], "ada")
        XCTAssertTrue(again.texts[1].isEmpty)
        XCTAssertEqual(again.detail?.contains("wasn't accepted"), true)
        again.checked = false
        again.texts[1] = "made-up-wrong"
        again.answer(true)
        XCTAssertTrue(Vault.kept(for: server).isEmpty, "unticked, it goes")

        // A third time isn't asked about: no.
        let last = ToldWebKit()
        browser.webView(tab.web, didReceive: asking().challenge(failures: 2), completionHandler: last.handler)
        XCTAssertEqual(last.answers, [.cancelAuthenticationChallenge])
    }

    func testATickTakenOffStaysOff() throws {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let tab = tab(in: browser)
        let first = try question(browser, tab, asking())
        first.checked = false
        first.texts = ["ada", "made-up-wrong"]
        first.answer(true)
        XCTAssertFalse(try question(browser, tab, asking(), failures: 1).checked)
        XCTAssertTrue(Vault.kept(for: try space()).isEmpty)
    }

    // MARK: with WebKit

    func testASiteSignsInOnlyWithSignIn() async throws {
        let header = LocalPageServer.Page.basic("ada", "made-up")
        let server = try LocalPageServer([
            "/": .init(type: "text/html", body: "<!doctype html><title>Signed in</title>", authorization: header),
        ])
        defer { server.stop() }
        let key = try space(asking("127.0.0.1", port: Int(server.port), scheme: "http"))
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }

        // The first time: typed, and kept.
        let first = tab(in: browser, at: server.url("/").absoluteString)
        first.web.load(URLRequest(url: server.url("/")))
        try await until("the question is up") { Dialogs.lastInTest != nil }
        let asked = try XCTUnwrap(Dialogs.lastInTest)
        XCTAssertTrue(asked.checked)
        asked.texts = ["ada", "made-up"]
        Dialogs.lastInTest = nil
        asked.answer(true)
        try await until("the page is there") { first.web.title == "Signed in" }
        guard !Vault.kept(for: key).isEmpty else { throw XCTSkip("no keychain here") }
        XCTAssertTrue(server.authorizations.allSatisfy { $0 == header })

        // The next, in a tab that never signed in: filled, and nothing sent.
        let sent = server.authorizations.count
        let next = tab(in: browser, at: server.url("/").absoluteString)
        next.web.load(URLRequest(url: server.url("/")))
        try await until("the question is up again") { Dialogs.lastInTest != nil }
        let filled = try XCTUnwrap(Dialogs.lastInTest)
        XCTAssertTrue(filled.texts == ["ada", "made-up"])
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(server.authorizations.count, sent, "not before Sign In")
        XCTAssertNotEqual(next.web.title, "Signed in")
        filled.answer(true)
        try await until("the page is there") { next.web.title == "Signed in" }
    }
}
