import WebKit
import XCTest
@testable import Search

/// Which of an agent's pages run in WebKit's hardened mode (AgentHardening).
/// That WebKit then does it, and that the developer tools work on such a
/// page, is Tests/agent_hardened.py's to show.
@MainActor
final class AgentHardeningTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func wants(_ address: String, headless: Bool = true, measured: Bool = false, keeps: Bool? = nil) -> Bool {
        AgentHardening.wants(URL(string: address)!, headless: headless, measured: measured, keeps: keeps)
    }

    func testAHeadlessPageOnTheWebIsHardened() {
        for web in ["https://example.com/", "http://example.com:8080/a?b#c", "https://localhost.example.com/", "http://192.168.1.20/"] {
            XCTAssertTrue(wants(web), web)
        }
    }

    func testOneOnThisMacIsNot() {
        for local in ["http://localhost:3000/", "http://app.localhost/", "https://shop.test/", "http://127.0.0.1:8000/", "http://[::1]:3000/"] {
            XCTAssertFalse(wants(local), local)
        }
    }

    /// A live tab, a private one, any tab of yours, and a headless page that
    /// has become one of yours: asked at each load, whatever it was before.
    func testNoTabButAnAgentsHeadlessOne() {
        XCTAssertFalse(wants("https://example.com/", headless: false))
        XCTAssertFalse(wants("https://example.com/", headless: false, keeps: true), "handed over: not at its next load")
    }

    func testNotWhileMeasured() {
        XCTAssertFalse(wants("https://example.com/", measured: true))
        XCTAssertFalse(wants("https://example.com/", measured: true, keeps: true))
    }

    /// A window with its opener, or a load that stays on the page.
    func testALoadThatBelongsWithAPageGoesInItsMode() {
        XCTAssertFalse(wants("https://accounts.example/sign-in", keeps: false), "a sign-in window of a page on this Mac")
        XCTAssertTrue(wants("http://localhost:3000/callback", keeps: true), "a window of a hardened page")
        XCTAssertTrue(wants("blob:https://example.com/1234", keeps: true), "what a page makes is as it is")
        XCTAssertTrue(wants("about:blank"), "and hardened with nothing to go by")
    }

    func testWhatStaysOnThePage() {
        func stays(_ here: String?, _ to: String, reload: Bool = false, method: String? = "GET") -> Bool {
            AgentHardening.stays(on: here.flatMap(URL.init), to: URL(string: to)!, reload: reload, method: method)
        }
        XCTAssertTrue(stays("https://a.example/x", "https://a.example/x#part"), "a jump within it")
        XCTAssertTrue(stays("https://a.example/x#one", "https://a.example/x#two"))
        XCTAssertTrue(stays("https://a.example/x", "https://a.example/x", reload: true), "the same page again")
        XCTAssertFalse(stays("https://a.example/x", "https://a.example/x"), "asked for anew")
        XCTAssertFalse(stays("https://a.example/x", "https://a.example/y#part"))
        XCTAssertFalse(stays("https://a.example/x", "https://b.example/x", reload: true), "sent on elsewhere by its reload")
        XCTAssertFalse(stays("https://a.example/x", "https://a.example/x#part", method: "POST"))
        XCTAssertFalse(stays(nil, "https://a.example/x#part"), "nothing has loaded yet")
        XCTAssertFalse(stays(nil, "https://a.example/x", reload: true))
    }

    /// Its first process is a hardened one already; a live tab's isn't, nor
    /// one opened on this Mac.
    func testAPageBeginsInItsMode() throws {
        guard #available(macOS 26.5, *) else { throw XCTSkip("no hardened mode before macOS 26.5") }
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        func mode(_ address: String, extensions: Bool = false) -> WKSecurityRestrictionMode {
            let tab = browser.openAgentPage(URL(string: address)!, store: .nonPersistent(), load: false, extensions: extensions)
            defer { browser.closeAgentPage(tab) }
            return tab.web.configuration.defaultWebpagePreferences.securityRestrictionMode
        }
        try XCTSkipIf(WKWebpagePreferences().securityRestrictionMode == .lockdown, "this Mac is in Lockdown Mode")
        XCTAssertEqual(mode("https://example.com/"), .maximizeCompatibility)
        XCTAssertEqual(mode("http://localhost:3000/"), WKSecurityRestrictionMode.none)
        XCTAssertEqual(mode("https://example.com/", extensions: true), WKSecurityRestrictionMode.none, "live")
        XCTAssertEqual(Web.configuration().defaultWebpagePreferences.securityRestrictionMode, WKSecurityRestrictionMode.none, "yours")
    }

    /// Read from the page's process, never assumed: none, nothing to say.
    func testAPageWithNoProcessIsNotCalledHardened() {
        let tab = Tab()
        XCTAssertNil(AgentHardening.on(tab))
        let said = AgentHardening.said(["ms": 12], tab)
        XCTAssertEqual(said["hardened"] as? Bool, false)
        XCTAssertNil(said["note"])
        XCTAssertNil(AgentHardening.said(["error": ["code": "stopped"]], tab)["hardened"], "a refusal is only that")
        XCTAssertNotNil(Stuck.program(getpid()))
    }
}
