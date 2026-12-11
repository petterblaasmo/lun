import AppKit
import WebKit
import XCTest
@testable import Search

/// An agent back after it was let go, asking for the address it left a page
/// on signed in as you, gets that page rather than the page a second time.
@MainActor
final class AgentTakeBackTests: XCTestCase {
    private var browser: Browser!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        _ = NSApplication.shared
        browser = Browser(record: WindowRecord())
    }

    override func tearDown() {
        for done in AgentDone.shared.dones(in: browser) { AgentDone.shared.close(done) }
        browser.closeAll()
        browser = nil
    }

    private func left(_ address: String) throws -> Tab {
        let url = try XCTUnwrap(URL(string: address))
        let page = browser.openAgentPage(url, store: .nonPersistent(), load: false)
        page.setAddressOptimistically(url)
        page.asYou = true
        return page
    }

    func testTheAgentThatLeftItFindsItOnTheSameAddress() throws {
        let done = AgentDone.shared
        let page = try left("https://design.example/file/abc?node=1")
        done.finished(client: "Claude Code", pages: [page], in: browser, summary: AgentSummary(LabSteps()))
        let same = try XCTUnwrap(URL(string: "https://design.example/file/abc?node=1#comments"))
        let other = try XCTUnwrap(URL(string: "https://design.example/file/abc?node=2"))

        XCTAssertNil(done.left(by: "Codex", on: same, in: browser), "another agent's")
        XCTAssertNil(done.left(by: "Claude Code", on: other, in: browser), "another page")
        let found = try XCTUnwrap(done.left(by: "Claude Code", on: same, in: browser))
        XCTAssertTrue(found.tab === page)

        done.takeBack(found.tab, from: found.done)
        XCTAssertNil(done.done(in: browser), "nothing left under it: Done goes")
        XCTAssertTrue(browser.agentPages.contains { $0 === page }, "the page stays open, its agent's again")
        XCTAssertNil(done.left(by: "Claude Code", on: same, in: browser))
    }

    func testADoneWithAnotherPageLeftStays() throws {
        let done = AgentDone.shared
        let first = try left("https://design.example/file/abc")
        let second = try left("https://mail.example/inbox")
        done.finished(client: "Claude Code", pages: [first, second], in: browser, summary: AgentSummary(LabSteps()))
        let address = try XCTUnwrap(URL(string: "https://design.example/file/abc"))
        let found = try XCTUnwrap(done.left(by: "Claude Code", on: address, in: browser))
        done.takeBack(found.tab, from: found.done)
        XCTAssertEqual(done.done(in: browser)?.left.map(\.id), [second.id])
    }
}
